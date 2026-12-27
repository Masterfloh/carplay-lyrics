import XCTest
import Foundation
@testable import LyricsCore

final class WidgetRefresherTests: XCTestCase, @unchecked Sendable {
    let time = ManualTime(), http = RouteHTTP()
    func refresher(_ store: any DataStore) -> WidgetRefresher {
        WidgetRefresher(store: store, http: http, lyrics: LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: http)), time: time)
    }
    func save(_ song: SongSnapshot, in store: any DataStore) async throws { try await store.write(JSONEncoder().encode(song), for: "snapshot") }
    func song(capturedAt: Double = 0, position: Double = 10, status: DisplayStatus = .synced, playing: Bool = true) -> SongSnapshot {
        SongSnapshot(track: Track(id: "one", title: "Lantern one", artists: ["Invented"], album: "Drive", duration: 200), lines: [.init(time: 0, text: "First")],
                     status: status, position: position, capturedAt: Date(timeIntervalSince1970: capturedAt), isPlaying: playing)
    }

    func testFreshSnapshotIsUsedWithoutNetwork() async throws {
        let store = try await Fixture.store(); try await save(song(), in: store)
        time.advance(60)
        let result = await refresher(store).refresh(pairing: nil, forced: false)
        XCTAssertEqual(result, song(generation: result.generation)); let hosts = await http.hosts; XCTAssertTrue(hosts.isEmpty)
    }
    private func song(generation: UUID) -> SongSnapshot { var value = song(); value.generation = generation; return value }

    func testEndOfSongFetchesTheNextOne() async throws {
        let store = try await Fixture.store(); try await save(song(position: 190), in: store)
        await http.set(Fixture.spotify, Fixture.playing("two", at: 1)); await http.set(Fixture.lrclib, Fixture.lyrics("two"))
        time.advance(11)
        let result = await refresher(store).refresh(pairing: nil, forced: false)
        XCTAssertEqual(result.track?.id, "two"); XCTAssertEqual(result.status, .synced); XCTAssertEqual(result.lines.count, 3); XCTAssertEqual(result.position, 1)
        let saved = try JSONDecoder().decode(SongSnapshot.self, from: await store.read("snapshot")!); XCTAssertEqual(saved, result)
    }
    func testStoppedStaysStoppedUnlessTheButtonIsTapped() async throws {
        let store = try await Fixture.store(); try await save(song(status: .stopped, playing: false), in: store)
        await http.set(Fixture.spotify, Fixture.playing(at: 61)); await http.set(Fixture.lrclib, Fixture.lyrics())
        time.advance(5000)
        let quiet = await refresher(store).refresh(pairing: nil, forced: false); XCTAssertEqual(quiet.status, .stopped)
        let tapped = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(tapped.status, .synced); XCTAssertEqual(tapped.lineIndex(at: time.now()), 1)
    }
    func testTokenIsRenewedOnlyWhenTheAppIsGone() async throws {
        let store = try await Fixture.store(expires: 100); try await save(song(position: 190), in: store)
        await http.set(Fixture.accounts, .success(.init(status: 200, data: Data(#"{"access_token":"new","refresh_token":"rotated","expires_in":3600}"#.utf8))))
        await http.set(Fixture.spotify, Fixture.playing("two", at: 1)); await http.set(Fixture.lrclib, Fixture.lyrics("two"))
        time.advance(60)
        let alive = await refresher(store).refresh(pairing: nil, forced: false)
        XCTAssertEqual(alive.track?.id, "one"); XCTAssertNotEqual(alive.status, .loginNeeded)
        var renewals = await http.count(Fixture.accounts); XCTAssertEqual(renewals, 0)
        time.advance(60)
        let gone = await refresher(store).refresh(pairing: nil, forced: false); XCTAssertEqual(gone.track?.id, "two")
        renewals = await http.count(Fixture.accounts); XCTAssertEqual(renewals, 1)
        let tokens = try JSONDecoder().decode(TokenSet.self, from: await store.read("tokens")!)
        XCTAssertEqual(tokens.refresh, "rotated", "The app must find the new refresh token")
    }
    func testDemoIsNeverReplacedBySpotify() async throws {
        let store = try await Fixture.store(); await http.set(Fixture.spotify, Fixture.playing(at: 1))
        let demo = SongSnapshot.demo(at: time.now(), duration: 300); try await save(demo, in: store); time.advance(200)
        let running = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(running, demo)
        time.advance(200); let over = await refresher(store).refresh(pairing: nil, forced: false); XCTAssertEqual(over.status, .stopped)
    }
    func testNothingSharedExplainsItself() async throws {
        let result = await refresher(MemoryStore()).refresh(pairing: nil, forced: true)
        XCTAssertEqual(result.status, .sharingUnavailable); XCTAssertFalse(result.card(at: time.now()).status.isEmpty)
        let store = MemoryStore(); try await save(song(), in: store); time.advance(500)
        let login = await refresher(store).refresh(pairing: nil, forced: false); XCTAssertEqual(login.status, .loginNeeded)
    }
    func testPairingWorksWithoutAnySharing() async throws {
        var settings = Settings(); settings.offset = -0.5; settings.preset = .big
        let code = try XCTUnwrap(PairingCode(try PairingCode(clientID: "c", refresh: "pair", settings: settings).encoded()))
        let store = MemoryStore()
        await http.set(Fixture.accounts, .success(.init(status: 200, data: Data(#"{"access_token":"a","refresh_token":"second","expires_in":3600}"#.utf8))))
        await http.set(Fixture.spotify, Fixture.playing(at: 60.2)); await http.set(Fixture.lrclib, Fixture.lyrics())
        let first = await refresher(store).refresh(pairing: code, forced: false)
        XCTAssertEqual(first.status, .synced); XCTAssertEqual(first.settings, settings); XCTAssertEqual(first.lineIndex(at: time.now()), 0, "The paired offset applies")
        // The app can only signal "reload now", so the widget looks again although its own data is fresh.
        time.advance(20); await http.set(Fixture.spotify, Fixture.playing("two", at: 5)); await http.set(Fixture.lrclib, Fixture.lyrics("two"))
        let second = await refresher(store).refresh(pairing: code, forced: false); XCTAssertEqual(second.track?.id, "two")
        time.advance(2); let burst = await refresher(store).refresh(pairing: code, forced: false); XCTAssertEqual(burst, second)
        let renewals = await http.count(Fixture.accounts); XCTAssertEqual(renewals, 1, "The renewed login is kept")
        let own = try JSONDecoder().decode(TokenSet.self, from: await store.read("widget-tokens")!); XCTAssertEqual(own.refresh, "second")
        let shared = await store.read("tokens"); XCTAssertNil(shared)
    }
    func testBadPairingCodes() throws {
        for text in ["", "CPL1-", "CPL1-%%%", "hello", "CPL1-" + Data("{}".utf8).base64EncodedString()] { XCTAssertNil(PairingCode(text)) }
        XCTAssertNil(PairingCode(try PairingCode(clientID: "", refresh: "r", settings: Settings()).encoded()))
        let wrapped = try PairingCode(clientID: "c", refresh: "r", settings: Settings()).encoded().map { String($0) }.joined(separator: "\n")
        XCTAssertNotNil(PairingCode(wrapped), "Line breaks from pasting do not matter")
    }
    func testErrorsAreShownAndRateLimitsShared() async throws {
        for (result, expected) in [(Result<HTTPResponse, APIError>.success(.init(status: 403)), DisplayStatus.accessDenied), (.failure(.offline), .offline), (.success(.init(status: 500)), .offline)] {
            let store = try await Fixture.store(); await http.set(Fixture.spotify, result)
            let value = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(value.status, expected)
        }
        let store = try await Fixture.store()
        await http.set(Fixture.spotify, .success(.init(status: 429, headers: ["Retry-After": "500"])))
        _ = await refresher(store).refresh(pairing: nil, forced: true); let before = await http.count(Fixture.spotify)
        _ = await refresher(store).refresh(pairing: nil, forced: true); let after = await http.count(Fixture.spotify)
        XCTAssertEqual(before, after, "A tap may not bypass Retry-After")
        let explained = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(explained.status, .limited)
        var ended = song(position: 0); ended.capturedAt = time.now().addingTimeInterval(-3000); try await save(ended, in: store)
        let over = await refresher(store).refresh(pairing: nil, forced: false); XCTAssertEqual(over.status, .limited, "Not \"Waiting for Spotify\" for hours")
        let engine = Fixture.engine(http, store, time); await engine.start()
        let view = await engine.view(); XCTAssertEqual(view.nextPoll, time.now().addingTimeInterval(500), "The app respects the widget's limit too")
    }
    func testRejectedLoginAndUnavailableLyrics() async throws {
        let store = try await Fixture.store()
        await http.set(Fixture.spotify, .success(.init(status: 401))); await http.set(Fixture.accounts, .success(.init(status: 400)))
        let rejected = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(rejected.status, .loginNeeded)
        await http.set(Fixture.spotify, Fixture.playing(at: 3)); await http.set(Fixture.lrclib, .success(.init(status: 500)))
        let value = await refresher(store).refresh(pairing: nil, forced: true)
        XCTAssertEqual(value.status, .lyricsUnavailable); XCTAssertEqual(value.track?.title, "Lantern one")
        await http.set(Fixture.lrclib, Fixture.lyrics()); await http.set(Fixture.spotify, Fixture.playing(at: 3, playing: false))
        let paused = await refresher(store).refresh(pairing: nil, forced: true); XCTAssertEqual(paused.status, .paused)
    }
    func testLateWidgetAnswerNeverOverwritesTheApp() async throws {
        let gate = GateHTTP(), store = try await Fixture.store(); try await save(song(position: 190), in: store); time.advance(20)
        let slow = WidgetRefresher(store: store, http: gate, lyrics: LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: gate)), time: time)
        let task = Task { await slow.refresh(pairing: nil, forced: false) }
        await gate.waitForRequests(1)
        let stopped = SongSnapshot(status: .stopped, capturedAt: time.now()); try await save(stopped, in: store)
        await gate.release(.init(status: 204))
        let result = await task.value; XCTAssertEqual(result, stopped)
        let saved = try JSONDecoder().decode(SongSnapshot.self, from: await store.read("snapshot")!); XCTAssertEqual(saved, stopped)
    }
    func testProviderLogMeasuresOnlyPlannedReloads() async throws {
        let store = MemoryStore(), start = Date(timeIntervalSince1970: 0), current = song(position: 190)
        await ProviderCall.record(TimelineBuilder.build(current, now: start), song: current, now: start, in: store)
        await ProviderCall.record(TimelineBuilder.build(current, now: start), song: current, now: start.addingTimeInterval(5), in: store)
        await ProviderCall.record(TimelineBuilder.build(current, now: start), song: current, now: start.addingTimeInterval(40), in: store)
        var calls = await ProviderCall.recent(in: store)
        XCTAssertEqual(calls.map(\.planned), [nil, nil, start.addingTimeInterval(15)])
        XCTAssertTrue(calls[2].summary.contains("planned +25 s")); XCTAssertFalse(calls[0].summary.contains("planned"))
        for index in 0..<50 { await ProviderCall.record(TimelineBuilder.build(current, now: start), song: current, now: start.addingTimeInterval(Double(index)), in: store) }
        calls = await ProviderCall.recent(in: store); XCTAssertEqual(calls.count, 30)
    }
}
