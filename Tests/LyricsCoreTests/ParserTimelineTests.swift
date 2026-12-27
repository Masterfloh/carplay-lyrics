import XCTest
@testable import LyricsCore

final class ParserTimelineTests: XCTestCase {
    func testFormatsAndOffset() {
        let lines = LRCParser.parse("[offset:-200]\n[00:01.20][00:03.456]Grüße 世界\n[00:02.50]\n[ar:Invented]\n[bad]ignored")
        // By LRC convention a negative offset shows lyrics later.
        XCTAssertEqual(lines.map(\.time), [1.4, 2.7, 3.656])
        XCTAssertEqual(lines.map(\.text), ["Grüße 世界", "", "Grüße 世界"])
        XCTAssertEqual(LRCParser.index(in: lines, at: 2.8), 1)
        XCTAssertEqual(LRCParser.parse("[offset:+500]\n[00:01.00]Sooner\n[00:00.20]First").map(\.time), [0, 0.5])
        XCTAssertEqual(LRCParser.parse("[00:01.00]<00:01.00>Paper <00:01.50>moon").first?.text, "Paper moon")
        XCTAssertEqual(LRCParser.parse("[00:01.00]A\r\n[00:02.00]B\r\n").map(\.text), ["A", "B"])
        XCTAssertNil(LRCParser.index(in: lines, at: -1))
    }
    func testEmptyBrokenDuplicateAndLong() {
        XCTAssertTrue(LRCParser.parse("").isEmpty)
        XCTAssertTrue(LRCParser.parse("[00:99.1]bad\n[foo]bad").isEmpty)
        XCTAssertEqual(LRCParser.parse("[00:00]A\n[00:00]B\n[00:00]B").first?.text, "A / B")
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
        XCTAssertEqual(timeline.entries[0].lines, 1...1)
        XCTAssertEqual(timeline.entries[1].date.timeIntervalSince(now), 2.5)
        XCTAssertEqual(timeline.entries.last?.date, now.addingTimeInterval(50))
        XCTAssertTrue(timeline.entries.last!.ended)
        XCTAssertEqual(timeline.reloadAfter, now.addingTimeInterval(51))
        let short = TimelineBuilder.build(song, now: now, maximumEntries: 3)
        XCTAssertEqual(short.entries.count, 2); XCTAssertFalse(short.entries.last!.ended)
        XCTAssertEqual(short.reloadAfter, now.addingTimeInterval(8.5), "A truncated schedule asks for the rest exactly where it stops")
        song.settings.widgetLead = 1
        XCTAssertEqual(TimelineBuilder.build(song, now: now).entries[1].date.timeIntervalSince(now), 1.5, "The lead moves only the widget")
        XCTAssertEqual(song.lineIndex(at: now.addingTimeInterval(1.6)), 1)
        song.isPlaying = false
        XCTAssertEqual(TimelineBuilder.build(song, now: now).entries.count, 1)
        XCTAssertEqual(song.lineIndex(at: now.addingTimeInterval(500)), 1)
    }
    func testFastLinesAreMergedNotDropped() {
        let now = Date(timeIntervalSince1970: 0)
        var song = SongSnapshot.demo(at: now, duration: 100)
        song.lines = [0, 1, 2, 5, 6, 90].enumerated().map { LyricLine(time: $1, text: "L\($0)") }
        song.settings.minimumLineDuration = 5
        let entries = TimelineBuilder.build(song, now: now).entries
        // The first change is exact; after it, lines within five seconds share an entry.
        XCTAssertEqual(entries.map(\.lines), [0...0, 1...3, 4...4, 5...5, nil])
        XCTAssertEqual(entries.map { $0.date.timeIntervalSince(now) }, [0, 1, 6, 90, 100])
        XCTAssertEqual(song.card(lines: entries[1].lines).current, "L1 / L2 / L3")
        XCTAssertEqual(song.card(lines: entries[1].lines).next, "L4")
        XCTAssertNil(song.lineIndex(at: now.addingTimeInterval(100)))
    }
    func testEveryLineAppearsExactlyOnceForRandomSongs() {
        var random = SeededRandom(seed: 2027)
        let now = Date(timeIntervalSince1970: 50_000)
        for round in 0..<300 {
            var time = 0.0
            let lines = (0..<(1 + random.int(120))).map { index -> LyricLine in
                time += Double(random.int(80)) / 10 + 0.1
                return LyricLine(time: time, text: random.int(9) == 0 ? "" : "L\(index)")
            }
            var settings = Settings(); settings.offset = Double(random.int(60) - 30) / 10; settings.minimumLineDuration = Double(1 + random.int(8))
            let position = Double(random.int(Int(time) + 1))
            let song = SongSnapshot(track: Track(id: "r", title: "R", artists: ["R"], album: "", duration: time + 5), lines: lines, status: .synced,
                                    position: position, capturedAt: now, isPlaying: true, settings: settings)
            let timeline = TimelineBuilder.build(song, now: now)
            let shown = timeline.entries.compactMap(\.lines).flatMap { Array($0) }
            XCTAssertEqual(shown, Array(shown.min().map { $0...(shown.max()!) } ?? 0...0).filter { _ in !shown.isEmpty }, "round \(round)")
            XCTAssertEqual(timeline.entries.first?.date, now); XCTAssertTrue(timeline.entries.last!.ended)
            let dates = timeline.entries.map(\.date)
            for (a, b) in zip(dates.dropFirst(), dates.dropFirst(2)).dropLast() { XCTAssertGreaterThanOrEqual(b.timeIntervalSince(a), settings.minimumLineDuration) }
            for entry in timeline.entries.dropLast() { XCTAssertEqual(entry.lines?.lowerBound, song.lineIndex(at: entry.date.addingTimeInterval(0.0001)), "round \(round)") }
        }
    }
    func testNextChangeAndReanchoring() {
        let now = Date(timeIntervalSince1970: 0)
        var song = SongSnapshot.demo(at: now, duration: 20); song.settings.offset = -0.5
        XCTAssertEqual(song.nextChange(after: now), now.addingTimeInterval(0.5))
        XCTAssertEqual(song.nextChange(after: now.addingTimeInterval(1)), now.addingTimeInterval(6.5))
        XCTAssertEqual(song.nextChange(after: now.addingTimeInterval(19)), now.addingTimeInterval(20))
        XCTAssertNil(song.nextChange(after: now.addingTimeInterval(21)))
        let later = song.reanchored(at: now.addingTimeInterval(7))
        XCTAssertEqual(later.position, 7); XCTAssertEqual(later.epoch, song.epoch); XCTAssertEqual(later.nextChange(after: now.addingTimeInterval(7)), now.addingTimeInterval(12.5))
        song.isPlaying = false; XCTAssertNil(song.nextChange(after: now))
    }
    func testIdleTimelinesRespectTheReloadBudget() {
        let now = Date(timeIntervalSince1970: 0)
        for status in DisplayStatus.allCases {
            let timeline = TimelineBuilder.build(SongSnapshot(status: status, capturedAt: now), now: now)
            XCTAssertEqual(timeline.entries.count, 1)
            if let reload = timeline.reloadAfter { XCTAssertGreaterThanOrEqual(reload.timeIntervalSince(now), 120) }
        }
        XCTAssertNil(TimelineBuilder.build(SongSnapshot(status: .stopped), now: now).reloadAfter)
        var ending = SongSnapshot.demo(at: now, duration: 100); ending.position = 99.5
        XCTAssertEqual(TimelineBuilder.build(ending, now: now).reloadAfter, now.addingTimeInterval(15))
        let over = TimelineBuilder.build(ending, now: now.addingTimeInterval(10))
        XCTAssertEqual(over.entries, [LyricEntry(date: now.addingTimeInterval(10), lines: nil, ended: true)])
    }
    func testCardsForIntroBreaksMergesAndStates() {
        var song = SongSnapshot.demo(at: Date(timeIntervalSince1970: 0), duration: 60)
        song.track?.title = "Lantern"
        song.lines = [.init(time: 5, text: "One"), .init(time: 10, text: ""), .init(time: 20, text: "Two")]
        XCTAssertEqual(song.card(lines: nil), CardContent(title: "Lantern", current: "♪", next: "One"))
        XCTAssertEqual(song.card(lines: 0...0), CardContent(title: "Lantern", current: "One", next: ""))
        XCTAssertEqual(song.card(lines: 1...1), CardContent(title: "Lantern", current: "♪", next: "Two"))
        XCTAssertEqual(song.card(lines: 2...2), CardContent(title: "Lantern", current: "Two", next: ""))
        XCTAssertEqual(song.card(lines: 1...9), CardContent(title: "Lantern", current: "Two", next: ""), "A stale range is clamped")
        XCTAssertEqual(song.card(at: Date(timeIntervalSince1970: 70)), CardContent(title: "Lantern", status: "Waiting for Spotify"))
        XCTAssertEqual(song.card(at: Date(timeIntervalSince1970: 6)).current, "One")
        song.status = .paused; XCTAssertEqual(song.card(lines: 0...0).status, "Paused")
        for status in DisplayStatus.allCases where ![.synced, .paused, .offline].contains(status) {
            let card = SongSnapshot(status: status).card(lines: nil)
            XCTAssertEqual(card, CardContent(title: "CarPlay Lyrics", status: status.message)); XCTAssertFalse(card.status.isEmpty)
        }
        let long = CardContent(title: "T", current: String(repeating: "世", count: 900), next: String(repeating: "🌙", count: 900)).limited()
        XCTAssertLessThanOrEqual(long.current.utf8.count, 600); XCTAssertEqual(long.current.count, 200); XCTAssertEqual(long.title, "T")
    }
}

struct SeededRandom {
    var seed: UInt64
    mutating func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed }
    mutating func int(_ maximum: Int) -> Int { Int(next() % UInt64(max(1, maximum))) }
}
