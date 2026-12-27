import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import LyricsCore

struct WidgetOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Lyrics widget"
    static let description = IntentDescription("Show your session, or run an independent demonstration when sharing is unavailable.")
    @Parameter(title: "Independent demo", default: false) var demo: Bool
}
struct Entry: TimelineEntry {
    var date: Date
    var song: SongSnapshot
    var index: Int?
    var ended: Bool = false
}
struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, song: .demo(at: .now), index: 0) }
    func snapshot(for configuration: WidgetOptions, in context: Context) async -> Entry {
        let song = await SharedStorage.shared.loadSnapshot() ?? SongSnapshot(status: .sharingUnavailable)
        return Entry(date: .now, song: song, index: song.lineIndex(at: .now))
    }
    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<Entry> {
        let now = Date()
        let song: SongSnapshot
        if configuration.demo {
            // Stable wall-clock start: provider reloads do not restart the independent demo.
            let start = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 900) * 900)
            song = .demo(at: start)
        } else {
            song = await SharedStorage.shared.loadSnapshot() ?? SongSnapshot(status: .sharingUnavailable)
        }
        let acknowledgement = "\(song.generation.uuidString)|provider requested \(now.ISO8601Format())"
        try? await SharedStorage.shared.write(Data(acknowledgement.utf8), for: "widget-ack")
        let schedule = TimelineBuilder.build(song, now: now)
        return Timeline(entries: schedule.entries.map { Entry(date: $0.date, song: song, index: $0.index, ended: $0.ended) },
                        policy: .after(schedule.reloadAfter))
    }
}
struct RefreshLyrics: AppIntent {
    static let title: LocalizedStringResource = "Refresh lyrics widget"
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
        return .result()
    }
}
struct WidgetView: View {
    var entry: Entry
    var body: some View {
        VStack(spacing: 0) {
            LyricCard(title: entry.song.track?.title ?? "CarPlay Lyrics",
                      current: current, next: next,
                      status: entry.ended ? "Waiting for playback update" : (entry.song.status == .synced ? "" : entry.song.status.message),
                      settings: entry.song.settings)
            HStack {
                Spacer()
                Button(intent: RefreshLyrics()) { Image(systemName: "arrow.clockwise").frame(width: 44, height: 28) }
                    .buttonStyle(.plain).accessibilityLabel("Refresh lyrics")
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
    var current: String {
        guard !entry.ended, let i = entry.index, entry.song.lines.indices.contains(i) else { return "" }
        return entry.song.lines[i].text
    }
    var next: String {
        guard !entry.ended, let i = entry.index, entry.song.lines.indices.contains(i + 1) else { return "" }
        return entry.song.lines[i + 1].text
    }
}
struct LyricsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LyricsWidget", intent: WidgetOptions.self, provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("Lyrics").description("Current and next line. Fast updates depend on iOS scheduling.")
            .supportedFamilies([.systemSmall]).containerBackgroundRemovable(true)
    }
}
struct ActivityView: View {
    var context: ActivityViewContext<LyricsActivity>
    @Environment(\.activityFamily) var family
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if family != .small { Text(context.state.title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            LyricCard(title: context.state.title, current: context.isStale ? "" : context.state.current,
                      next: context.isStale ? "" : context.state.next,
                      status: context.isStale ? "Updates paused · open iPhone" : context.state.status, settings: context.state.settings)
        }.padding(12)
    }
}
struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivity.self) { context in ActivityView(context: context) } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { ActivityView(context: context) }
            } compactLeading: {
                Image(systemName: "text.quote")
            } compactTrailing: {
                Text(context.isStale ? "Paused" : "Lyrics").font(.caption)
            } minimal: { Image(systemName: "text.quote") }
        }.supplementalActivityFamilies([.small, .medium])
    }
}
@main struct LyricsWidgetsBundle: WidgetBundle {
    var body: some Widget { LyricsWidget(); LyricsLiveActivity() }
}
