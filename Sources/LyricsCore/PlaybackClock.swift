import Foundation

public struct PlaybackSample: Sendable {
    public var track: Track
    public var position: Double
    public var playing: Bool
    public var requestStart: Double
    public var responseTime: Double
    public var sequence: UInt64
    public init(track: Track, position: Double, playing: Bool, requestStart: Double, responseTime: Double, sequence: UInt64) {
        self.track = track; self.position = position; self.playing = playing
        self.requestStart = requestStart; self.responseTime = responseTime; self.sequence = sequence
    }
}
public enum PlaybackChange: String, Sendable { case none, song, seek, paused, resumed, repeated, ignored }

public struct PlaybackClock: Sendable {
    public private(set) var track: Track?
    public private(set) var playing = false
    public private(set) var positionAtAnchor = 0.0
    public private(set) var anchor = 0.0
    private var sequence: UInt64?
    public init() {}
    public mutating func ingest(_ sample: PlaybackSample) -> PlaybackChange {
        guard sample.position.isFinite, sample.position >= 0, sample.requestStart.isFinite,
              sample.responseTime.isFinite, sample.responseTime >= sample.requestStart,
              sample.track.duration > 0, sequence.map({ sample.sequence > $0 }) ?? true else { return .ignored }
        let delay = sample.responseTime - sample.requestStart
        // A very slow response cannot locate a track accurately; retry rather than anchoring stale state.
        guard delay <= 30 else { return .ignored }
        let measured = min(sample.track.duration, sample.position + (sample.playing ? delay / 2 : 0))
        let oldPosition = position(at: sample.responseTime)
        let change: PlaybackChange
        if track?.id != sample.track.id { change = .song }
        else if playing != sample.playing { change = sample.playing ? .resumed : .paused }
        else if oldPosition > sample.track.duration - 10 && measured < 5 { change = .repeated }
        else if abs(oldPosition - measured) > 1.25 { change = .seek }
        else { change = .none }
        track = sample.track; playing = sample.playing
        // Reported positions jitter with the network. Following each one exactly makes lines flicker back and forth,
        // so small corrections are applied gradually and larger ones at once.
        let smooth = change == .none && sample.playing && abs(oldPosition - measured) < 0.5
        positionAtAnchor = smooth ? oldPosition + (measured - oldPosition) * 0.3 : measured
        anchor = sample.responseTime; sequence = sample.sequence
        return change
    }
    public func position(at uptime: Double) -> Double {
        guard uptime.isFinite else { return positionAtAnchor }
        return min(track?.duration ?? 0, max(0, positionAtAnchor + (playing ? max(0, uptime - anchor) : 0)))
    }
    public mutating func reset() { self = PlaybackClock() }
    public func snapshot(lyrics: LyricsResult, settings: Settings, at date: Date, uptime: Double, generation: UUID) -> SongSnapshot {
        SongSnapshot(track: track, lines: lyrics.lines,
                     status: lyrics.status == .synced && !playing ? .paused : lyrics.status,
                     position: position(at: uptime), capturedAt: date, isPlaying: playing, settings: settings, generation: generation)
    }
}

public struct PollPolicy: Codable, Equatable, Sendable {
    public static let playingInterval = 2.5
    public static let idleInterval = 6.0
    public private(set) var notBefore: Date = .distantPast
    public private(set) var failures = 0
    /// Counted apart from lost connections: a tunnel says nothing about the server's health.
    private var serverFailures = 0
    /// Set by Retry-After. Nothing on our side may shorten it.
    public private(set) var serverDeadline: Date = .distantPast
    public init() {}
    /// `remaining` is the playing song's remaining time: the next check then lands just after the song change.
    public mutating func success(playing: Bool, remaining: Double? = nil, now: Date) {
        failures = 0; serverFailures = 0
        var interval = playing ? Self.playingInterval : Self.idleInterval
        if playing, let remaining, remaining < interval { interval = max(1, remaining + 0.4) }
        notBefore = now.addingTimeInterval(interval)
    }
    public mutating func failure(_ error: APIError, now: Date) {
        failures = min(failures + 1, 8)
        switch error {
        case .throttled(let until): serverDeadline = max(serverDeadline, until); notBefore = now
        case .unauthorized, .forbidden: notBefore = now.addingTimeInterval(60)
        // Tunnels end suddenly, so a missing network is retried much sooner than a failing server.
        case .offline: serverFailures = 0; notBefore = now.addingTimeInterval(min(15, pow(2, Double(failures))))
        default:
            serverFailures = min(serverFailures + 1, 8)
            notBefore = now.addingTimeInterval(min(60, pow(2, Double(serverFailures))))
        }
    }
    /// Something suggests that playback or the network changed: check now, but never against the server's wish.
    public mutating func expedite(now: Date) { notBefore = min(notBefore, now) }
    public var nextPoll: Date { max(notBefore, serverDeadline) }
    public func mayPoll(at now: Date) -> Bool { now >= nextPoll }
}
