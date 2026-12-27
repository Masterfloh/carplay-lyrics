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
        track = sample.track; playing = sample.playing; positionAtAnchor = measured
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
    public private(set) var notBefore: Date = .distantPast
    public private(set) var failures = 0
    public init() {}
    public mutating func success(playing: Bool, now: Date) { failures = 0; notBefore = now.addingTimeInterval(playing ? 2.5 : 10) }
    public mutating func failure(_ error: APIError, now: Date) {
        failures = min(failures + 1, 8)
        let backoff = min(120, pow(2, Double(failures)))
        switch error {
        case .throttled(let until): notBefore = max(notBefore, until)
        case .unauthorized, .forbidden: notBefore = now.addingTimeInterval(60)
        default: notBefore = now.addingTimeInterval(backoff)
        }
    }
    public func mayPoll(at now: Date) -> Bool { now >= notBefore }
}
