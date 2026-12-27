import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct TokenSet: Codable, Sendable, Equatable {
    public var access: String
    public var refresh: String
    public var expiresAt: Date
    public var clientID: String
    public init(access: String, refresh: String, expiresAt: Date, clientID: String) {
        self.access = access; self.refresh = refresh; self.expiresAt = expiresAt; self.clientID = clientID
    }
}
private struct TokenResponse: Decodable, Sendable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Double
}

public actor TokenManager {
    private let store: any DataStore
    private let http: any HTTPTransport
    private let clock: any TimeSource
    private let clientID: String
    private var renewal: Task<TokenSet, Error>?
    private var revision = 0
    public init(clientID: String, store: any DataStore, http: any HTTPTransport, clock: any TimeSource = SystemTimeSource()) {
        self.clientID = clientID; self.store = store; self.http = http; self.clock = clock
    }
    public func saved() async throws -> TokenSet? {
        guard let data = try await store.read("tokens") else { return nil }
        guard let result = try? JSONDecoder().decode(TokenSet.self, from: data), result.clientID == clientID else { return nil }
        return result
    }
    public func authorize(code: String, verifier: String) async throws {
        revision += 1
        let version = revision
        let result = try await request(fields: ["grant_type": "authorization_code", "code": code, "code_verifier": verifier,
                                               "redirect_uri": OAuth.redirectURI, "client_id": clientID], oldRefresh: nil)
        guard revision == version else { throw CancellationError() }
        try await store.write(JSONEncoder().encode(result), for: "tokens")
    }
    public func logout() async throws {
        revision += 1; renewal?.cancel(); renewal = nil
        try await store.write(nil, for: "tokens")
    }
    public func accessToken(force: Bool = false) async throws -> String {
        guard let saved = try await saved() else { throw APIError.unauthorized }
        if !force && saved.expiresAt.timeIntervalSince(clock.now()) > 60 { return saved.access }
        if let renewal { return try await renewal.value.access }
        let version = revision
        let task = Task { try await self.request(fields: ["grant_type": "refresh_token", "refresh_token": saved.refresh, "client_id": self.clientID], oldRefresh: saved.refresh) }
        renewal = task
        defer { renewal = nil }
        let next = try await task.value
        guard revision == version else { throw CancellationError() }
        try await store.write(JSONEncoder().encode(next), for: "tokens")
        return next.access
    }
    private func request(fields: [String: String], oldRefresh: String?) async throws -> TokenSet {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"; request.httpBody = OAuth.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let response = try await http.send(request)
        if response.status == 400 { throw APIError.unauthorized }
        try HTTPValidation.validate(response, now: clock.now())
        let token = try HTTPValidation.decode(TokenResponse.self, response: response)
        guard !token.access_token.isEmpty, token.expires_in.isFinite, token.expires_in > 0,
              let refresh = token.refresh_token ?? oldRefresh, !refresh.isEmpty else { throw APIError.malformed }
        return TokenSet(access: token.access_token, refresh: refresh, expiresAt: clock.now().addingTimeInterval(token.expires_in), clientID: clientID)
    }
}

public struct PlaybackReading: Sendable {
    public var track: Track?
    public var position: Double?
    public var playing: Bool
    public var status: DisplayStatus
    public init(track: Track?, position: Double?, playing: Bool, status: DisplayStatus) {
        self.track = track; self.position = position; self.playing = playing; self.status = status
    }
}
private struct SpotifyPayload: Decodable {
    struct Artist: Decodable { let name: String }
    struct Album: Decodable { let name: String }
    struct Item: Decodable {
        let id: String?
        let name: String
        let duration_ms: Double?
        let artists: [Artist]?
        let album: Album?
        let is_local: Bool?
        let type: String?
    }
    struct Device: Decodable { let is_private_session: Bool? }
    let item: Item?
    let progress_ms: Double?
    let is_playing: Bool?
    let currently_playing_type: String?
    let device: Device?
}
public struct SpotifyClient: Sendable {
    private let http: any HTTPTransport
    public init(http: any HTTPTransport) { self.http = http }
    public func current(token: String, now: Date) async throws -> PlaybackReading {
        let first = try await fetch(path: "currently-playing", token: token, now: now)
        if first.status == .nothingPlaying { return try await fetch(path: "", token: token, now: now) }
        return first
    }
    private func fetch(path: String, token: String, now: Date) async throws -> PlaybackReading {
        let suffix = path.isEmpty ? "" : "/" + path
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player" + suffix)!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let response = try await http.send(request)
        try HTTPValidation.validate(response, now: now)
        if response.status == 204 { return PlaybackReading(track: nil, position: nil, playing: false, status: .nothingPlaying) }
        let value = try HTTPValidation.decode(SpotifyPayload.self, response: response)
        guard let item = value.item else { return PlaybackReading(track: nil, position: nil, playing: false, status: .nothingPlaying) }
        guard value.device?.is_private_session != true, value.currently_playing_type != "ad",
              item.type == nil || item.type == "track", item.is_local != true,
              let id = item.id, let duration = item.duration_ms, duration > 0, duration.isFinite,
              let progress = value.progress_ms, progress >= 0, progress.isFinite else {
            return PlaybackReading(track: nil, position: nil, playing: false, status: .unsupported)
        }
        return PlaybackReading(track: Track(id: id, title: item.name, artists: item.artists?.map(\.name) ?? [], album: item.album?.name ?? "", duration: duration / 1000),
                               position: min(duration, progress) / 1000, playing: value.is_playing ?? false, status: .synced)
    }
}
