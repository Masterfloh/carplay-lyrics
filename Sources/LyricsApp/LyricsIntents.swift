import AppIntents

struct StartLyrics: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Lyrics"
    static let description = IntentDescription("Start following Spotify. Configure login in the app first.")
    @MainActor func perform() async throws -> some IntentResult {
        await SessionModel.shared.start(demo: false)
        return .result()
    }
}
struct StopLyrics: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Stop Lyrics"
    @MainActor func perform() async throws -> some IntentResult {
        await SessionModel.shared.stop()
        return .result()
    }
}
struct LyricsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartLyrics(), phrases: ["Start \(.applicationName)"], shortTitle: "Start Lyrics", systemImageName: "text.quote")
        AppShortcut(intent: StopLyrics(), phrases: ["Stop \(.applicationName)"], shortTitle: "Stop Lyrics", systemImageName: "stop.circle")
    }
}
