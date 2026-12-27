import AppIntents

/// For the Shortcuts automation "When CarPlay connects". `LiveActivityIntent` lets iOS start the Live Activity
/// although the app is not open, and `AudioPlaybackIntent` lets it start audio.
struct StartLyrics: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Lyrics"
    static let description = IntentDescription("Follows Spotify and keeps the lyrics widget up to date. Connect Spotify in the app first.")
    @MainActor func perform() async throws -> some IntentResult {
        await SessionModel.shared.start(.spotify)
        return .result()
    }
}
/// For the Shortcuts automation "When CarPlay disconnects".
struct StopLyrics: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Lyrics"
    static let description = IntentDescription("Ends the session, the silent audio and the Live Activity.")
    @MainActor func perform() async throws -> some IntentResult {
        await SessionModel.shared.stop(reason: "Stopped by Shortcuts")
        return .result()
    }
}
struct LyricsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartLyrics(), phrases: ["Start \(.applicationName)"], shortTitle: "Start Lyrics", systemImageName: "text.quote")
        AppShortcut(intent: StopLyrics(), phrases: ["Stop \(.applicationName)"], shortTitle: "Stop Lyrics", systemImageName: "stop.circle")
    }
}
