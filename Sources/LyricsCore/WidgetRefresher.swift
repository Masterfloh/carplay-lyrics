import Foundation

/// Lets the widget fetch for itself when re-signing broke every way to share data with the app. The code holds a
/// separate Spotify login, because Spotify replaces refresh tokens on use and two owners of one token lock each other out.
public struct PairingCode: Codable, Equatable, Sendable {
    public var clientID: String
    public var refresh: String
    public var settings: Settings
    static let prefix = "CPL1-"
    public init(clientID: String, refresh: String, settings: Settings) {
        self.clientID = clientID; self.refresh = refresh; self.settings = settings.validated()
    }
    public func encoded() throws -> String {
        Self.prefix + (try JSONEncoder().encode(self)).base64EncodedString()
    }
    public init?(_ text: String) {
        let compact = text.filter { !$0.isWhitespace }
        guard compact.hasPrefix(Self.prefix), compact.count < 8_000,
              let data = Data(base64Encoded: String(compact.dropFirst(Self.prefix.count))),
              let code = try? JSONDecoder().decode(PairingCode.self, from: data),
              !code.clientID.isEmpty, !code.refresh.isEmpty else { return nil }
        self = code; settings = code.settings.validated()
    }
}

/// Keeps the widget's own login apart from the app's in the same store.
public struct PrefixedStore: DataStore {
    private let base: any DataStore
    private let prefix: String
    public init(_ base: any DataStore, prefix: String) { self.base = base; self.prefix = prefix }
    public func read(_ key: String) async throws -> Data? { try await base.read(prefix + key) }
    public func write(_ data: Data?, for key: String) async throws { try await base.write(data, for: prefix + key) }
}

/// Fetches inside the widget extension when the app's data is missing, over or stale.
public struct WidgetRefresher: Sendable {
    /// The app confirms its snapshot at least every 30 s while it runs.
    public static let appHeartbeat = 30.0
    static let staleAfter = 90.0
    private let store: any DataStore
    private let http: any HTTPTransport
    private let lyrics: LyricsRepository
    private let time: any TimeSource
    public init(store: any DataStore, http: any HTTPTransport, lyrics: LyricsRepository, time: any TimeSource = SystemTimeSource()) {
        self.store = store; self.http = http; self.lyrics = lyrics; self.time = time
    }
    private func shared() async -> SongSnapshot? {
        guard let data = try? await store.read("snapshot") else { return nil }
        return try? JSONDecoder().decode(SongSnapshot.self, from: data)
    }
    /// `forced` is a tap on the widget's refresh button, which works even without a running session.
    public func refresh(pairing: PairingCode?, forced: Bool) async -> SongSnapshot {
        let original = await shared()
        let now = time.now()
        if let original, original.isDemo {
            // The demo needs no Spotify, and a tap on refresh must not end it. Without the app it simply runs out.
            return original.hasEnded(at: now) ? SongSnapshot(status: .stopped, capturedAt: now, settings: original.settings) : original
        }
        let age = original.map { now.timeIntervalSince($0.capturedAt) } ?? .infinity
        let login = await self.login(pairing: pairing)
        if let original, !forced {
            if case .own = login {
                // The app cannot reach us, so each request may be its signal that the song changed.
                if age < 5 { return original }
            } else {
                if original.status == .stopped { return original }
                guard original.hasEnded(at: now) || age > Self.staleAfter else { return original }
            }
        }
        var fallback = original ?? SongSnapshot(status: pairing == nil ? .sharingUnavailable : .loading, capturedAt: now)
        let tokens: TokenManager
        switch login {
        case .none:
            if original != nil, original?.status != .stopped { fallback.status = .loginNeeded }
            return fallback
        case .shared(let manager, let expires):
            // While the app runs it owns the login. Renewing here too could invalidate the token it is using.
            if age < Self.staleAfter, expires <= now.addingTimeInterval(60) { return fallback }
            tokens = manager
        case .own(let manager):
            if let pairing { fallback.settings = pairing.settings }
            tokens = manager
        }
        if let policy = await policy(), policy.serverDeadline > now { return Self.limited(fallback, now) }
        do {
            let (reading, started, received) = try await playback(tokens)
            var value = SongSnapshot(status: reading.status, capturedAt: received, settings: fallback.settings, generation: fallback.generation)
            if let track = reading.track, let position = reading.position {
                value.track = track; value.isPlaying = reading.playing
                value.position = position + (reading.playing ? received.timeIntervalSince(started) / 2 : 0)
                let found = (try? await lyrics.lookup(track, now: received)) ?? LyricsResult(status: .lyricsUnavailable)
                value.lines = found.lines
                value.status = found.status == .synced && !reading.playing ? .paused : found.status
            }
            // A newer poll, Stop or another session in the app always wins over this late answer.
            if let current = await shared(), current.capturedAt > (original?.capturedAt ?? .distantPast) || current.generation != original?.generation {
                return current
            }
            try? await store.write(JSONEncoder().encode(value), for: "snapshot")
            return value
        } catch {
            let failure = error as? APIError ?? .offline
            if case .throttled = failure {
                var policy = PollPolicy(); policy.failure(failure, now: now)
                try? await store.write(JSONEncoder().encode(policy), for: "spotify-policy")
                return Self.limited(fallback, now)
            }
            switch failure {
            case .unauthorized: fallback.status = .loginNeeded
            case .forbidden: fallback.status = .accessDenied
            default: fallback.status = .offline
            }
            return fallback
        }
    }
    /// Known lyrics run on to the end of the song; after that the card says why nothing new appears.
    private static func limited(_ song: SongSnapshot, _ now: Date) -> SongSnapshot {
        guard song.hasEnded(at: now) || !song.showsLines else { return song }
        return SongSnapshot(status: .limited, capturedAt: now, settings: song.settings, generation: song.generation)
    }
    private func playback(_ tokens: TokenManager) async throws -> (PlaybackReading, Date, Date) {
        let client = SpotifyClient(http: http)
        let token = try await tokens.accessToken()
        var started = time.now()
        do {
            let reading = try await client.current(token: token, now: started)
            return (reading, started, time.now())
        } catch APIError.unauthorized {
            let renewed = try await tokens.accessToken(force: true)
            started = time.now()
            let reading = try await client.current(token: renewed, now: started)
            return (reading, started, time.now())
        }
    }
    private func policy() async -> PollPolicy? {
        guard let data = try? await store.read("spotify-policy") else { return nil }
        return try? JSONDecoder().decode(PollPolicy.self, from: data)
    }
    private enum Login { case none, shared(TokenManager, expires: Date), own(TokenManager) }
    private func login(pairing: PairingCode?) async -> Login {
        if let data = try? await store.read("tokens"), let saved = try? JSONDecoder().decode(TokenSet.self, from: data) {
            return .shared(TokenManager(clientID: saved.clientID, store: store, http: http, clock: time), expires: saved.expiresAt)
        }
        guard let pairing else { return .none }
        let own = PrefixedStore(store, prefix: "widget-")
        // The code is only the starting point: afterwards the widget keeps its own renewed login.
        let origin = Data(pairing.refresh.utf8)
        if (try? await own.read("origin")) != origin {
            let seed = TokenSet(access: "expired", refresh: pairing.refresh, expiresAt: .distantPast, clientID: pairing.clientID)
            guard let encoded = try? JSONEncoder().encode(seed), (try? await own.write(encoded, for: "tokens")) != nil else { return .none }
            try? await own.write(origin, for: "origin")
        }
        return .own(TokenManager(clientID: pairing.clientID, store: own, http: http, clock: time))
    }
}

