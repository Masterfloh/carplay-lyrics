import XCTest
@testable import LyricsCore

final class ParserTimelineTests: XCTestCase {
    func testFormatsAndOffset() {
        let lines = LRCParser.parse("[offset:-200]\n[00:01.20][00:03.456]Grüße 世界\n[00:02.50]\n[ar:Invented]\n[bad]ignored")
        XCTAssertEqual(lines.map(\.time), [1, 2.3, 3.256])
        XCTAssertEqual(lines.map(\.text), ["Grüße 世界", "", "Grüße 世界"])
        XCTAssertEqual(LRCParser.index(in: lines, at: 2.4), 1)
        XCTAssertNil(LRCParser.index(in: lines, at: -1))
    }
    func testEmptyBrokenDuplicateAndLong() {
        XCTAssertTrue(LRCParser.parse("").isEmpty)
        XCTAssertTrue(LRCParser.parse("[00:99.1]bad\n[foo]bad").isEmpty)
        XCTAssertEqual(LRCParser.parse("[00:00]A\n[00:00]B\n[00:00]B").first?.text, "A / B / B")
        XCTAssertEqual(LRCParser.parse("[1000:00.001]Long").first?.time, 60_000.001)
        XCTAssertNil(LRCParser.index(in: [], at: 1))
        XCTAssertNil(LRCParser.index(in: [LyricLine(time: 0, text: "A")], at: .nan))
    }
    func testRandomInputsNeverCrash() {
        var random = SeededRandom(seed: 719)
        let chars = Array("[]0123456789:.+-offset abcä世界\n")
        for _ in 0..<600 {
            let raw = String((0..<random.int(500)).map { _ in chars[random.int(chars.count)] })
            let parsed = LRCParser.parse(raw)
            XCTAssertTrue(parsed.allSatisfy { $0.time.isFinite && $0.time >= 0 })
            XCTAssertEqual(parsed.map(\.time), parsed.map(\.time).sorted())
        }
    }
    func testTimelineExactTimesPauseEndOffsetAndCap() {
        let now = Date(timeIntervalSince1970: 100)
        var song = SongSnapshot.demo(at: now, duration: 60)
        song.position = 10; song.settings.offset = -0.5; song.settings.minimumLineDuration = 1
        let timeline = TimelineBuilder.build(song, now: now)
        XCTAssertEqual(timeline.entries[0].index, 1)
        XCTAssertEqual(timeline.entries[1].date.timeIntervalSince(now), 2.5)
        XCTAssertEqual(timeline.entries.last?.date, now.addingTimeInterval(50))
        XCTAssertTrue(timeline.entries.last!.ended)
        XCTAssertEqual(TimelineBuilder.build(song, now: now, maximumEntries: 3).entries.count, 3)
        song.isPlaying = false
        XCTAssertEqual(TimelineBuilder.build(song, now: now).entries.count, 1)
        XCTAssertEqual(song.lineIndex(at: now.addingTimeInterval(500)), 1)
    }
    func testFastLinesAndLongGaps() {
        let now = Date(timeIntervalSince1970: 0)
        var song = SongSnapshot.demo(at: now, duration: 100)
        song.lines = [0, 1, 2, 5, 6, 90].map { LyricLine(time: $0, text: "Invented") }
        XCTAssertEqual(TimelineBuilder.build(song, now: now).entries.compactMap(\.index), [0, 3, 5])
        XCTAssertNil(song.lineIndex(at: now.addingTimeInterval(100)))
    }
}

struct SeededRandom {
    var seed: UInt64
    mutating func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    mutating func int(_ maximum: Int) -> Int { Int(next() % UInt64(max(1, maximum))) }
}
