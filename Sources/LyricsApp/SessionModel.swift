import SwiftUI
import WidgetKit
import LyricsCore

struct CheckResult: Identifiable {
    var id: String { name }
    let name: String
    let passed: Bool
    let detail: String
}

@MainActor @Observable final class SessionModel {
    static let shared = SessionModel()
    var settings = Settings()
    var song = SongSnapshot()
    var now = Date()
    var isRunning = false
    var isDemo = false
    var checks: [CheckResult] = []
    var testing = false
    var sharing = "Checking…"
    var lastReload = "Never"
    var spotifyStatus = "Not connected"
    var tokenStatus = "Not checked"
    var liveStatus = "Not started"
    var events: [String] = []
    var errorMessage: String?
    private let audio = SilentAudio()
    private let live = LiveController()
    private var loop: Task<Void, Never>?
    private var lastBeat = Date.distantPast
    private var sessionStart = Date()
    private var lastPlayback = Date()
    init() {
        audio.event = { [weak self] in self?.log($0) }
        audio.carDisconnected = { [weak self] in Task { await self?.stop() } }
    }
    var currentIndex: Int? { song.lineIndex(at: now) }
    var backgroundDuration: String { isRunning ? String(format: "%.0f s session elapsed", now.timeIntervalSince(sessionStart)) : "Inactive" }
    func load() async {
        settings = await SharedStorage.shared.loadSettings()
        sharing = await SharedStorage.shared.resolution.description
        tokenStatus = (try? await SharedStorage.shared.read("tokens")) == nil ? "No saved login" : "Saved in Keychain"
    }
    func saveSettings() async {
        settings = settings.validated()
        do { try await SharedStorage.shared.write(JSONEncoder().encode(settings), for: "settings") }
        catch { errorMessage = "Settings could not be saved" }
        song.settings = settings
        if !settings.liveActivity { await live.stop() }
        else if isRunning { live.start(song: song) }
        if !settings.backgroundAudio { audio.stop() }
        else if isRunning { do { try audio.start() } catch { log("Background audio unavailable") } }
        await persistAndReload(reason: "Settings changed")
    }
    func start(demo: Bool) async {
        await stop()
        await load()
        isDemo = demo; isRunning = true; now = .now; sessionStart = now; lastPlayback = now
        song = demo ? .demo(at: now, settings: settings) : SongSnapshot(status: .loginNeeded, settings: settings)
        if settings.backgroundAudio { do { try audio.start() } catch { log("Audio start failed; foreground and timeline remain available") } }
        live.start(song: song); liveStatus = live.status
        await persistAndReload(reason: demo ? "Demo started" : "Session started")
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }
    func stop() async {
        loop?.cancel(); loop = nil; isRunning = false; audio.stop(); await live.stop(); liveStatus = live.status
        song = SongSnapshot(status: .stopped, settings: settings)
        await persistAndReload(reason: "Session stopped")
    }
    private func tick() async {
        now = .now
        if isDemo {
            lastPlayback = now
            if let end = song.endDate, now >= end { song = .demo(at: now, settings: settings); await persistAndReload(reason: "Demo repeated") }
        }
        if now.timeIntervalSince(lastPlayback) >= 600 { log("Idle timeout"); await stop(); return }
        await live.update(song: song, now: now); liveStatus = live.status
        if now.timeIntervalSince(lastBeat) >= 5 {
            if lastBeat != .distantPast, now.timeIntervalSince(lastBeat) > 10 { log("Heartbeat gap \(Int(now.timeIntervalSince(lastBeat))) s") }
            lastBeat = now; log("Heartbeat; audio \(audio.isRunning ? "running" : "stopped")")
            audio.recoverIfNeeded()
        }
    }
    func persistAndReload(reason: String) async {
        do { try await SharedStorage.shared.saveSnapshot(song) }
        catch { log("Snapshot save failed"); errorMessage = "Widget data could not be saved. Check Diagnostics." }
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
        lastReload = Date().ISO8601Format() + " · " + reason
    }
    func log(_ message: String) {
        events.append(Date().ISO8601Format() + " " + message)
        if events.count > 240 { events.removeFirst(events.count - 240) }
    }
    func selfTest() async {
        guard !testing else { return }
        testing = true; checks = []; defer { testing = false }
        let resolution = await SharedStorage.shared.resolution
        checks.append(CheckResult(name: "App Group", passed: resolution.container != nil, detail: resolution.description))
        do {
            let data = Data(UUID().uuidString.utf8)
            try await SharedStorage.shared.write(data, for: "self-test")
            let read = try await SharedStorage.shared.read("self-test")
            checks.append(CheckResult(name: "Keychain / storage", passed: read == data, detail: "Read-after-write; this alone does not prove extension access"))
            try await SharedStorage.shared.write(nil, for: "self-test")
        } catch { checks.append(CheckResult(name: "Keychain / storage", passed: false, detail: "Storage API failed")) }
        let ack = (try? await SharedStorage.shared.read("widget-ack")).flatMap { String(data: $0, encoding: .utf8) }
        checks.append(CheckResult(name: "Widget sharing", passed: ack?.hasPrefix(song.generation.uuidString) == true,
                                  detail: ack ?? "Add the widget, start demo, wait, then repeat. No extension acknowledgement yet."))
        for (name, address) in [("Network", "https://accounts.spotify.com/.well-known/openid-configuration"),
                                ("LRCLIB", "https://lrclib.net/api/search?q=carplaylyrics-selftest-nonexistent-67291")] {
            do {
                var request = URLRequest(url: URL(string: address)!)
                request.timeoutInterval = 10; request.setValue("CarPlayLyrics/0.1 (https://github.com/Masterfloh/carplay-lyrics)", forHTTPHeaderField: "User-Agent")
                let (_, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                checks.append(CheckResult(name: name, passed: code == 200, detail: "HTTP \(code)"))
            } catch { checks.append(CheckResult(name: name, passed: false, detail: "Network unavailable or timeout")) }
        }
        checks.append(CheckResult(name: "Spotify login", passed: tokenStatus == "Saved in Keychain", detail: tokenStatus + "; live access checked by playback polling"))
        let wasRunning = audio.isRunning
        do {
            try audio.start()
            checks.append(CheckResult(name: "Audio", passed: audio.isRunning, detail: "Player start checked; locked-phone survival still requires device test"))
        } catch { checks.append(CheckResult(name: "Audio", passed: false, detail: "Audio activation failed")) }
        if !wasRunning { audio.stop() }
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
        checks.append(CheckResult(name: "Widget reload", passed: true, detail: "Request submitted; iOS display timing cannot be observed here"))
        if settings.liveActivity {
            live.start(song: song)
            checks.append(CheckResult(name: "Live Activity", passed: live.status.hasPrefix("Active") || live.status.hasPrefix("Existing"), detail: live.status))
            if !isRunning { await live.stop() }
        } else { checks.append(CheckResult(name: "Live Activity", passed: false, detail: "Disabled in Settings; widget unaffected")) }
        liveStatus = live.status
    }
    var report: String {
        (["CarPlay Lyrics diagnostics", "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)", sharing,
          "Spotify: \(spotifyStatus)", "Tokens: \(tokenStatus)", "Status: \(song.status.rawValue)",
          "Line index: \(currentIndex.map(String.init) ?? "none")", "Reload: \(lastReload)", "Activity: \(liveStatus)", backgroundDuration,
          "Provider callbacks/acknowledgements are not measurements of actual onscreen render time."]
         + checks.map { "\($0.passed ? "PASS" : "FAIL") \($0.name): \($0.detail)" } + events).joined(separator: "\n")
    }
}
