import ActivityKit
import AppIntents
import LyricsCore
import SwiftUI
import WidgetKit

struct WidgetOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Lyrics widget"
    static let description = IntentDescription("Both options are only needed when Diagnostics reports that sharing does not work.")
    @Parameter(title: "Pairing code", description: "From Diagnostics in the app") var pairing: String?
    @Parameter(title: "Standalone demo", default: false) var demo: Bool
}
struct Entry: TimelineEntry {
    var date: Date
    var card: CardContent
    var settings: Settings
}
struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Self.sample(settings: Settings()) }
    func snapshot(for configuration: WidgetOptions, in context: Context) async -> Entry {
        let now = Date(), song = await SharedStorage.shared.loadSnapshot()
        guard !context.isPreview, let song, song.status != .stopped else { return Self.sample(settings: song?.settings ?? Settings()) }
        return Entry(date: now, card: song.card(at: now), settings: song.settings)
    }
    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<Entry> {
        let store = SharedStorage.shared, song: SongSnapshot
        if configuration.demo {
            // Aligned to the clock, so reloading does not restart the demo.
            song = .demo(at: Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 900).rounded(.down) * 900))
        } else {
            let http = URLSessionTransport(timeout: 8)
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricsCache")
            let lyrics = LyricsRepository(store: DirectoryStore(directory: cache), client: LRCLIBClient(http: http))
            let forced = await store.takeRefreshRequest()
            song = await WidgetRefresher(store: store, http: http, lyrics: lyrics)
                .refresh(pairing: PairingCode(configuration.pairing ?? ""), forced: forced)
        }
        let now = Date(), schedule = TimelineBuilder.build(song, now: now)
        await ProviderCall.record(schedule, song: song, now: now, in: store)
        return Timeline(entries: schedule.entries.map { Entry(date: $0.date, card: song.card(lines: $0.lines, ended: $0.ended), settings: song.settings) },
                        policy: schedule.reloadAfter.map { .after($0) } ?? .never)
    }
    private static func sample(settings: Settings) -> Entry {
        Entry(date: .now, card: CardContent(title: "Lantern Road", current: "The current line is big", next: "The next line is faded"), settings: settings)
    }
}
struct RefreshLyrics: AppIntent {
    static let title: LocalizedStringResource = "Refresh lyrics widget"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        // WidgetKit reloads the widget by itself after its button's intent has finished.
        await SharedStorage.shared.requestRefresh()
        return .result()
    }
}
struct WidgetView: View {
    var entry: Entry
    @Environment(\.showsWidgetContainerBackground) private var hasBackground
    var body: some View {
        LyricCard(content: entry.card, settings: entry.settings, onWallpaper: !hasBackground) {
            Button(intent: RefreshLyrics()) {
                RefreshIcon()
            }.buttonStyle(.plain).accessibilityLabel("Refresh lyrics")
        }
        .padding(12)
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
}
struct LyricsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "LyricsWidget", intent: WidgetOptions.self, provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("Lyrics").description("The current and next line of the song playing on Spotify.")
            .supportedFamilies([.systemSmall]).containerBackgroundRemovable(true).contentMarginsDisabled()
    }
}
struct ActivityView: View {
    var context: ActivityViewContext<LyricsActivity>
    @Environment(\.activityFamily) private var family
    private var card: CardContent {
        context.isStale ? CardContent(title: context.state.card.title, status: "Updates paused · open the app") : context.state.card
    }
    var body: some View {
        if family == .small { LyricCard(content: card, settings: context.state.settings, onWallpaper: false).padding(10) }
        else { LyricCard(content: card, settings: context.state.settings, onWallpaper: false).frame(height: 126).padding(14) }
    }
}
struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivity.self) { ActivityView(context: $0) } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    LyricCard(content: context.state.card, settings: context.state.settings, onWallpaper: false).frame(height: 96)
                }
            } compactLeading: { Image(systemName: "text.quote") } compactTrailing: {
                Image(systemName: context.isStale ? "pause.fill" : "waveform")
            } minimal: { Image(systemName: "text.quote") }
        }.supplementalActivityFamilies([.small])
    }
}
@main struct LyricsWidgetsBundle: WidgetBundle {
    var body: some Widget { LyricsWidget(); LyricsLiveActivity() }
}
