import Foundation

public struct LyricLine: Codable, Hashable, Sendable {
    public var time: Double
    public var text: String
    public init(time: Double, text: String) { self.time = time; self.text = text }
}

public struct Track: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artists: [String]
    public var album: String
    public var duration: Double
    public init(id: String, title: String, artists: [String], album: String, duration: Double) {
        self.id = id; self.title = title; self.artists = artists; self.album = album
        self.duration = duration.isFinite ? max(0, duration) : 0
    }
    public var cacheKey: String { [id, title, artists.joined(separator: ";"), album, String(duration)].joined(separator: "|") }
}

public enum DisplayStatus: String, Codable, CaseIterable, Sendable {
    case synced, paused, instrumental, unsynced, notFound, nothingPlaying, offline, loginNeeded, unsupported, sharingUnavailable, stopped, loading
    public var message: String {
        switch self {
        case .synced: "Lyrics synced"
        case .paused: "Paused"
        case .instrumental: "Instrumental"
        case .unsynced: "No synced lyrics"
        case .notFound: "Lyrics not found"
        case .nothingPlaying: "Nothing playing"
        case .offline: "Offline · estimated"
        case .loginNeeded: "Connect Spotify on iPhone"
        case .unsupported: "No timed track available"
        case .sharingUnavailable: "Open Diagnostics on iPhone"
        case .stopped: "Session stopped"
        case .loading: "Finding lyrics"
        }
    }
}

public enum LyricPreset: String, Codable, CaseIterable, Sendable { case big, medium, compact }

public struct Settings: Codable, Equatable, Sendable {
    public var clientID = ""
    public var offset = 0.0
    public var preset = LyricPreset.medium
    public var textSize = 26.0
    public var liveActivity = true
    public var backgroundAudio = true
    public var minimumLineDuration = 5.0
    public init() {}
    public func validated() -> Settings {
        var copy = self
        copy.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.offset = offset.isFinite ? (min(3, max(-3, offset)) * 10).rounded() / 10 : 0
        copy.textSize = textSize.isFinite ? min(34, max(18, textSize)) : 26
        copy.minimumLineDuration = minimumLineDuration.isFinite ? min(300, max(1, minimumLineDuration)) : 5
        return copy
    }
}

public struct LyricsResult: Codable, Equatable, Sendable {
    public var status: DisplayStatus
    public var lines: [LyricLine]
    public var sourceID: Int?
    public init(status: DisplayStatus, lines: [LyricLine] = [], sourceID: Int? = nil) {
        self.status = status; self.lines = lines; self.sourceID = sourceID
    }
}

public struct SongSnapshot: Codable, Equatable, Sendable {
    public var track: Track?
    public var lines: [LyricLine]
    public var status: DisplayStatus
    public var position: Double
    public var capturedAt: Date
    public var isPlaying: Bool
    public var settings: Settings
    public var generation: UUID
    public init(track: Track? = nil, lines: [LyricLine] = [], status: DisplayStatus = .nothingPlaying,
                position: Double = 0, capturedAt: Date = Date(), isPlaying: Bool = false,
                settings: Settings = Settings(), generation: UUID = UUID()) {
        self.track = track; self.lines = lines; self.status = status; self.position = position
        self.capturedAt = capturedAt; self.isPlaying = isPlaying; self.settings = settings.validated()
        self.generation = generation
    }
    public func playbackPosition(at date: Date) -> Double {
        let value = position + (isPlaying ? date.timeIntervalSince(capturedAt) : 0)
        return min(track?.duration ?? .greatestFiniteMagnitude, max(0, value.isFinite ? value : 0))
    }
    public var endDate: Date? {
        guard isPlaying, let track else { return nil }
        return capturedAt.addingTimeInterval(max(0, track.duration - position))
    }
    public func lineIndex(at date: Date) -> Int? {
        guard [.synced, .paused, .offline].contains(status), !lines.isEmpty,
              endDate.map({ date < $0 }) ?? true else { return nil }
        return LRCParser.index(in: lines, at: playbackPosition(at: date) + settings.offset)
    }
    public static func demo(at now: Date, settings: Settings = Settings(), duration: Double = 900) -> SongSnapshot {
        let lines = stride(from: 0.0, to: duration, by: 6).enumerated().map { index, time in
            LyricLine(time: time, text: "Demo line \(index + 1) · the lantern glows")
        }
        return SongSnapshot(track: Track(id: "demo", title: "Lantern Road · Demo", artists: ["Invented test song"], album: "Diagnostics", duration: duration),
                            lines: lines, status: .synced, capturedAt: now, isPlaying: true, settings: settings)
    }
}

public protocol TimeSource: Sendable { func now() -> Date; func uptime() -> Double }
public struct SystemTimeSource: TimeSource {
    public init() {}
    public func now() -> Date { Date() }
    public func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
}

public protocol DataStore: Sendable {
    func read(_ key: String) async throws -> Data?
    func write(_ data: Data?, for key: String) async throws
}

public actor MemoryStore: DataStore {
    private var values: [String: Data] = [:]
    public init() {}
    public func read(_ key: String) -> Data? { values[key] }
    public func write(_ data: Data?, for key: String) { values[key] = data }
}

@MainActor public protocol AudioKeepingAlive: AnyObject {
    var isRunning: Bool { get }
    func start() throws
    func stop()
}