/// One request by iOS for a new widget timeline. The only thing about widget timing an app can measure.
public struct ProviderCall: Codable, Equatable, Sendable {
    public var requested: Date
    /// When the previous timeline had asked for this request, if it did.
    public var planned: Date?
    public var generation: UUID
    public var status: DisplayStatus
    public var entries: Int
    public var nextReload: Date?
    public init(requested: Date, planned: Date?, generation: UUID, status: DisplayStatus, entries: Int, nextReload: Date?) {
        self.requested = requested; self.planned = planned; self.generation = generation
        self.status = status; self.entries = entries; self.nextReload = nextReload
    }
    public var summary: String {
        var text = "\(requested.ISO8601Format()) · \(status.rawValue) · \(entries) entries"
        if let planned { text += String(format: " · planned %+.0f s", requested.timeIntervalSince(planned)) }
        return text
    }
    public static func recent(in store: any DataStore) async -> [ProviderCall] {
        guard let data = try? await store.read("widget-log") else { return [] }
        return (try? JSONDecoder().decode([ProviderCall].self, from: data)) ?? []
    }
    public static func record(_ timeline: LyricTimeline, song: SongSnapshot, now: Date, in store: any DataStore) async {
        var calls = await recent(in: store)
        // An earlier request than planned came from the app or a tap, so it says nothing about iOS.
        let planned = calls.last?.nextReload.flatMap { $0 <= now ? $0 : nil }
        calls.append(ProviderCall(requested: now, planned: planned, generation: song.generation, status: song.status,
                                  entries: timeline.entries.count, nextReload: timeline.reloadAfter))
        try? await store.write(JSONEncoder().encode(Array(calls.suffix(30))), for: "widget-log")
    }
}
