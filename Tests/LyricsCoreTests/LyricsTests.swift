import XCTest
@testable import LyricsCore

final class LyricsTests: XCTestCase, @unchecked Sendable {
    let track = Track(id: "one", title: "Lantern Road", artists: ["Test Artist", "Other"], album: "Test", duration: 180)
    func record(title: String = "Lantern Road", artist: String = "Test Artist", duration: Double = 180) -> LyricsRecord {
        .init(id: 1, trackName: title, artistName: artist, albumName: "Test", duration: duration, syncedLyrics: "[00:00.00]A lantern wakes\n[00:06.0]The paper moon")
    }
    func testMatchingRejectsWrongVersionsAndDuration() {
        for title in ["Lantern Road (Live)", "Lantern Road - Night Remix", "Lantern Road (Acoustic)", "Other Song"] {
            XCTAssertNil(LyricsMatcher.score(record(title: title), track: track))
        }
        XCTAssertNotNil(LyricsMatcher.score(record(title: "Lantern Road - 2025 Remaster"), track: track))
        XCTAssertNotNil(LyricsMatcher.score(record(title: "Lantern Road (feat. Friend)"), track: track))
        XCTAssertNotNil(LyricsMatcher.score(record(artist: "Other & Test Artist", duration: 182), track: track))
        XCTAssertNil(LyricsMatcher.score(record(duration: 190), track: track))
        XCTAssertNil(LyricsMatcher.score(record(artist: "Different Person"), track: track))
        XCTAssertEqual(LyricsMatcher.normalized("Grüße & Étoile"), "grusse etoile")
        XCTAssertNil(LyricsMatcher.best([], track: track))
    }
    func testTitleVariants() {
        for (input, expected) in [("Lantern Road (feat. Friend) - Night Remix", "Lantern Road - Night Remix"), ("Lantern Road feat. Friend - Live", "Lantern Road - Live"),
                                  ("Lantern Road (with Friend)", "Lantern Road"), ("Lantern Road - Remastered 2011", "Lantern Road"),
                                  ("Lantern Road (2011 Remastered Version)", "Lantern Road"), ("Lantern Road - 2009 Digital Remaster", "Lantern Road"),
                                  ("Dancing with Lanterns", "Dancing with Lanterns"), ("Remaster of Lanterns", "Remaster of Lanterns"),
                                  ("(feat. Friend)", "(feat. Friend)"), ("Grüße", "Grüße")] {
            XCTAssertEqual(LyricsMatcher.searchTitle(input), expected)
        }
        // A featured remix is still a remix.
        XCTAssertNil(LyricsMatcher.score(record(title: "Lantern Road (feat. Friend) - Night Remix"), track: track))
        var spaced = track; spaced.title = "Glow (U & I)"
        XCTAssertNotNil(LyricsMatcher.score(record(title: "Glow (U&I)"), track: spaced))
        var symbols = track; symbols.title = "???"
        XCTAssertNil(LyricsMatcher.score(record(title: "!!!"), track: symbols))
        XCTAssertNotNil(LyricsMatcher.score(record(title: "???"), track: symbols))
    }
    func testSyncedRecordWinsOverCloserUnsyncedOne() throws {
        var plain = record(); plain.id = 5; plain.syncedLyrics = nil; plain.plainLyrics = "Invented"
        var synced = record(duration: 182); synced.id = 6; synced.albumName = "Other release"
        XCTAssertEqual(LyricsMatcher.best([plain, synced], track: track)?.id, 6)
        var twin = synced; twin.id = 4
        XCTAssertEqual(LyricsMatcher.best([synced, twin], track: track)?.id, 4, "Ties are deterministic")
    }
    func testExactUnsyncedAnswerStillSearchesForSyncedLyrics() async throws {
        var plain = record(); plain.id = 5; plain.syncedLyrics = nil; plain.plainLyrics = "Invented"
        let http = FakeHTTP([.success(.init(status: 200, data: try JSONEncoder().encode(plain))), .success(.init(status: 200, data: try JSONEncoder().encode([record()])))])
        let result = try await LRCLIBClient(http: http).lyrics(for: track, now: .now)
        XCTAssertEqual(result.status, .synced); XCTAssertEqual(result.sourceID, 1)
        let search = await http.requests.last?.url?.query ?? ""
        XCTAssertTrue(search.contains("artist_name=Test%20Artist")); XCTAssertFalse(search.contains("Other"))
        let alone = FakeHTTP([.success(.init(status: 200, data: try JSONEncoder().encode(plain))), .success(.init(status: 200, data: Data("[]".utf8)))])
        let unsynced = try await LRCLIBClient(http: alone).lyrics(for: track, now: .now); XCTAssertEqual(unsynced.status, .unsynced)
    }
    func testIncompleteRecordDoesNotSpoilTheSearch() async throws {
        let body = #"[{"id":9,"trackName":null,"duration":null},{"id":1,"trackName":"Lantern Road","artistName":"Test Artist","albumName":null,"duration":180,"syncedLyrics":"[00:01.00]Invented"}]"#
        let http = FakeHTTP([.success(.init(status: 404)), .success(.init(status: 200, data: Data(body.utf8)))])
        let result = try await LRCLIBClient(http: http).lyrics(for: track, now: .now)
        XCTAssertEqual(result.status, .synced)
    }
    func testInstrumentalPlainMissingAndBrokenSync() {
        var value = record()
        XCTAssertEqual(value.result.lines.count, 2)
        value.instrumental = true; XCTAssertEqual(value.result.status, .instrumental)
        value.instrumental = false; value.syncedLyrics = "broken"; value.plainLyrics = "Invented plain line"
        XCTAssertEqual(value.result.status, .unsynced)
        value.plainLyrics = nil; XCTAssertEqual(value.result.status, .notFound)
    }
    func testMetadataSearchFallbackAndUserAgent() async throws {
        var wrong = record(duration: 200); wrong.id = 2
        let http = FakeHTTP([.success(.init(status: 404)), .success(.init(status: 200, data: try JSONEncoder().encode([wrong, record()])))])
        let result = try await LRCLIBClient(http: http).lyrics(for: track, now: .now)
        XCTAssertEqual(result.status, .synced); XCTAssertEqual(result.sourceID, 1)
        let requests = await http.requests
        XCTAssertEqual(requests[0].url?.path, "/api/get")
        XCTAssertTrue(requests[0].value(forHTTPHeaderField: "User-Agent")!.contains("CarPlayLyrics"))
        XCTAssertTrue(requests[0].url!.absoluteString.contains("duration=180"))
        XCTAssertEqual(requests[1].url?.path, "/api/search")
    }
    func testWrongMetadataGetFallsBackButServerErrorDoesNot() async throws {
        let http = FakeHTTP([.success(.init(status: 200, data: try JSONEncoder().encode(record(title: "Wrong")))), .success(.init(status: 200, data: Data("[]".utf8)))])
        let result = try await LRCLIBClient(http: http).lyrics(for: track, now: .now)
        XCTAssertEqual(result.status, .notFound)
        let fail = FakeHTTP([.success(.init(status: 500))])
        do { _ = try await LRCLIBClient(http: fail).lyrics(for: track, now: .now); XCTFail("Expected server failure") }
        catch { XCTAssertEqual(error as? APIError, .server(500)) }
        let count = await fail.requests.count; XCTAssertEqual(count, 1)
    }
    func testCachePositiveNegativeExpiryPersistenceAndThrottle() async throws {
        let now = Date(timeIntervalSince1970: 100)
        let store = MemoryStore()
        let http = FakeHTTP([.success(.init(status: 200, data: try JSONEncoder().encode(record())))])
        let repo = LyricsRepository(store: store, client: LRCLIBClient(http: http))
        let first = try await repo.lookup(track, now: now)
        let second = try await repo.lookup(track, now: now.addingTimeInterval(10))
        XCTAssertEqual(first, second)
        let calls = await http.requests.count; XCTAssertEqual(calls, 1)
        let reloaded = LyricsRepository(store: store, client: LRCLIBClient(http: FakeHTTP([])))
        let saved = try await reloaded.lookup(track, now: now.addingTimeInterval(20)); XCTAssertEqual(saved, first)
        let negativeHTTP = FakeHTTP([.success(.init(status: 404)), .success(.init(status: 200, data: Data("[]".utf8))), .success(.init(status: 429, headers: ["Retry-After": "100"]))])
        let negative = LyricsRepository(store: MemoryStore(), client: LRCLIBClient(http: negativeHTTP))
        let miss = try await negative.lookup(track, now: now); XCTAssertEqual(miss.status, .notFound)
        _ = try await negative.lookup(track, now: now.addingTimeInterval(60))
        do { _ = try await negative.lookup(track, now: now.addingTimeInterval(6 * 3600 + 1)); XCTFail("Expected throttle") } catch { XCTAssertTrue(error is APIError) }
        do { _ = try await negative.lookup(track, now: now.addingTimeInterval(6 * 3600 + 2)); XCTFail("Expected cached throttle") } catch { XCTAssertTrue(error is APIError) }
        let count = await negativeHTTP.requests.count; XCTAssertEqual(count, 3)
    }
    func testFullDiskDoesNotHideLyrics() async throws {
        struct BrokenStore: DataStore {
            func read(_ key: String) async throws -> Data? { throw CocoaError(.fileReadUnknown) }
            func write(_ data: Data?, for key: String) async throws { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let http = RouteHTTP(); await http.set(Fixture.lrclib, Fixture.lyrics())
        let repository = LyricsRepository(store: BrokenStore(), client: LRCLIBClient(http: http))
        let track = Track(id: "one", title: "Lantern one", artists: ["Invented"], album: "Drive", duration: 200)
        let result = try await repository.lookup(track, now: Date(timeIntervalSince1970: 0)); XCTAssertEqual(result.status, .synced)
        let again = try await repository.lookup(track, now: Date(timeIntervalSince1970: 1)); XCTAssertEqual(again, result)
    }
    func testCacheStaysBoundedAndSurvivesDamage() async throws {
        let store = MemoryStore()
        await store.write(Data("damaged".utf8), for: "lyrics-cache")
        let now = Date(timeIntervalSince1970: 100)
        let big = "[00:01.00]" + String(repeating: "lantern ", count: 12_000)
        let answers = try (0..<60).map { index -> Result<HTTPResponse, APIError> in
            var value = record(title: "Song \(index)"); value.syncedLyrics = big
            return .success(.init(status: 200, data: try JSONEncoder().encode(value)))
        }
        let repo = LyricsRepository(store: store, client: LRCLIBClient(http: FakeHTTP(answers)))
        for index in 0..<60 {
            var song = track; song.id = "\(index)"; song.title = "Song \(index)"
            _ = try await repo.lookup(song, now: now.addingTimeInterval(Double(index)))
        }
        let count = await repo.count; XCTAssertLessThanOrEqual(count, 40); XCTAssertGreaterThan(count, 5)
        let size = await store.read("lyrics-cache")?.count ?? 0; XCTAssertLessThanOrEqual(size, 1_500_000)
    }
    func testDirectoryStoreReadWriteRemoveAndRejectTraversal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DirectoryStore(directory: root)
        let empty = try await store.read("safe"); XCTAssertNil(empty)
        try await store.write(Data([1, 2]), for: "safe")
        let read = try await store.read("safe"); XCTAssertEqual(read, Data([1, 2]))
        try await store.write(nil, for: "safe")
        let removed = try await store.read("safe"); XCTAssertNil(removed)
        do { try await store.write(Data(), for: "../outside"); XCTFail("Expected invalid key") } catch { XCTAssertEqual(error as? APIError, .malformed) }
    }
}
