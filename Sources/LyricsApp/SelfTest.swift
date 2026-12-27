import Foundation
import WidgetKit
import LyricsCore

/// Checks on the phone what no simulator can answer. Every result comes with a reason and, if it failed, a next step.
@MainActor struct SelfTest {
    struct Check: Identifiable, Sendable {
        enum Result: String, Sendable { case pass = "PASS", fail = "FAIL", info = "INFO" }
        var id: String { name }
        let name: String
        let result: Result
        let detail: String
    }
    let storage: SharedStorage
    let http: any HTTPTransport
    let tokens: TokenManager
    let sharing: SharingResolution
    let settings: Settings

    func run(audio: String, live: String, liveActive: Bool) -> AsyncStream<Check> {
        AsyncStream { continuation in
            Task { @MainActor in
                let started = Date()
                WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
                continuation.yield(await appGroup())
                continuation.yield(keychain())
                continuation.yield(audio == "running" ? .init(name: "Background audio", result: .pass, detail: "Silent audio is playing. Lock the phone for 10 minutes to see whether iOS lets it continue")
                                   : settings.backgroundAudio ? .init(name: "Background audio", result: .fail, detail: "State: \(audio)")
                                   : .init(name: "Background audio", result: .info, detail: "Turned off in Settings"))
                continuation.yield(liveActive ? .init(name: "Live Activity", result: .pass, detail: "Started. Only the car can show whether the Dashboard displays it")
                                   : settings.liveActivity ? .init(name: "Live Activity", result: .fail, detail: live + ". The widget works without it")
                                   : .init(name: "Live Activity", result: .info, detail: "Turned off in Settings"))
                continuation.yield(await lrclib())
                continuation.yield(await spotify())
                for check in await widget(since: started) { continuation.yield(check) }
                continuation.finish()
            }
        }
    }
    private func appGroup() async -> Check {
        guard sharing.container != nil else {
            return .init(name: "App Group", result: sharing.available ? .info : .fail,
                         detail: sharing.available ? "Not available after re-signing. The shared Keychain is used instead" : "Neither App Group nor shared Keychain work. Use the pairing code below")
        }
        let probe = Data(UUID().uuidString.utf8)
        try? await storage.write(probe, for: "self-test")
        let same = (try? await storage.read("self-test")) == probe
        try? await storage.write(nil, for: "self-test")
        return .init(name: "App Group", result: same ? .pass : .fail, detail: same ? "Wrote and read a file" : "The folder exists, but reading back failed")
    }
    private func keychain() -> Check {
        let store = KeychainStore(group: sharing.keychainGroup), probe = Data(UUID().uuidString.utf8)
        do {
            try store.write(probe, key: "self-test")
            defer { try? store.write(nil, key: "self-test") }
            guard try store.read("self-test") == probe else { return .init(name: "Keychain", result: .fail, detail: "Reading back failed") }
            return .init(name: "Keychain", result: .pass, detail: sharing.keychainGroup == nil ? "Works, but not shared with the widget" : "Works in the group shared with the widget")
        } catch { return .init(name: "Keychain", result: .fail, detail: error.localizedDescription + ". The Spotify login cannot be saved") }
    }
    private func lrclib() async -> Check {
        var request = URLRequest(url: URL(string: "https://lrclib.net/api/search?q=carplaylyrics-selftest-nonexistent")!)
        request.setValue("CarPlayLyrics/1.0 (https://github.com/Masterfloh/carplay-lyrics)", forHTTPHeaderField: "User-Agent")
        do {
            try HTTPValidation.validate(try await http.send(request), now: .now)
            return .init(name: "Network and LRCLIB", result: .pass, detail: "The lyrics service answered")
        } catch { return .init(name: "Network and LRCLIB", result: .fail, detail: error.localizedDescription) }
    }
    private func spotify() async -> Check {
        guard ((try? await tokens.saved()) ?? nil) != nil else { return .init(name: "Spotify", result: .info, detail: "Not connected yet. Demo mode works without it") }
        do {
            let reading = try await SpotifyClient(http: http).current(token: try await tokens.accessToken(), now: .now)
            return .init(name: "Spotify", result: .pass, detail: reading.track.map { "Playing: \($0.title)" } ?? reading.status.message)
        } catch { return .init(name: "Spotify", result: .fail, detail: error.localizedDescription) }
    }
    /// The only real proof of sharing: the widget answers in the common storage.
    private func widget(since started: Date) async -> [Check] {
        let installed = await widgetIsInstalled()
        for _ in 0..<16 {
            if let call = await ProviderCall.recent(in: storage).last, call.requested >= started.addingTimeInterval(-1) {
                return [.init(name: "Widget", result: .pass, detail: "Loaded \(call.entries) entries and shares data with the app")]
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return [.init(name: "Widget", result: installed ? .fail : .info,
                      detail: installed ? "The widget did not report back within 8 s. Repeat once; if it stays like this, use the pairing code below"
                                        : "No Lyrics widget found. Add it to the Home Screen or in Settings > General > CarPlay, then repeat")]
    }
}
private func widgetIsInstalled() async -> Bool {
    await withCheckedContinuation { continuation in
        WidgetCenter.shared.getCurrentConfigurations { result in
            continuation.resume(returning: ((try? result.get()) ?? []).contains { $0.kind == "LyricsWidget" })
        }
    }
}
