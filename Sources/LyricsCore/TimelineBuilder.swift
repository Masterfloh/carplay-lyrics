import Foundation

public struct LyricEntry: Equatable, Sendable {
    public var date: Date
    /// The lines on screen from `date` on. More than one when they follow too quickly to show separately.
    public var lines: ClosedRange<Int>?
    public var ended: Bool
    public init(date: Date, lines: ClosedRange<Int>?, ended: Bool = false) { self.date = date; self.lines = lines; self.ended = ended }
}
public struct LyricTimeline: Sendable {
    public var entries: [LyricEntry]
    /// `nil` means the timeline needs no follow-up until the app reloads it.
    public var reloadAfter: Date?
}
public enum TimelineBuilder {
    /// One entry per lyric line for the rest of the song. Lines closer together than the user's minimum are merged
    /// into one entry, never dropped. The first change after `now` is exempt, so a seek does not delay it.
    public static func build(_ song: SongSnapshot, now: Date, maximumEntries: Int = 200) -> LyricTimeline {
        let limit = max(2, min(400, maximumEntries))
        let lead = song.settings.widgetLead
        if song.hasEnded(at: now) {
            return LyricTimeline(entries: [LyricEntry(date: now, lines: nil, ended: true)], reloadAfter: now.addingTimeInterval(120))
        }
        let current = song.lineIndex(at: now, lead: lead)
        var entries = [LyricEntry(date: now, lines: current.map { $0...$0 })]
        guard let end = song.endDate else { return LyricTimeline(entries: entries, reloadAfter: idleReload(song.status, now: now)) }
        // A song about to end must not make the provider spin.
        let reload = max(end.addingTimeInterval(1), now.addingTimeInterval(15))
        if song.showsLines {
            for index in song.lines.indices {
                let date = song.epoch.addingTimeInterval(song.lines[index].time - song.settings.offset - lead)
                guard date > now else { continue }
                guard date < end else { break }
                if entries.count > 1, let last = entries.last, let lines = last.lines,
                   date.timeIntervalSince(last.date) < song.settings.minimumLineDuration {
                    entries[entries.count - 1].lines = lines.lowerBound...index
                    continue
                }
                if entries.count >= limit - 1 {
                    // Never pretend a truncated schedule covers the whole song: ask for the rest at this line.
                    return LyricTimeline(entries: entries, reloadAfter: date)
                }
                entries.append(LyricEntry(date: date, lines: index...index))
            }
        }
        entries.append(LyricEntry(date: end, lines: nil, ended: true))
        return LyricTimeline(entries: entries, reloadAfter: reload)
    }
    /// Reloads are budgeted by iOS (about 40-70 a day), so idle states ask rarely.
    private static func idleReload(_ status: DisplayStatus, now: Date) -> Date? {
        switch status {
        case .stopped, .loginNeeded, .accessDenied, .sharingUnavailable: nil
        case .loading, .lyricsUnavailable, .offline: now.addingTimeInterval(120)
        default: now.addingTimeInterval(900)
        }
    }
}
