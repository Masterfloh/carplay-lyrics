#if DEBUG
import Foundation
import LyricsCore

/// Launch arguments for UI tests. Not part of Release builds.
enum TestSupport {
    static var usesFakeServices: Bool { ProcessInfo.processInfo.arguments.contains("-fake-services") }
    static var resets: Bool { ProcessInfo.processInfo.arguments.contains("-reset") }
    static func reset(_ storage: SharedStorage) async {
        for key in ["settings", "tokens", "snapshot", "event-log", "spotify-policy", "widget-log"] { try? await storage.write(nil, for: key) }
        UserDefaults.standard.removeObject(forKey: "session-alive")
    }
}
/// Approves every login, like a user who taps "Agree".
struct FakeBrowser: LoginBrowser {
    func open(_ url: URL) async throws -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(OAuth.redirectURI)?code=fake&state=\(state)")!
    }
}
/// Spotify and LRCLIB with one invented song that plays in real time.
struct FakeServices: HTTPTransport {
    private let start = Date()
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let url = request.url!
        switch (url.host, url.path) {
        case ("accounts.spotify.com", _):
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            guard body.contains("client_id=ui-test-client") else { return HTTPResponse(status: 400) }
            return json(#"{"access_token":"fake","refresh_token":"fake","expires_in":3600}"#)
        case ("api.spotify.com", _):
            let position = Date().timeIntervalSince(start).truncatingRemainder(dividingBy: 200)
            return json("""
            {"is_playing":true,"progress_ms":\(Int(position * 1000)),"currently_playing_type":"track","item":{"id":"fake","name":"Paper Lanterns",
             "duration_ms":200000,"artists":[{"name":"The Inventions"}],"album":{"name":"Test"},"type":"track"}}
            """)
        case (_, "/api/get"):
            let lines = (0..<60).map { String(format: "[%02d:%02d.00]Invented line %d", $0 * 3 / 60, $0 * 3 % 60, $0 + 1) }.joined(separator: "\n")
            let record = LyricsRecord(id: 1, trackName: "Paper Lanterns", artistName: "The Inventions", albumName: "Test", duration: 200, syncedLyrics: lines)
            return HTTPResponse(status: 200, data: try JSONEncoder().encode(record))
        default: return json("[]")
        }
    }
    private func json(_ text: String) -> HTTPResponse { HTTPResponse(status: 200, data: Data(text.utf8)) }
}
#endif
