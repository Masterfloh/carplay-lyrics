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
    case synced, paused, instrumental, unsynced, notFound, nothingPlaying, offline, loginNeeded, accessDenied, unsupported, sharingUnavailable, stopped, loading, lyricsUnavailable, limited
    public var message: String {
        switch self {
        case .synced: "Lyrics synced"
        case .paused: "Paused"
        case .instrumental: "Instrumental"
        case .unsynced: "No synced lyrics"
        case .notFound: "Lyrics not found"
        case .nothingPlaying: "Nothing playing"
        case .offline: "Offline"
        case .loginNeeded: "Connect Spotify on iPhone"
        case .accessDenied: "Spotify denied access"
        case .lyricsUnavailable: "Lyrics service unavailable"
        case .unsupported: "No timed track available"
        case .sharingUnavailable: "Open Diagnostics on iPhone"
        case .stopped: "Session stopped"
        case .limited: "Spotify limit reached · resumes later"
        case .loading: "Finding lyrics"
        }
    }
}

public enum LyricPreset: String, Codable, CaseIterable, Sendable { case big, medium, compact }

public struct Settings: Codable, Equatable, Sendable {
    public var clientID = ""
    /// Seconds added to the playback position before choosing a line. Negative shows lyrics later.
    public var offset = 0.0
    /// Extra seconds by which only the widget runs early, because CarPlay may switch entries late.
    public var widgetLead = 0.0
    public var preset = LyricPreset.medium
    public var textSize = 26.0
    public var liveActivity = true
    public var backgroundAudio = true
    public var autoStart = true
    public var minimumLineDuration = Settings.defaultLineDuration
    public static let defaultLineDuration = 2.0
    public init() {}

