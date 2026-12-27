import Foundation

public struct LyricEntry: Equatable, Sendable {
    public var date: Date
    public var index: Int?
    public var ended: Bool
    public init(date: Date, index: Int?, ended: Bool = false) { self.date = date; self.index = index; self.ended = ended }
}
public struct LyricTimeline: Sendable {
    public var entries: [LyricEntry]
    public var reloadAfter: Date
}
public enum TimelineBuilder {
    public static func build(_ song: SongSnapshot, now: Date, maximumEntries: Int = 200) -> LyricTimeline {
        let limit = max(2, min(500, maximumEntries))
        var entries = [LyricEntry(date: now, index: song.lineIndex(at: now), ended: song.endDate.map { $0 <= now } ?? false)]
        guard let end = song.endDate, end > now else {
            return LyricTimeline(entries: entries, reloadAfter: now.addingTimeInterval(300))
        }
        var previous = now
        for (index, line) in song.lines.enumerated() {
            let date = song.capturedAt.addingTimeInterval(line.time - song.position - song.settings.offset)
            guard date > now, date < end, date.timeIntervalSince(previous) >= song.settings.minimumLineDuration else { continue }
            // Leave room for an expiration entry; do not pretend truncated schedules cover the whole track.
            if entries.count >= limit - 1 {
                entries.append(LyricEntry(date: date, index: nil, ended: true))
                return LyricTimeline(entries: entries, reloadAfter: date)
            }
            entries.append(LyricEntry(date: date, index: index)); previous = date
        }
        entries.append(LyricEntry(date: end, index: nil, ended: true))
        return LyricTimeline(entries: entries, reloadAfter: end.addingTimeInterval(1))
    }
}
