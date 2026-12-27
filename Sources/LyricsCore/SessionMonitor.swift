import Foundation

/// A bounded, exportable history. Callers must never put tokens or lyrics into it.
public struct EventLog: Codable, Equatable, Sendable {
    public private(set) var entries: [String] = []
    public static let capacity = 400
    public init() {}
    public mutating func add(_ message: String, at date: Date) {
        entries.append(date.ISO8601Format() + " " + message)
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }
}

/// Decides when a session ends and notices when iOS did not let the app run.
public struct SessionMonitor: Sendable {
    public static let idleLimit = 600.0
    /// Wireless CarPlay drops its audio route briefly for calls and reconnects; only a lasting loss ends the session.
    public static let disconnectDelay = 20.0
    public static let gapLimit = 10.0
    static let heartbeatInterval = 60.0

    public enum StopReason: String, Sendable { case idle = "No playback for 10 minutes", carPlayDisconnected = "CarPlay disconnected" }

    private let started: Date
    private var lastTick: Date
    private var lastHeartbeat: Date
    private var lastPlayback: Date
    private var carLostAt: Date?
    public private(set) var longestGap = 0.0
    public private(set) var gapCount = 0
    public init(now: Date) { started = now; lastTick = now; lastHeartbeat = now; lastPlayback = now }

    public mutating func confirmPlayback(at date: Date) { lastPlayback = max(lastPlayback, date) }
    public mutating func routeChanged(hadCar: Bool, hasCar: Bool, now: Date) {
        if hasCar { carLostAt = nil } else if hadCar { carLostAt = carLostAt ?? now }
    }
    /// Call on every loop turn. An interruption (call, Siri, alarm) stops both countdowns, and so does time during which
    /// iOS suspended the app: nobody could see then whether music or the car came back. Returns lines for the event log.
    public mutating func tick(now: Date, audio: String, hasCar: Bool = false, interrupted: Bool = false) -> [String] {
        var notes: [String] = []
        let gap = now.timeIntervalSince(lastTick)
        if gap > Self.gapLimit {
            gapCount += 1; longestGap = max(longestGap, gap)
            notes.append("App did not run for \(Int(gap)) s")
        }
        if interrupted || gap > Self.gapLimit {
            lastPlayback = min(now, lastPlayback.addingTimeInterval(gap))
            carLostAt = carLostAt.map { min(now, $0.addingTimeInterval(gap)) }
        }
        if hasCar { carLostAt = nil }
        lastTick = now
        if now.timeIntervalSince(lastHeartbeat) >= Self.heartbeatInterval {
            lastHeartbeat = now
            notes.append("Heartbeat · audio \(audio) · session \(Int(now.timeIntervalSince(started) / 60)) min")
        }
        return notes
    }
    public func stopReason(now: Date) -> StopReason? {
        if let carLostAt, now.timeIntervalSince(carLostAt) >= Self.disconnectDelay { return .carPlayDisconnected }
        return now.timeIntervalSince(lastPlayback) >= Self.idleLimit ? .idle : nil
    }
}

/// Song changes arrive in two steps: first the title, then the lyrics. Two widget reloads in a row make iOS delay the
/// second, so the first waits briefly for the lyrics.
public struct ReloadGate: Sendable {
    public static let patience = 1.5
    private var revision = -1
    private var waitingSince: Date?
    public init() {}
    public mutating func shouldReload(_ view: EngineView, now: Date) -> Bool {
        guard view.reloadRevision != revision else { return false }
        if view.song.status == .loading {
            let since = waitingSince ?? now
            waitingSince = since
            if now.timeIntervalSince(since) < Self.patience { return false }
        }
        revision = view.reloadRevision; waitingSince = nil
        return true
    }
}