    /// Missing or unreadable fields keep their defaults, so an app update never discards saved settings.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        clientID = (try? c.decode(String.self, forKey: .clientID)) ?? clientID
        offset = (try? c.decode(Double.self, forKey: .offset)) ?? offset
        widgetLead = (try? c.decode(Double.self, forKey: .widgetLead)) ?? widgetLead
        preset = (try? c.decode(LyricPreset.self, forKey: .preset)) ?? preset
        textSize = (try? c.decode(Double.self, forKey: .textSize)) ?? textSize
        liveActivity = (try? c.decode(Bool.self, forKey: .liveActivity)) ?? liveActivity
        backgroundAudio = (try? c.decode(Bool.self, forKey: .backgroundAudio)) ?? backgroundAudio
        autoStart = (try? c.decode(Bool.self, forKey: .autoStart)) ?? autoStart
        minimumLineDuration = (try? c.decode(Double.self, forKey: .minimumLineDuration)) ?? minimumLineDuration
    }
    public func validated() -> Settings {
        func tenths(_ value: Double, _ range: ClosedRange<Double>) -> Double {
            value.isFinite ? (min(range.upperBound, max(range.lowerBound, value)) * 10).rounded() / 10 : 0
        }
        var copy = self
        copy.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.offset = tenths(offset, -3...3)
        copy.widgetLead = tenths(widgetLead, 0...3)
        copy.textSize = textSize.isFinite ? min(34, max(18, textSize)) : 26
        copy.minimumLineDuration = minimumLineDuration.isFinite ? min(30, max(1, minimumLineDuration)) : Settings.defaultLineDuration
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
    public var showsLines: Bool { [.synced, .paused, .offline].contains(status) && !lines.isEmpty }
    public func hasEnded(at date: Date) -> Bool { endDate.map { date >= $0 } ?? false }
    public func lineIndex(at date: Date, lead: Double = 0) -> Int? {
        guard showsLines, !hasEnded(at: date) else { return nil }
        return LRCParser.index(in: lines, at: playbackPosition(at: date) + settings.offset + lead)
    }
    /// The wall-clock moment at which the song was (or would have been) at 0:00.
    public var epoch: Date { capturedAt.addingTimeInterval(-position) }

    /// What a card shows for a group of lines. `nil` lines mean the intro before the first line.
    public func card(lines range: ClosedRange<Int>?, ended: Bool = false) -> CardContent {
        let title = track?.title ?? "CarPlay Lyrics"
        if ended { return CardContent(title: title, status: "Waiting for Spotify") }
        guard showsLines else { return CardContent(title: title, status: status.message) }
        let note = status == .synced ? "" : status.message
        guard let range = range?.clamped(to: 0...(lines.count - 1)) else {
            return CardContent(title: title, current: CardContent.pause, next: lines.first { !$0.text.isEmpty }?.text ?? "", status: note)
        }
        let words = lines[range].map(\.text).filter { !$0.isEmpty }
        let following = range.upperBound + 1
        let next: String
        if words.isEmpty { next = lines.dropFirst(following).first { !$0.text.isEmpty }?.text ?? "" }
        else { next = lines.indices.contains(following) ? lines[following].text : "" }
        return CardContent(title: title, current: words.isEmpty ? CardContent.pause : words.joined(separator: " / "), next: next, status: note)
    }
    public func card(at date: Date) -> CardContent {
        card(lines: lineIndex(at: date).map { $0...$0 }, ended: hasEnded(at: date))
    }
    /// When the displayed line changes next. Lets the app sleep until then instead of checking all the time.
    public func nextChange(after date: Date) -> Date? {
        guard isPlaying, showsLines, !hasEnded(at: date) else { return nil }
        let position = date.timeIntervalSince(epoch) + settings.offset
        let next = (LRCParser.index(in: lines, at: position) ?? -1) + 1
        guard lines.indices.contains(next) else { return endDate }
        return epoch.addingTimeInterval(lines[next].time - settings.offset)
    }
    /// The same playback, measured again at `date`. Tells the widget that the app is still alive.
    public func reanchored(at date: Date) -> SongSnapshot {
        var copy = self
        copy.position = playbackPosition(at: date); copy.capturedAt = date
        return copy
    }
    public static let demoID = "demo"
    public var isDemo: Bool { track?.id == Self.demoID }
    public static func demo(at now: Date, settings: Settings = Settings(), duration: Double = 900) -> SongSnapshot {
        let lines = stride(from: 0.0, to: duration, by: 6).enumerated().map { index, time in
            LyricLine(time: time, text: "Demo line \(index + 1) · the lantern glows")
        }
        return SongSnapshot(track: Track(id: demoID, title: "Lantern Road · Demo", artists: ["Invented test song"], album: "Diagnostics", duration: duration),
                            lines: lines, status: .synced, capturedAt: now, isPlaying: true, settings: settings)
    }
}

/// The text on one card, already reduced to what may be shown. Shared by the widget, the Live Activity and tests.
public struct CardContent: Codable, Hashable, Sendable {
    /// Shown while nobody sings: intros and instrumental breaks.
    public static let pause = "♪"
    public var title: String
    public var current: String
    public var next: String
    public var status: String
    public init(title: String, current: String = "", next: String = "", status: String = "") {
        self.title = title; self.current = current; self.next = next; self.status = status
    }
    /// Keeps a Live Activity update far below ActivityKit's 4 KB limit, whatever the script.
    public func limited(toBytes limit: Int = 600) -> CardContent {
        func cut(_ text: String) -> String {
            guard text.utf8.count > limit else { return text }
            var result = ""
            for character in text where result.utf8.count + character.utf8.count <= limit { result.append(character) }
            return result
        }
        return CardContent(title: cut(title), current: cut(current), next: cut(next), status: cut(status))
    }
}

public protocol TimeSource: Sendable { func now() -> Date; func uptime() -> Double }
public struct SystemTimeSource: TimeSource {
    public init() {}
    public func now() -> Date { Date() }
    public func uptime() -> Double {
        // `systemUptime` stands still while the phone sleeps, which would put the lyrics behind by that time.
        #if canImport(Darwin)
        return Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        #else
        return ProcessInfo.processInfo.systemUptime
        #endif
    }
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
