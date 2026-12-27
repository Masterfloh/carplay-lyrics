import Foundation

public struct EngineView: Sendable {
    public var song: SongSnapshot
    /// Changes when the widget's timeline is no longer right.
    public var reloadRevision: Int
    /// Changes with every confirmed poll; the widget's timeline is still right.
    public var storageRevision: Int
    public var diagnostic: String
    public var nextPoll: Date
    public var needsLyrics: Bool
    public var confirmedPlaybackAt: Date?
    /// Spotify currently gives no answer (tunnel, outage, limit), so silence from it says nothing about the music.
    public var unanswered = false
}

/// Owns polling and the authoritative playback state. Playback and lyrics are fetched independently, so a slow or
/// failing lyrics service never delays noticing a pause. Every await is followed by a check of the session generation.
public actor SessionEngine {
    private let time: any TimeSource
    private let spotify: SpotifyClient
    private let tokens: TokenManager
    private let lyrics: LyricsRepository
    private let store: any DataStore
    private var settings: Settings
    private var generation = UUID()
    private var running = false

    private var playback = PlaybackClock()
    private var policy = PollPolicy()
    private var pollingSession: UUID?
    private var requestSequence: UInt64 = 0
    /// Set while there is no timed track: nothing playing, podcast, login needed.
    private var gate: DisplayStatus? = .stopped
    private var offline = false

    private var result: LyricsResult?
    private var lyricsProblem: DisplayStatus?
    private var lyricsRequest: String?
    private var lyricsRetryAt = Date.distantPast
    private var lyricsFailures = 0

    private var published: SongSnapshot?
    private var reloadRevision = 0
    private var storageRevision = 0
    private var diagnostic = "Not started"
    private var confirmedPlaybackAt: Date?

    /// How far the widget's schedule may differ from the measured position before it is rebuilt.
    static let tolerableDrift = 0.7

    public init(settings: Settings, tokens: TokenManager, lyrics: LyricsRepository,
                http: any HTTPTransport, store: any DataStore, time: any TimeSource = SystemTimeSource()) {
        self.settings = settings.validated(); self.tokens = tokens; self.lyrics = lyrics
        self.spotify = SpotifyClient(http: http); self.store = store; self.time = time
    }
    public func start() async {
        generation = UUID(); running = true; playback.reset(); policy = PollPolicy()
        gate = .loading; offline = false; confirmedPlaybackAt = nil; forgetLyrics()
        let session = generation
        // A rate limit outlives the app; restarting must not bypass it.
        if let data = try? await store.read("spotify-policy"), let saved = try? JSONDecoder().decode(PollPolicy.self, from: data),
           saved.serverDeadline > time.now(), generation == session {
            policy = saved; gate = .limited; diagnostic = APIError.throttled(until: saved.serverDeadline).localizedDescription
        }
        publish()
    }
    public func stop() {
        generation = UUID(); running = false; playback.reset(); gate = .stopped; offline = false; forgetLyrics()
        publish()
    }
    public func updateSettings(_ value: Settings) { settings = value.validated(); publish() }
    /// The network returned, the phone's audio changed or the user asked: do not wait for the next interval.
    public func pollSoon() { policy.expedite(now: time.now()); lyricsRetryAt = min(lyricsRetryAt, time.now()) }

    public func view() -> EngineView {
        EngineView(song: snapshot(), reloadRevision: reloadRevision, storageRevision: storageRevision, diagnostic: diagnostic,
                   nextPoll: policy.nextPoll, needsLyrics: needsLyrics, confirmedPlaybackAt: confirmedPlaybackAt, unanswered: running && policy.failures > 0 && gate != .loginNeeded && gate != .accessDenied)
    }

    public func poll() async {
        let session = generation
        guard running, pollingSession != session, policy.mayPoll(at: time.now()) else { return }
        pollingSession = session
        defer { if pollingSession == session { pollingSession = nil } }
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
            accept(reading, start: start)
        } catch is CancellationError { return }
        catch {
            guard running, generation == session else { return }
            let failure = error as? APIError ?? .offline
            policy.failure(failure, now: time.now())
            diagnostic = failure.localizedDescription
            switch failure {
            case .unauthorized: gate = .loginNeeded
            case .forbidden: gate = .accessDenied
            case .throttled where playback.track == nil: gate = .limited
            // One lost request is normal while driving; the local clock carries on unmarked.
            default: offline = policy.failures >= 3 || playback.track == nil
            }
            publish()
            if case .throttled = failure { try? await store.write(JSONEncoder().encode(policy), for: "spotify-policy") }
        }
    }
    private func accept(_ reading: PlaybackReading, start: Double) {
        diagnostic = "Spotify answered · \(reading.status == .synced ? (reading.playing ? "playing" : "paused") : reading.status.rawValue)"
        offline = false
        if reading.playing { confirmedPlaybackAt = time.now() }
        guard let track = reading.track, let position = reading.position else {
            policy.success(playing: reading.playing, now: time.now())
            gate = reading.status; playback.reset(); forgetLyrics(); publish()
            return
        }
        requestSequence += 1
        let change = playback.ingest(.init(track: track, position: position, playing: reading.playing,
                                           requestStart: start, responseTime: time.uptime(), sequence: requestSequence))
        guard change != .ignored else {
            policy.success(playing: reading.playing, now: time.now())
            diagnostic = "Ignored a playback answer that took too long"
            return
        }
        policy.success(playing: reading.playing, remaining: track.duration - playback.position(at: time.uptime()), now: time.now())
        if change == .song { forgetLyrics() }
        gate = nil
        publish()
    }

    private var needsLyrics: Bool {
        guard running, gate == nil, result == nil, let track = playback.track else { return false }
        return lyricsRequest != track.cacheKey && time.now() >= lyricsRetryAt
    }
    public func fetchLyrics() async {
        guard needsLyrics, let track = playback.track else { return }
        let session = generation, key = track.cacheKey
        lyricsRequest = key
        defer { if generation == session, lyricsRequest == key { lyricsRequest = nil } }
        do {
            let found = try await lyrics.lookup(track, now: time.now())
            guard running, generation == session, playback.track?.cacheKey == key else { return }
            result = found; lyricsProblem = nil; lyricsFailures = 0
            publish()
        } catch is CancellationError { return }
        catch {
            guard running, generation == session, playback.track?.cacheKey == key else { return }
            lyricsFailures = min(lyricsFailures + 1, 6)
            lyricsRetryAt = time.now().addingTimeInterval(min(60, pow(2, Double(lyricsFailures))))
            if case APIError.throttled(let until) = error { lyricsRetryAt = max(lyricsRetryAt, until) }
            lyricsProblem = .lyricsUnavailable
            publish()
        }
    }
    private func forgetLyrics() {
        result = nil; lyricsProblem = nil; lyricsRequest = nil; lyricsRetryAt = .distantPast; lyricsFailures = 0
    }

    private func snapshot() -> SongSnapshot {
        if let gate, !(offline && gate == .loading) {
            return SongSnapshot(status: gate, capturedAt: time.now(), settings: settings, generation: generation)
        }
        var song = playback.snapshot(lyrics: result ?? LyricsResult(status: lyricsProblem ?? .loading), settings: settings,
                                     at: time.now(), uptime: time.uptime(), generation: generation)
        if offline, song.showsLines || song.track == nil || result == nil { song.status = .offline }
        return song
    }
    private func publish() {
        let song = snapshot()
        storageRevision += 1
        if let published, Self.sameSchedule(published, song) { return }
        published = song; reloadRevision += 1
    }
    static func sameSchedule(_ old: SongSnapshot, _ new: SongSnapshot) -> Bool {
        guard old.track == new.track, old.status == new.status, old.isPlaying == new.isPlaying, old.settings == new.settings,
              old.generation == new.generation, old.lines == new.lines else { return false }
        guard new.track != nil else { return true }
        // Compared with what the widget was given, not with the last poll: slow drift adds up unnoticed otherwise.
        let drift = new.isPlaying ? new.epoch.timeIntervalSince(old.epoch) : new.position - old.position
        return abs(drift) <= tolerableDrift
    }
}
