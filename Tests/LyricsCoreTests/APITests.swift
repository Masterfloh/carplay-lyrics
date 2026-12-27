import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import LyricsCore

actor FakeHTTP: HTTPTransport {
    var responses: [Result<HTTPResponse, APIError>]
    private(set) var requests: [URLRequest] = []
    init(_ responses: [Result<HTTPResponse, APIError>]) { self.responses = responses }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw APIError.offline }
        return try responses.removeFirst().get()
    }
}
struct FixedTime: TimeSource {
    var value = Date(timeIntervalSince1970: 1000)
    func now() -> Date { value }
    func uptime() -> Double { value.timeIntervalSince1970 }
}

final class APITests: XCTestCase, @unchecked Sendable {
    func testOAuthExactCallbackAndEncoding() throws {
        let url = OAuth.authorizationURL(clientID: "test", challenge: "challenge", state: "abc")
        XCTAssertEqual(url.host, "accounts.spotify.com")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(query.first { $0.name == "scope" }?.value, "user-read-currently-playing user-read-playback-state")
        XCTAssertEqual(try OAuth.callbackCode(URL(string: "carplay-lyrics-auth://callback?state=abc&code=ok")!, expectedState: "abc"), "ok")
        for input in ["https://callback?state=abc&code=ok", "carplay-lyrics-auth://callback?state=wrong&code=ok", "carplay-lyrics-auth://callback?state=abc&state=abc&code=ok", "carplay-lyrics-auth://callback?state=abc&error=denied", "carplay-lyrics-auth://callback/wrong?state=abc&code=ok"] {
            XCTAssertThrowsError(try OAuth.callbackCode(URL(string: input)!, expectedState: "abc"))
        }
        XCTAssertEqual(String(data: OAuth.form(["x": "a+b &ü"]), encoding: .utf8), "x=a%2Bb%20%26%C3%BC")
    }
    func testStatusAndRetryAfterMatrix() throws {
        let now = Date(timeIntervalSince1970: 0)
        try HTTPValidation.validate(.init(status: 204), now: now)
        for (code, expected) in [(401, APIError.unauthorized), (403, .forbidden), (404, .notFound), (500, .server(500))] {
            XCTAssertThrowsError(try HTTPValidation.validate(.init(status: code), now: now)) { XCTAssertEqual($0 as? APIError, expected) }
        }
        for code in [429, 503] {
            XCTAssertThrowsError(try HTTPValidation.validate(.init(status: code, headers: ["Retry-After": "75"]), now: now)) {
                XCTAssertEqual($0 as? APIError, .throttled(until: now.addingTimeInterval(75)))
            }
        }
        XCTAssertEqual(HTTPValidation.retryDate("Thu, 01 Jan 1970 00:02:00 GMT", now: now), now.addingTimeInterval(120))
        for bad in [nil, "bad", "-1", "nan"] { XCTAssertEqual(HTTPValidation.retryDate(bad, now: now), now.addingTimeInterval(60)) }
        XCTAssertThrowsError(try HTTPValidation.decode(Settings.self, response: .init(status: 200, data: Data("broken".utf8))))
        XCTAssertTrue(APIError.offline.localizedDescription.contains("Network"))
    }
    func testLoginRefreshRotationAndLogout() async throws {
        let http = FakeHTTP([
            .success(.init(status: 200, data: Data(#"{"access_token":"test-a","refresh_token":"test-r","expires_in":3600}"#.utf8))),
            .success(.init(status: 200, data: Data(#"{"access_token":"test-b","refresh_token":"test-r2","expires_in":3600}"#.utf8))),
            .success(.init(status: 200, data: Data(#"{"access_token":"test-c","expires_in":3600}"#.utf8)))])
        let store = MemoryStore(), time = FixedTime()
        let manager = TokenManager(clientID: "test-client", store: store, http: http, clock: time)
        try await manager.authorize(code: "test-code", verifier: "test-verifier")
        let initial = try await manager.accessToken(); XCTAssertEqual(initial, "test-a")
        let rotated = try await manager.accessToken(force: true); XCTAssertEqual(rotated, "test-b")
        let last = try await manager.accessToken(force: true); XCTAssertEqual(last, "test-c")
        let saved = try await manager.saved(); XCTAssertEqual(saved?.refresh, "test-r2")
        let requests = await http.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(String(data: requests[0].httpBody!, encoding: .utf8)!.contains("code_verifier=test-verifier"))
        XCTAssertFalse(String(data: requests[0].httpBody!, encoding: .utf8)!.contains("client_secret"))
        try await manager.logout(); let missing = try await manager.saved(); XCTAssertNil(missing)
        do { _ = try await manager.accessToken(); XCTFail("Expected login needed") } catch { XCTAssertEqual(error as? APIError, .unauthorized) }
    }
    func testExpiredTokenAndFailedRefreshDoesNotDestroyLogin() async throws {
        let store = MemoryStore()
        let token = TokenSet(access: "expired", refresh: "test-r", expiresAt: .distantPast, clientID: "c")
        try await store.write(JSONEncoder().encode(token), for: "tokens")
        let manager = TokenManager(clientID: "c", store: store, http: FakeHTTP([.failure(.offline)]), clock: FixedTime())
        do { _ = try await manager.accessToken(); XCTFail("Expected offline") } catch { XCTAssertEqual(error as? APIError, .offline) }
        let saved = try await manager.saved(); XCTAssertEqual(saved, token)
        let other = TokenManager(clientID: "different", store: store, http: FakeHTTP([]))
        let unmatched = try await other.saved(); XCTAssertNil(unmatched)
    }
    func testPlaybackKindsAndMissingPosition() async throws {
        let base: [String: Any] = ["id": "track", "name": "Lantern Road", "duration_ms": 180000, "artists": [["name": "Test Artist"]], "album": ["name": "Test"], "type": "track"]
        for kind in ["normal", "podcast", "local", "ad", "private", "missing-position"] {
            var item = base
            if kind == "podcast" { item["type"] = "episode" }
            if kind == "local" { item["is_local"] = true }
            var payload: [String: Any] = ["item": item, "is_playing": true, "currently_playing_type": kind == "ad" ? "ad" : "track"]
            if kind != "missing-position" { payload["progress_ms"] = 60000 }
            if kind == "private" { payload["device"] = ["is_private_session": true] }
            let http = FakeHTTP([.success(.init(status: 200, data: try JSONSerialization.data(withJSONObject: payload)))])
            let reading = try await SpotifyClient(http: http).current(token: "test", now: .now)
            XCTAssertEqual(reading.status, kind == "normal" ? .synced : .unsupported, kind)
            if kind == "normal" { XCTAssertEqual(reading.position, 60); XCTAssertEqual(reading.track?.artists, ["Test Artist"]) }
        }
    }
    func testNothingPlayingAndReadStateFallback() async throws {
        let http = FakeHTTP([.success(.init(status: 204)), .success(.init(status: 200, data: Data(#"{"item":null}"#.utf8)))])
        let reading = try await SpotifyClient(http: http).current(token: "test", now: .now)
        XCTAssertEqual(reading.status, .nothingPlaying)
        let requests = await http.requests
        XCTAssertEqual(requests.last?.url?.path, "/v1/me/player")
    }
}
