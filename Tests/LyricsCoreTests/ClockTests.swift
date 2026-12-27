import XCTest
@testable import LyricsCore

final class ClockTests: XCTestCase {
    let track = Track(id: "one", title: "Lantern Road", artists: ["Test Artist"], album: "Test", duration: 180)
    func testMidpointOffsetPauseResumeSeekAndRepeat() {
        var clock = PlaybackClock()
        XCTAssertEqual(clock.ingest(.init(track: track, position: 60, playing: true, requestStart: 10, responseTime: 10.4, sequence: 1)), .song)
        XCTAssertEqual(clock.position(at: 10.4), 60.2, accuracy: 0.00001)
        var settings = Settings(); settings.offset = -0.5
        let date = Date(timeIntervalSince1970: 0)
        let snapshot = clock.snapshot(lyrics: .init(status: .synced, lines: [.init(time: 0, text: "A"), .init(time: 60, text: "B")]), settings: settings, at: date, uptime: 10.4, generation: UUID())
        XCTAssertEqual(snapshot.lineIndex(at: date), 0)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 61, playing: false, requestStart: 11, responseTime: 11.4, sequence: 2)), .paused)
        XCTAssertEqual(clock.position(at: 100), 61)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 61, playing: true, requestStart: 100, responseTime: 100, sequence: 3)), .resumed)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 20, playing: true, requestStart: 101, responseTime: 101, sequence: 4)), .seek)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 175, playing: true, requestStart: 102, responseTime: 102, sequence: 5)), .seek)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 0, playing: true, requestStart: 108, responseTime: 108, sequence: 6)), .repeated)
        var other = track; other.id = "two"
        XCTAssertEqual(clock.ingest(.init(track: other, position: 0, playing: true, requestStart: 109, responseTime: 109, sequence: 7)), .song)
        clock.reset(); XCTAssertNil(clock.track); XCTAssertEqual(clock.position(at: 200), 0)
    }
    func testDriftOutOfOrderAndMalformedSamples() {
        var clock = PlaybackClock()
        _ = clock.ingest(.init(track: track, position: 10, playing: true, requestStart: 0, responseTime: 0, sequence: 10))
        XCTAssertEqual(clock.ingest(.init(track: track, position: 12.2, playing: true, requestStart: 2, responseTime: 2, sequence: 11)), .none)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 70, playing: true, requestStart: 1, responseTime: 3, sequence: 9)), .ignored)
        XCTAssertEqual(clock.position(at: 3), 13.2, accuracy: 0.0001)
        XCTAssertEqual(clock.position(at: .nan), 12.2)
        for value in [Double.nan, .infinity, -1] {
            XCTAssertEqual(clock.ingest(.init(track: track, position: value, playing: true, requestStart: 3, responseTime: 4, sequence: 12)), .ignored)
        }
        XCTAssertEqual(clock.ingest(.init(track: track, position: 0, playing: true, requestStart: 1, responseTime: 50, sequence: 12)), .ignored)
        XCTAssertEqual(clock.ingest(.init(track: track, position: 0, playing: true, requestStart: 4, responseTime: 3, sequence: 12)), .ignored)
        XCTAssertEqual(clock.position(at: 1000), 180)
    }
    func testPollBackoffAndServerDeadline() {
        let now = Date(timeIntervalSince1970: 0)
        var policy = PollPolicy()
        XCTAssertTrue(policy.mayPoll(at: now))
        policy.success(playing: true, now: now)
        XCTAssertFalse(policy.mayPoll(at: now.addingTimeInterval(2)))
        XCTAssertTrue(policy.mayPoll(at: now.addingTimeInterval(2.5)))
        policy.failure(.throttled(until: now.addingTimeInterval(800)), now: now)
        XCTAssertFalse(policy.mayPoll(at: now.addingTimeInterval(799)))
        policy.success(playing: false, now: now)
        XCTAssertEqual(policy.notBefore, now.addingTimeInterval(10))
        for _ in 0..<20 { policy.failure(.offline, now: now) }
        XCTAssertEqual(policy.failures, 8); XCTAssertEqual(policy.notBefore, now.addingTimeInterval(120))
        policy.failure(.unauthorized, now: now); XCTAssertEqual(policy.notBefore, now.addingTimeInterval(60))
    }
    func testSettingsValidationAndSerialization() throws {
        var settings = Settings(); settings.offset = 9; settings.textSize = 100; settings.minimumLineDuration = 0; settings.clientID = "  test \n"
        let clean = settings.validated()
        XCTAssertEqual(clean.offset, 3); XCTAssertEqual(clean.textSize, 34); XCTAssertEqual(clean.minimumLineDuration, 1); XCTAssertEqual(clean.clientID, "test")
        settings.offset = .nan; settings.textSize = .infinity; settings.minimumLineDuration = .nan
        XCTAssertEqual(settings.validated().offset, 0); XCTAssertEqual(settings.validated().textSize, 26); XCTAssertEqual(settings.validated().minimumLineDuration, 5)
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(clean)), clean)
        XCTAssertEqual(Track(id: "x", title: "", artists: [], album: "", duration: .nan).duration, 0)
        XCTAssertTrue(DisplayStatus.allCases.allSatisfy { !$0.message.isEmpty })
    }
}
