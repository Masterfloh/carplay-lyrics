import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import LyricsCore

/// Holds every request until the test answers it.
actor GateHTTP: HTTPTransport {
    private var pending: [CheckedContinuation<HTTPResponse, Error>] = []
    private var waiting: [(Int, CheckedContinuation<Void, Never>)] = []
    private(set) var count = 0
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        count += 1
        for (needed, waiter) in waiting where count >= needed { waiter.resume() }
        waiting.removeAll { $0.0 <= count }
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }
    func waitForRequests(_ needed: Int) async {
        if count >= needed { return }
        await withCheckedContinuation { waiting.append((needed, $0)) }
    }
    func release(_ response: HTTPResponse) { if !pending.isEmpty { pending.removeFirst().resume(returning: response) } }
}
/// Answers by host, so playback and lyrics can fail independently.
actor RouteHTTP: HTTPTransport {
    var routes: [String: Result<HTTPResponse, APIError>] = [:]
    private(set) var hosts: [String] = []
    func set(_ host: String, _ result: Result<HTTPResponse, APIError>) { routes[host] = result }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        hosts.append(request.url!.host!)
        return try (routes[request.url!.host!] ?? .failure(.offline)).get()
    }
    func count(_ host: String) -> Int { hosts.filter { $0 == host }.count }
}
enum Fixture {
    static let spotify = "api.spotify.com", lrclib = "lrclib.net", accounts = "accounts.spotify.com"
    static func playing(_ id: String = "one", at position: Double, playing: Bool = true, duration: Double = 200) -> Result<HTTPResponse, APIError> {
        .success(.init(status: 200, data: Data("""
        {"is_playing":\(playing),"progress_ms":\(position * 1000),"currently_playing_type":"track",
         "item":{"id":"\(id)","name":"Lantern \(id)","duration_ms":\(duration * 1000),"artists":[{"name":"Invented"}],"album":{"name":"Drive"},"type":"track"}}
        """.utf8)))
    }
    static func lyrics(_ id: String = "one", duration: Double = 200) -> Result<HTTPResponse, APIError> {
        let record = LyricsRecord(id: 1, trackName: "Lantern \(id)", artistName: "Invented", albumName: "Drive", duration: duration,
                                  syncedLyrics: "[00:00.00]First\n[01:00.00]Second\n[02:00.00]Third")
        return .success(.init(status: 200, data: try! JSONEncoder().encode(record)))
    }
    static func store(expires: Double = 1_000_000) async throws -> MemoryStore {
        let store = MemoryStore()
        try await store.write(JSONEncoder().encode(TokenSet(access: "fixture", refresh: "fixture", expiresAt: Date(timeIntervalSince1970: expires), clientID: "c")), for: "tokens")
        return store
    }
    static func engine(_ http: any HTTPTransport, _ store: MemoryStore, _ time: ManualTime) -> SessionEngine {
        SessionEngine(settings: Settings(), tokens: TokenManager(clientID: "c", store: store, http: http, clock: time),
                      lyrics: LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: http)), http: http, store: store, time: time)
    }
}

