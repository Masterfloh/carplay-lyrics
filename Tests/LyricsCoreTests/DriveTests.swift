import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import LyricsCore

final class ManualTime: TimeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var seconds = 0.0
    func advance(_ value: Double) { lock.lock(); defer { lock.unlock() }; seconds += value }
    func uptime() -> Double { lock.lock(); defer { lock.unlock() }; return seconds }
    func now() -> Date { Date(timeIntervalSince1970: uptime()) }
}

/// The simulated outside world: a phone playing music plus the Spotify and LRCLIB servers. It keeps its own truth,
/// which the tests compare with what the app and the widget would display.
actor DriveWorld: HTTPTransport {
    struct Song { var duration: Double; var lines: [LyricLine] }
    let time: ManualTime
    let songs: [Song]
    private var random: SeededRandom
    private var base = 0.0, anchor = 0.0
    private(set) var index = 0, playing = true, finished = false
    /// The last moment at which something happened that the app can only notice with its next successful poll.
    private(set) var disturbedAt = 0.0
    var online = true
    private var access = "access-0", refresh = "refresh-0", tokenExpiry = 3600.0, issued = 0
    private(set) var calls: [String: Int] = [:], failures = 0, violations: [String] = []
    private var blockedUntil: [String: Double] = [:]

    init(time: ManualTime, seed: UInt64, songs count: Int) {
        self.time = time
        var random = SeededRandom(seed: seed)
        songs = (0..<count).map { index in
            let duration = Double(200 + random.int(80))
            var lines: [LyricLine] = [], at = Double(random.int(150)) / 10
            while at < duration - 3 {
                lines.append(LyricLine(time: (at * 100).rounded() / 100, text: random.int(12) == 0 ? "" : "Song \(index) line \(lines.count)"))
                at += 0.8 + Double(random.int(70)) / 10
            }
            return Song(duration: duration, lines: lines)
        }
        self.random = random
    }
    var position: Double { min(songs[index].duration, base + (playing ? time.uptime() - anchor : 0)) }
    private func set(position: Double) { base = position; anchor = time.uptime(); disturbedAt = anchor }
    func pause(_ value: Bool) { guard value == playing else { return }; let at = position; playing = !value; set(position: at) }
    func seek() { set(position: Double(random.int(Int(songs[index].duration) - 10))) }
    func skip() { if index + 1 < songs.count { index += 1; set(position: 0) } }
    func setOnline(_ value: Bool) { if online != value { online = value; disturbedAt = time.uptime() } }
    /// Moves on to the next song by itself, as Spotify does.
    func advanceSongs() {
        guard playing, base + time.uptime() - anchor >= songs[index].duration else { return }
        if index + 1 < songs.count { index += 1; set(position: 0) } else { finished = true }
    }

    func send(_ request: URLRequest) throws -> HTTPResponse {
        let host = request.url!.host!, now = time.uptime()
        calls[host, default: 0] += 1
        if let until = blockedUntil[host], now < until { violations.append("\(host) called \(until - now) s before Retry-After") }
        guard online else { failures += 1; disturbedAt = now; time.advance(0.1); throw APIError.offline }
        let latency = 0.05 + Double(random.int(80)) / 100
        // Measured somewhere in the middle of the request, but not exactly there.
        let share = 0.3 + Double(random.int(40)) / 100
        time.advance(latency * share); advanceSongs()
        defer { time.advance(latency * (1 - share)) }
        switch random.int(120) {
        case 0: failures += 1; disturbedAt = now; return HTTPResponse(status: 500)
        case 1: failures += 1; disturbedAt = now + 8; blockedUntil[host] = time.uptime() + 5; return HTTPResponse(status: 429, headers: ["Retry-After": "8"])
        case 2: failures += 1; disturbedAt = now; return HTTPResponse(status: 200, data: Data("{broken".utf8))
        case 3: failures += 1; disturbedAt = now + 12; time.advance(12); throw APIError.offline
        case 4 where host == Fixture.spotify: access = "revoked"
        default: break
        }
        switch host {
        case Fixture.accounts:
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            guard body.contains("refresh_token=\(refresh)&") || body.hasSuffix("refresh_token=\(refresh)") else {
                violations.append("Outdated refresh token used"); return HTTPResponse(status: 400)
            }
            issued += 1; access = "access-\(issued)"; refresh = "refresh-\(issued)"; tokenExpiry = time.uptime() + 3600
            return HTTPResponse(status: 200, data: Data(#"{"access_token":"\#(access)","refresh_token":"\#(refresh)","expires_in":3600}"#.utf8))
        case Fixture.lrclib:
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let title = query.first { $0.name == "track_name" }!.value!, id = Int(title.split(separator: " ")[1])!
            let text = songs[id].lines.map { line in
                String(format: "[%02d:%05.2f]", Int(line.time) / 60, line.time.truncatingRemainder(dividingBy: 60)) + line.text
            }.joined(separator: "\n")
            let record = LyricsRecord(id: id, trackName: title, artistName: "Invented", albumName: "Drive", duration: songs[id].duration, syncedLyrics: text)
            return HTTPResponse(status: 200, data: request.url!.path.hasSuffix("search") ? try JSONEncoder().encode([record]) : try JSONEncoder().encode(record))
        default:
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(access)", time.uptime() < tokenExpiry else { return HTTPResponse(status: 401) }
            return try Fixture.playing(String(index), at: position, playing: playing, duration: songs[index].duration).get()
        }
    }
}

final class DriveTests: XCTestCase, @unchecked Sendable {
    /// Three hours, 45 songs, one-second steps. Checks the app's line and the line iOS would show from the widget's schedule.
    func testLongDrives() async throws {
        // CI adds more seeds, still fixed, so every failure can be repeated.
        let extra = UInt64(ProcessInfo.processInfo.environment["EXTRA_DRIVES"] ?? "") ?? 0
        for seed in [UInt64(45), 719, 20_261_227] + (0..<extra).map({ 1000 + $0 }) { try await drive(seed: seed) }
    }
    private func drive(seed: UInt64) async throws {
        let time = ManualTime(), world = DriveWorld(time: time, seed: seed, songs: 45), store = MemoryStore()
        try await store.write(JSONEncoder().encode(TokenSet(access: "access-0", refresh: "refresh-0", expiresAt: Date(timeIntervalSince1970: 3600), clientID: "c")), for: "tokens")
        let repository = LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: world))
        let engine = SessionEngine(settings: Settings(), tokens: TokenManager(clientID: "c", store: store, http: world, clock: time),
                                   lyrics: repository, http: world, store: store, time: time)
        await engine.start()
        var random = SeededRandom(seed: seed &+ 1), monitor = SessionMonitor(now: time.now()), log = EventLog()
        var widget = SongSnapshot(), timeline = LyricTimeline(entries: [], reloadAfter: nil), revision = -1
        var tunnelEnds = -1.0, callEnds = -1.0
        var events = 0, reloads = 0, checked = 0, steps = 0, tunnels = 0, phoneCalls = 0, seen: Set<Int> = []
        while time.uptime() < 3 * 3600 {
            time.advance(1); steps += 1
            let now = time.uptime()
            await world.advanceSongs()
            if now >= callEnds, callEnds > 0 { await world.pause(false); callEnds = -1 }
            if now >= tunnelEnds { await world.setOnline(true) }
            if callEnds < 0 {
                switch random.int(1400) {
                case 0...5: let playing = await world.playing; await world.pause(playing); events += 1
                case 6...9: await world.seek(); events += 1
                case 10...13: await world.skip(); events += 1
                case 14...15: tunnelEnds = now + Double(20 + random.int(160)); await world.setOnline(false); tunnels += 1; events += 1
                case 16: callEnds = now + Double(15 + random.int(60)); await world.pause(true); phoneCalls += 1; events += 1
                default: break
                }
            }
            // iOS suspends the app during a call, but the widget's schedule goes on.
            if callEnds < 0 {
                for note in monitor.tick(now: time.now(), audio: "running") { log.add(note, at: time.now()) }
                var view = await engine.view()
                if time.now() >= view.nextPoll { await engine.poll(); view = await engine.view() }
                if view.needsLyrics { await engine.fetchLyrics(); view = await engine.view() }
                if view.reloadRevision != revision {
                    revision = view.reloadRevision; reloads += 1; widget = view.song; timeline = TimelineBuilder.build(widget, now: time.now())
                }
            }
            await world.advanceSongs()
            if await world.finished { break }
            let index = await world.index, position = await world.position, disturbed = await world.disturbedAt, online = await world.online
            seen.insert(index)
            // Within 20 s of the last disturbance everything must be right again. In a tunnel nobody can know.
            guard online, callEnds < 0, time.uptime() - disturbed > 20 else { continue }
            guard testRun?.failureCount == 0 else { return }
            checked += 1
            let lines = world.songs[index].lines, view = await engine.view()
            let label = "seed \(seed), \(Int(time.uptime())) s, song \(index) at \(position), \(view.diagnostic), next poll in \(Int(view.nextPoll.timeIntervalSince(time.now()))) s"
            XCTAssertEqual(view.song.track?.id, String(index), label)
            func acceptable(_ tolerance: Double) -> ClosedRange<Int> {
                (LRCParser.index(in: lines, at: position - tolerance) ?? -1)...(LRCParser.index(in: lines, at: position + tolerance) ?? -1)
            }
            // The last line may give way to "Waiting for Spotify" a moment before the song really ends.
            let closing = world.songs[index].duration - position < 1.5
            let shown = view.song.lineIndex(at: time.now()) ?? -1
            XCTAssertTrue(acceptable(0.8).contains(shown) || closing && view.song.hasEnded(at: time.now()), "App shows \(shown), expected \(acceptable(0.8)): \(label)")
            let entry = try XCTUnwrap(timeline.entries.last { $0.date <= time.now() })
            let group = entry.lines ?? (-1 ... -1)
            XCTAssertTrue(group.overlaps(acceptable(1.5)) || closing && entry.ended, "Widget shows \(group), expected \(acceptable(1.5)): \(label)")
            if group.lowerBound >= 0 { XCTAssertEqual(widget.lines[group], lines[group], label) }
        }
        let world2 = await (world.violations, world.calls, world.failures)
        XCTAssertEqual(world2.0, [], "seed \(seed)")
        if seed < 1000 || seed > 1_000_000 {
            // These say something about the scenario, not about the app: the chosen seeds must cover every kind of trouble.
            XCTAssertGreaterThan(seen.count, 35); XCTAssertGreaterThan(tunnels, 3); XCTAssertGreaterThan(phoneCalls, 0); XCTAssertGreaterThan(world2.2, 20)
            XCTAssertGreaterThan(monitor.gapCount, 0, "Phone calls are recorded as gaps")
        }
        XCTAssertGreaterThan(Double(checked) / Double(steps), 0.35, "The drive must be checkable for long stretches")
        XCTAssertLessThan(world2.1[Fixture.spotify]!, 4700); XCTAssertGreaterThan(world2.1[Fixture.accounts]!, 2)
        XCTAssertLessThan(world2.1[Fixture.lrclib]!, 45 * 4 + 40)
        // Song change and lyrics each need a reload; every event a few more. Anything beyond would burn iOS's budget.
        XCTAssertLessThan(reloads, seen.count * 3 + events * 4 + world2.2 * 2, "seed \(seed)")
        let cached = await repository.count; XCTAssertLessThanOrEqual(cached, 40); XCTAssertLessThanOrEqual(log.entries.count, EventLog.capacity)
        print("Drive \(seed): \(checked)/\(steps) steps checked, \(seen.count) songs, \(events) events, \(tunnels) tunnels, \(phoneCalls) calls, \(world2.2) failures, \(reloads) reloads, requests \(world2.1)")
    }
}
