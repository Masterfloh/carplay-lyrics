import Foundation

public struct EngineView: Sendable {
    public var song: SongSnapshot
    public var reloadRevision: Int
    public var storageRevision: Int
    public var diagnostic: String
    public var nextPoll: Date
    public var confirmedPlaybackAt: Date?
}

/// Owns polling and authoritative state. Actor reentrancy is guarded by a session generation.
public actor SessionEngine {
    private let time: any TimeSource
    private let spotify: SpotifyClient
    private let tokens: TokenManager
    private let lyrics: LyricsRepository
    private let store: any DataStore
    private var playback = PlaybackClock()
    private var result = LyricsResult(status: .nothingPlaying)
    private var policy = PollPolicy()
    private var settings: Settings
    private var generation = UUID()
    private var running = false
    private var fetching = false
    private var requestSequence: UInt64 = 0
    private var reloadRevision = 0
    private var storageRevision = 0
    private var diagnostic = "Not started"
    private var confirmedPlaybackAt: Date?
    public init(settings: Settings, tokens: TokenManager, lyrics: LyricsRepository,
                http: any HTTPTransport, store: any DataStore, time: any TimeSource = SystemTimeSource()) {
        self.settings = settings; self.tokens = tokens; self.lyrics = lyrics
        self.spotify = SpotifyClient(http: http); self.store = store; self.time = time
    }
    public func start() async {
        generation = UUID(); running = true; playback.reset(); result = .init(status: .loading)
        policy = PollPolicy(); reloadRevision += 1
        if let data = try? await store.read("spotify-policy"), let saved = try? JSONDecoder().decode(PollPolicy.self, from: data), saved.notBefore > time.now() {
            policy = saved
        }
    }
    public func stop() { generation = UUID(); running = false; result = .init(status: .stopped); playback.reset(); reloadRevision += 1; storageRevision += 1 }
    public func updateSettings(_ value: Settings) { settings = value.validated(); reloadRevision += 1; storageRevision += 1 }
    public func view() -> EngineView {
        let song = playback.snapshot(lyrics: result, settings: settings, at: time.now(), uptime: time.uptime(), generation: generation)
        return EngineView(song: song, reloadRevision: reloadRevision, storageRevision: storageRevision, diagnostic: diagnostic, nextPoll: policy.notBefore, confirmedPlaybackAt: confirmedPlaybackAt)
    }
    public func poll() async {
        guard running, !fetching, policy.mayPoll(at: time.now()) else { return }
        fetching = true
        defer { fetching = false }
        let session = generation
        do {
            var token = try await tokens.accessToken()
            var start = time.uptime()
            let reading: PlaybackReading
            do { reading = try await spotify.current(token: token, now: time.now()) }
            catch APIError.unauthorized {
                token = try await tokens.accessToken(force: true)
                start = time.uptime()
                reading = try await spotify.current(token: token, now: time.now())
            }
            guard running, generation == session else { return }
            let receipt = time.uptime()
            diagnostic = "Spotify HTTP success · \(reading.status.rawValue)"
            if reading.playing { confirmedPlaybackAt = time.now() }
            policy.success(playing: reading.playing, now: time.now())
            guard let track = reading.track, let position = reading.position else {
                if playback.track != nil || result.status != reading.status { reloadRevision += 1 }
                playback.reset(); result = .init(status: reading.status); storageRevision += 1
                return
            }
            requestSequence += 1
            let oldStatus = result.status
            let change = playback.ingest(.init(track: track, position: position, playing: reading.playing,
                                               requestStart: start, responseTime: receipt, sequence: requestSequence))
            guard change != .ignored else { diagnostic = "Ignored stale/slow playback response"; return }
            if change != .none { reloadRevision += 1 }
            storageRevision += 1
            if change == .song { result = .init(status: .loading) }
            else if result.status == .offline { result.status = result.lines.isEmpty ? .notFound : .synced; reloadRevision += 1 }
            if change == .song || result.status == .loading || (oldStatus == .offline && result.lines.isEmpty) {
                // Publish track identity before lookup finishes so old song text cannot linger during a slow lookup.
                let found = try await lyrics.lookup(track, now: time.now())
                guard running, generation == session, playback.track?.id == track.id else { return }
                result = found; reloadRevision += 1; storageRevision += 1
            }
        } catch is CancellationError { return }
        catch {
            guard running, generation == session else { return }
            let failure = error as? APIError ?? .offline
            policy.failure(failure, now: time.now())
            diagnostic = failure.localizedDescription
            if case .throttled = failure {
                try? await store.write(JSONEncoder().encode(policy), for: "spotify-policy")
            }
            let status: DisplayStatus = (failure == .unauthorized || failure == .forbidden) ? .loginNeeded : .offline
            if result.status != status { reloadRevision += 1 }
            result.status = status; storageRevision += 1
        }
    }
}