final class SessionTests: XCTestCase, @unchecked Sendable {
    func testStoppedSessionRejectsLateNetworkResponse() async throws {
        let http = GateHTTP(), time = ManualTime()
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start()
        let task = Task { await engine.poll() }
        await http.waitForRequests(1)
        await engine.stop()
        await http.release(try Fixture.playing(at: 10).get())
        await task.value
        let result = await engine.view(); XCTAssertEqual(result.song.status, .stopped); XCTAssertNil(result.song.track)
    }
    func testRestartIsNotBlockedByARequestOfTheOldSession() async throws {
        let http = GateHTTP(), time = ManualTime()
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start()
        let old = Task { await engine.poll() }
        await http.waitForRequests(1)
        await engine.stop(); await engine.start()
        let new = Task { await engine.poll() }
        await http.waitForRequests(2)
        await http.release(try Fixture.playing("old", at: 10).get()); await old.value
        let between = await engine.view(); XCTAssertNil(between.song.track, "The old answer must not leak into the new session")
        await http.release(try Fixture.playing("new", at: 20).get()); await new.value
        let result = await engine.view(); XCTAssertEqual(result.song.track?.id, "new")
    }
    func testLogoutDuringRefreshDoesNotRestoreTokens() async throws {
        let http = GateHTTP(), store = MemoryStore()
        try await store.write(JSONEncoder().encode(TokenSet(access: "expired", refresh: "fixture", expiresAt: .distantPast, clientID: "c")), for: "tokens")
        let manager = TokenManager(clientID: "c", store: store, http: http)
        let task = Task { try await manager.accessToken() }
        await http.waitForRequests(1); try await manager.logout()
        await http.release(.init(status: 200, data: Data(#"{"access_token":"late","expires_in":3600}"#.utf8)))
        do { _ = try await task.value; XCTFail("Late token should be rejected") } catch { XCTAssertTrue(error is CancellationError) }
        let saved = try await manager.saved(); XCTAssertNil(saved)
    }
    func testUnauthorizedRetriesOnceThenReportsLoginNeeded() async throws {
        let http = FakeHTTP([.success(.init(status: 401)), .success(.init(status: 200, data: Data(#"{"access_token":"renewed","expires_in":3600}"#.utf8))), .success(.init(status: 401))])
        let engine = Fixture.engine(http, try await Fixture.store(), ManualTime())
        await engine.start(); await engine.poll()
        let result = await engine.view(); XCTAssertEqual(result.song.status, .loginNeeded)
        await engine.poll(); let calls = await http.requests.count; XCTAssertEqual(calls, 3)
    }
    func testForbiddenNamesTheRealProblem() async throws {
        let http = RouteHTTP(); await http.set(Fixture.spotify, .success(.init(status: 403)))
        let engine = Fixture.engine(http, try await Fixture.store(), ManualTime())
        await engine.start(); await engine.poll()
        let view = await engine.view(); XCTAssertEqual(view.song.status, .accessDenied); XCTAssertTrue(view.diagnostic.contains("denied"))
    }
    func testRateLimitSurvivesEngineRestart() async throws {
        let http = FakeHTTP([.success(.init(status: 429, headers: ["Retry-After": "900"]))])
        let engine = Fixture.engine(http, try await Fixture.store(), ManualTime())
        await engine.start(); await engine.poll(); await engine.stop(); await engine.start()
        let limited = await engine.view(); XCTAssertEqual(limited.song.status, .limited, "Must not look like an endless search for lyrics")
        await engine.pollSoon(); await engine.poll()
        let calls = await http.requests.count; XCTAssertEqual(calls, 1)
        let view = await engine.view(); XCTAssertEqual(view.nextPoll, Date(timeIntervalSince1970: 900))
        var settings = Settings(); settings.offset = -2; await engine.updateSettings(settings)
        let updated = await engine.view(); XCTAssertEqual(updated.song.settings.offset, -2); XCTAssertGreaterThan(updated.reloadRevision, view.reloadRevision)
    }
    /// The app then judges by whether the phone plays audio, instead of ending the session as idle.
    func testNoAnswerIsNotTheSameAsNoMusic() async throws {
        let http = RouteHTTP(), time = ManualTime(), store = try await Fixture.store(), engine = Fixture.engine(http, store, time)
        await engine.start(); var view = await engine.view(); XCTAssertFalse(view.unanswered)
        await http.set(Fixture.spotify, .failure(.offline)); await engine.poll()
        view = await engine.view(); XCTAssertTrue(view.unanswered)
        time.advance(20); await http.set(Fixture.spotify, .success(.init(status: 204))); await engine.poll()
        view = await engine.view(); XCTAssertFalse(view.unanswered, "Spotify said that nothing plays")
        time.advance(20); await http.set(Fixture.spotify, .success(.init(status: 429, headers: ["Retry-After": "3000"]))); await engine.poll()
        view = await engine.view(); XCTAssertTrue(view.unanswered)
        await engine.stop(); await engine.start()
        view = await engine.view(); XCTAssertTrue(view.unanswered, "The limit survives a restart")
    }
    func testMissingLoginDoesNotKeepTheSessionAlive() async throws {
        let http = RouteHTTP(), engine = Fixture.engine(http, try await Fixture.store(), ManualTime())
        await http.set(Fixture.spotify, .success(.init(status: 403))); await engine.start(); await engine.poll()
        let view = await engine.view(); XCTAssertEqual(view.song.status, .accessDenied); XCTAssertFalse(view.unanswered)
    }
    func testLyricsFailureNeverSlowsPlaybackPolling() async throws {
        let http = RouteHTTP(), time = ManualTime()
        await http.set(Fixture.spotify, Fixture.playing(at: 10))
        await http.set(Fixture.lrclib, .success(.init(status: 429, headers: ["Retry-After": "30"])))
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start(); await engine.poll(); await engine.fetchLyrics()
        var view = await engine.view()
        XCTAssertEqual(view.song.status, .lyricsUnavailable); XCTAssertEqual(view.song.track?.id, "one")
        XCTAssertEqual(view.nextPoll, Date(timeIntervalSince1970: 2.5)); XCTAssertFalse(view.needsLyrics)
        time.advance(31)
        await http.set(Fixture.lrclib, Fixture.lyrics()); await http.set(Fixture.spotify, Fixture.playing(at: 41))
        await engine.poll(); view = await engine.view(); XCTAssertTrue(view.needsLyrics)
        await engine.fetchLyrics(); view = await engine.view()
        XCTAssertEqual(view.song.status, .synced); XCTAssertEqual(view.song.lineIndex(at: time.now()), 0); XCTAssertFalse(view.needsLyrics)
    }
    func testSlowLyricsDoNotBlockPauseAndNeverReachAnotherSong() async throws {
        let gate = GateHTTP(), playback = RouteHTTP(), time = ManualTime(), store = try await Fixture.store()
        await playback.set(Fixture.spotify, Fixture.playing(at: 10))
        let engine = SessionEngine(settings: Settings(), tokens: TokenManager(clientID: "c", store: store, http: playback, clock: time),
                                   lyrics: LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: gate)), http: playback, store: store, time: time)
        await engine.start(); await engine.poll()
        let slow = Task { await engine.fetchLyrics() }
        await gate.waitForRequests(1)
        time.advance(3); await playback.set(Fixture.spotify, Fixture.playing(at: 13, playing: false)); await engine.poll()
        var view = await engine.view(); XCTAssertFalse(view.song.isPlaying, "Pause is noticed while lyrics are loading")
        time.advance(10); await playback.set(Fixture.spotify, Fixture.playing("two", at: 0)); await engine.poll()
        view = await engine.view(); XCTAssertTrue(view.needsLyrics, "The next song does not wait for the old lookup")
        await gate.release(try Fixture.lyrics("one").get()); await slow.value
        view = await engine.view(); XCTAssertEqual(view.song.track?.id, "two"); XCTAssertTrue(view.song.lines.isEmpty)
    }
    func testSingleLostRequestIsInvisibleAndATunnelIsMarked() async throws {
        let http = RouteHTTP(), time = ManualTime()
        await http.set(Fixture.spotify, Fixture.playing(at: 58)); await http.set(Fixture.lrclib, Fixture.lyrics())
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start(); await engine.poll(); await engine.fetchLyrics()
        let before = await engine.view()
        await http.set(Fixture.spotify, .failure(.offline))
        time.advance(3); await engine.poll()
        var view = await engine.view()
        XCTAssertEqual(view.song.status, .synced); XCTAssertEqual(view.reloadRevision, before.reloadRevision, "One lost request must not reload the widget")
        for _ in 0..<4 { time.advance(16); await engine.poll() }
        view = await engine.view()
        XCTAssertEqual(view.song.status, .offline); XCTAssertEqual(view.song.lineIndex(at: time.now()), 2, "Lyrics keep moving in a tunnel")
        time.advance(100); view = await engine.view()
        XCTAssertEqual(view.song.card(at: time.now()).status, "Waiting for Spotify", "The estimate ends with the song")
        await http.set(Fixture.spotify, Fixture.playing(at: 170)); await engine.pollSoon(); await engine.poll()
        view = await engine.view(); XCTAssertEqual(view.song.status, .synced)
    }
    func testSlowDriftEventuallyReachesTheWidget() async throws {
        let http = RouteHTTP(), time = ManualTime()
        await http.set(Fixture.spotify, Fixture.playing(at: 0)); await http.set(Fixture.lrclib, Fixture.lyrics())
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start(); await engine.poll(); await engine.fetchLyrics()
        let start = await engine.view()
        var worst = 0.0, scheduled = start.song.epoch, revision = start.reloadRevision
        for step in 1...50 {
            time.advance(3)
            let real = Double(step) * 3.06 // Two percent fast: never a jump, but three seconds in total.
            await http.set(Fixture.spotify, Fixture.playing(at: real)); await engine.poll()
            let view = await engine.view()
            if view.reloadRevision != revision { revision = view.reloadRevision; scheduled = view.song.epoch }
            worst = max(worst, abs(time.now().timeIntervalSince(scheduled) - real))
        }
        XCTAssertLessThan(worst, 1.1); XCTAssertGreaterThan(revision, start.reloadRevision); XCTAssertLessThan(revision - start.reloadRevision, 8)
    }
    func testSteadyPlaybackNeverReloadsTheWidget() async throws {
        let http = RouteHTTP(), time = ManualTime()
        await http.set(Fixture.spotify, Fixture.playing(at: 0)); await http.set(Fixture.lrclib, Fixture.lyrics())
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start(); await engine.poll(); await engine.fetchLyrics()
        let start = await engine.view()
        for step in 1...60 {
            time.advance(3)
            await http.set(Fixture.spotify, Fixture.playing(at: Double(step) * 3 + (step.isMultiple(of: 2) ? 0.3 : -0.3) + 0.3)); await engine.poll()
        }
        let end = await engine.view()
        XCTAssertEqual(end.reloadRevision, start.reloadRevision); XCTAssertEqual(end.storageRevision, start.storageRevision + 60)
    }
    func testSwitchingBetweenMusicPodcastAndNothing() async throws {
        let http = RouteHTTP(), time = ManualTime()
        await http.set(Fixture.spotify, Fixture.playing(at: 10)); await http.set(Fixture.lrclib, Fixture.lyrics())
        let engine = Fixture.engine(http, try await Fixture.store(), time)
        await engine.start(); await engine.poll(); await engine.fetchLyrics()
        time.advance(3)
        await http.set(Fixture.spotify, .success(.init(status: 200, data: Data(#"{"item":null,"is_playing":true,"currently_playing_type":"ad"}"#.utf8)))); await engine.poll()
        var view = await engine.view()
        XCTAssertEqual(view.song.status, .unsupported); XCTAssertNil(view.song.track); XCTAssertEqual(view.confirmedPlaybackAt, time.now())
        time.advance(3); await http.set(Fixture.spotify, .success(.init(status: 204))); await engine.poll()
        view = await engine.view(); XCTAssertEqual(view.song.status, .nothingPlaying)
        time.advance(7); await http.set(Fixture.spotify, Fixture.playing(at: 20)); await engine.poll(); await engine.fetchLyrics()
        view = await engine.view(); XCTAssertEqual(view.song.status, .synced)
        let lookups = await http.count(Fixture.lrclib); XCTAssertEqual(lookups, 1, "The second lookup comes from the cache")
    }
    func testNotLoggedIn() async throws {
        let engine = Fixture.engine(RouteHTTP(), MemoryStore(), ManualTime())
        await engine.poll(); var view = await engine.view(); XCTAssertEqual(view.song.status, .stopped)
        await engine.start(); view = await engine.view(); XCTAssertEqual(view.song.status, .loading)
        await engine.poll(); view = await engine.view(); XCTAssertEqual(view.song.status, .loginNeeded)
    }
}

final class MonitorTests: XCTestCase {
    func testSongChangeCausesOneWidgetReload() {
        func view(_ status: DisplayStatus, _ revision: Int) -> EngineView {
            EngineView(song: SongSnapshot(status: status), reloadRevision: revision, storageRevision: 0, diagnostic: "", nextPoll: start, needsLyrics: false)
        }
        var gate = ReloadGate()
        XCTAssertTrue(gate.shouldReload(view(.synced, 1), now: start)); XCTAssertFalse(gate.shouldReload(view(.synced, 1), now: start))
        XCTAssertFalse(gate.shouldReload(view(.loading, 2), now: start)); XCTAssertFalse(gate.shouldReload(view(.loading, 2), now: start.addingTimeInterval(1)))
        XCTAssertTrue(gate.shouldReload(view(.synced, 3), now: start.addingTimeInterval(1.2)))
        XCTAssertFalse(gate.shouldReload(view(.loading, 4), now: start.addingTimeInterval(10)))
        XCTAssertTrue(gate.shouldReload(view(.loading, 4), now: start.addingTimeInterval(11.5)), "A slow lookup still updates the title")
        XCTAssertFalse(gate.shouldReload(view(.loading, 4), now: start.addingTimeInterval(20)))
    }
    let start = Date(timeIntervalSince1970: 0)
    func testIdleStopCountsFromConfirmedPlayback() {
        var monitor = SessionMonitor(now: start)
        XCTAssertNil(monitor.stopReason(now: start.addingTimeInterval(599)))
        XCTAssertEqual(monitor.stopReason(now: start.addingTimeInterval(600)), .idle)
        monitor.confirmPlayback(at: start.addingTimeInterval(500)); monitor.confirmPlayback(at: start.addingTimeInterval(100))
        XCTAssertNil(monitor.stopReason(now: start.addingTimeInterval(1099))); XCTAssertEqual(monitor.stopReason(now: start.addingTimeInterval(1100)), .idle)
    }
    func testOnlyALastingCarPlayLossStops() {
        var monitor = SessionMonitor(now: start)
        monitor.routeChanged(hadCar: false, hasCar: false, now: start)
        XCTAssertNil(monitor.stopReason(now: start.addingTimeInterval(100)), "Headphones at home are not a disconnect")
        monitor.routeChanged(hadCar: true, hasCar: false, now: start)
        monitor.routeChanged(hadCar: false, hasCar: false, now: start.addingTimeInterval(10))
        XCTAssertNil(monitor.stopReason(now: start.addingTimeInterval(19)))
        monitor.routeChanged(hadCar: false, hasCar: true, now: start.addingTimeInterval(19))
        XCTAssertNil(monitor.stopReason(now: start.addingTimeInterval(60)))
        monitor.routeChanged(hadCar: true, hasCar: false, now: start.addingTimeInterval(60))
        XCTAssertEqual(monitor.stopReason(now: start.addingTimeInterval(80)), .carPlayDisconnected)
    }
    /// During a call iOS takes the car's audio route away and Spotify pauses. Neither may end the session.
    func testPhoneCallsNeverEndTheSession() {
        var monitor = SessionMonitor(now: start)
        monitor.routeChanged(hadCar: true, hasCar: false, now: start)
        for second in 1...900 {
            let now = start.addingTimeInterval(Double(second))
            _ = monitor.tick(now: now, audio: "interrupted", hasCar: false, interrupted: true)
            XCTAssertNil(monitor.stopReason(now: now), "Second \(second) of the call")
        }
        // The call is over and the car is back, even if iOS did not announce the route.
        for second in 901...960 {
            let now = start.addingTimeInterval(Double(second))
            _ = monitor.tick(now: now, audio: "running", hasCar: second > 910); XCTAssertNil(monitor.stopReason(now: now))
        }
        // Without the car coming back, the session does end.
        monitor.routeChanged(hadCar: true, hasCar: false, now: start.addingTimeInterval(960))
        for second in 961...981 { _ = monitor.tick(now: start.addingTimeInterval(Double(second)), audio: "running") }
        XCTAssertEqual(monitor.stopReason(now: start.addingTimeInterval(981)), .carPlayDisconnected)
    }
    /// iOS may suspend the app for the whole call. On waking it must look around before deciding anything.
    func testTimeSpentSuspendedIsNotIdleTime() {
        var monitor = SessionMonitor(now: start)
        monitor.routeChanged(hadCar: true, hasCar: false, now: start)
        let awake = start.addingTimeInterval(1200)
        _ = monitor.tick(now: awake, audio: "running"); XCTAssertNil(monitor.stopReason(now: awake))
        for second in 1...19 { _ = monitor.tick(now: awake.addingTimeInterval(Double(second)), audio: "running") }
        XCTAssertNil(monitor.stopReason(now: awake.addingTimeInterval(19)))
        XCTAssertEqual(monitor.stopReason(now: awake.addingTimeInterval(20)), .carPlayDisconnected)
    }
    func testGapsAndHeartbeats() {
        var monitor = SessionMonitor(now: start), notes: [String] = []
        for second in 1...130 { notes += monitor.tick(now: start.addingTimeInterval(Double(second)), audio: "running") }
        XCTAssertEqual(notes.count, 2); XCTAssertEqual(monitor.gapCount, 0)
        notes = monitor.tick(now: start.addingTimeInterval(200), audio: "stopped")
        XCTAssertEqual(notes, ["App did not run for 70 s", "Heartbeat · audio stopped · session 3 min"])
        XCTAssertEqual(monitor.longestGap, 70); XCTAssertEqual(monitor.gapCount, 1)
    }
    func testEventLogIsBoundedAndPersistent() throws {
        var log = EventLog()
        for index in 0..<1000 { log.add("Event \(index)", at: start) }
        XCTAssertEqual(log.entries.count, EventLog.capacity); XCTAssertTrue(log.entries.last!.hasSuffix("Event 999")); XCTAssertTrue(log.entries[0].hasSuffix("Event 600"))
        XCTAssertEqual(try JSONDecoder().decode(EventLog.self, from: JSONEncoder().encode(log)), log)
    }
}
