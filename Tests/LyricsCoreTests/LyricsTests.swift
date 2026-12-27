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
