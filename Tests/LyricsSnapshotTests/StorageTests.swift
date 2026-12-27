import XCTest
@testable import LyricsCore

/// The storage shared by app and widget, with a temporary folder in place of the App Group.
final class StorageTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testTwoProcessesShareTheGroupFolder() async throws {
        let sharing = SharingResolution(container: folder, groupID: "group.test", keychainGroup: nil)
        let app = SharedStorage(resolution: sharing), widget = SharedStorage(resolution: sharing)
        let song = SongSnapshot.demo(at: Date(timeIntervalSince1970: 100))
        try await app.saveSnapshot(song, mirror: false)
        let seen = await widget.loadSnapshot(); XCTAssertEqual(seen, song)
        try await app.write(nil, for: "snapshot"); let gone = await widget.loadSnapshot(); XCTAssertNil(gone)
    }
    func testDamagedFilesFallBackToDefaults() async throws {
        let storage = SharedStorage(resolution: SharingResolution(container: folder, groupID: "group.test", keychainGroup: nil))
        try await storage.write(Data("broken".utf8), for: "settings"); try await storage.write(Data("broken".utf8), for: "snapshot")
        let settings = await storage.loadSettings(), song = await storage.loadSnapshot()
        XCTAssertEqual(settings, Settings()); XCTAssertNil(song)
        do { try await storage.write(Data(count: 600_000), for: "snapshot"); XCTFail("Too large") } catch { XCTAssertNotNil(error.localizedDescription) }
    }
    func testRefreshTapCountsOnce() async throws {
        let storage = SharedStorage(resolution: SharingResolution(container: folder, groupID: "group.test", keychainGroup: nil))
        await storage.requestRefresh()
        let first = await storage.takeRefreshRequest(), second = await storage.takeRefreshRequest()
        XCTAssertTrue(first); XCTAssertFalse(second)
        try await storage.write(JSONEncoder().encode(Date().addingTimeInterval(-60)), for: "refresh-request")
        let old = await storage.takeRefreshRequest(); XCTAssertFalse(old, "An old tap must not fetch now")
    }
    func testWithoutAnySharingTheProcessStillKeepsItsData() async throws {
        let nothing = SharingResolution()
        XCTAssertFalse(nothing.available); XCTAssertTrue(nothing.description.contains("unavailable"))
        let storage = SharedStorage(resolution: nothing), key = "test-\(UUID().uuidString)"
        try await storage.write(Data([1, 2]), for: key)
        let value = try await storage.read(key); XCTAssertEqual(value, Data([1, 2]))
        try await storage.write(nil, for: key); let gone = try await storage.read(key); XCTAssertNil(gone)
    }
}
