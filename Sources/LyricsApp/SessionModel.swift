import Network
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit
import LyricsCore

/// Connects the engine with iOS: audio, widget, Live Activity and storage. All decisions that can be made without iOS
/// live in LyricsCore, where they are tested with simulated time.
@MainActor @Observable final class SessionModel {
    enum Mode: Equatable { case stopped, demo, spotify }
    static let shared = SessionModel()

    var settings = Settings()
    private(set) var mode = Mode.stopped
    private(set) var song = SongSnapshot(status: .stopped)
    private(set) var currentIndex: Int?
    private(set) var spotifyStatus = "No request yet"
    private(set) var loggedIn = false
    private(set) var connecting = false
    private(set) var liveStatus = "Not started"
    private(set) var audioStatus = "off"
    private(set) var lastReload = "Never"
    private(set) var log = EventLog()
    private(set) var providerCalls: [ProviderCall] = []
    private(set) var checks: [SelfTest.Check] = []
    private(set) var testing = false
    var message: String?
    let sharing = SharedStorage.shared.resolution
    var isRunning: Bool { mode != .stopped }

    @ObservationIgnored private let storage = SharedStorage.shared
    @ObservationIgnored private let audio = SilentAudio()
    @ObservationIgnored private let live = LiveController()
    @ObservationIgnored private let http: any HTTPTransport
    @ObservationIgnored private let login: SpotifyLogin
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var tokens: TokenManager
    @ObservationIgnored private var engine: SessionEngine?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    @ObservationIgnored private var saved = Settings()
    @ObservationIgnored private var monitor = SessionMonitor(now: .now)
    @ObservationIgnored private var gate = ReloadGate()
    @ObservationIgnored private var seenStorage = -1
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var othersPlaying = false
    @ObservationIgnored private var foreground = false
    @ObservationIgnored private var loading: Task<Void, Never>?

    private init() {
        var transport: any HTTPTransport = URLSessionTransport(), browser: any LoginBrowser = SystemLoginBrowser()
        #if DEBUG
        if TestSupport.usesFakeServices { transport = FakeServices(); browser = FakeBrowser() }
        #endif
        http = transport; login = SpotifyLogin(browser: browser)
        tokens = TokenManager(clientID: "", store: SharedStorage.shared, http: transport)
        audio.onEvent = { [weak self] in self?.note($0) }
        audio.onRouteChange = { [weak self] hadCar, hasCar in
            self?.monitor.routeChanged(hadCar: hadCar, hasCar: hasCar, now: .now)
            if hadCar != hasCar { self?.note(hasCar ? "CarPlay audio connected" : "CarPlay audio disconnected") }
        }
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                self?.note(online ? "Network available" : "No network")
                if online { await self?.engine?.pollSoon() }
            }
        }
        network.start(queue: .main)
    }

    // MARK: Launch

    /// Also awaited by intents, which can run before any window exists.
    func load() async {
        if loading == nil { loading = Task { await restore() } }
        await loading?.value
    }
    private func restore() async {
        #if DEBUG
        if TestSupport.resets { await TestSupport.reset(storage) }
        #endif
        settings = await storage.loadSettings(); saved = settings
        if let data = try? await storage.read("event-log"), let old = try? JSONDecoder().decode(EventLog.self, from: data) { log = old }
        if let beat = UserDefaults.standard.object(forKey: "session-alive") as? Date {
            note("The last session was cut off after \(beat.ISO8601Format()): iOS or you closed the app")
            UserDefaults.standard.removeObject(forKey: "session-alive")
        }
        tokens = TokenManager(clientID: settings.clientID, store: storage, http: http)
        song.settings = settings
        await refreshLogin()
    }
    func appeared() async {
        await load()
        if !isRunning, settings.autoStart, loggedIn { await start(.spotify) } else if !isRunning { await live.stop() }
        await refreshDiagnostics()
    }
    func scene(isActive: Bool) {
        foreground = isActive
        if isActive { Task { await engine?.pollSoon(); await refreshDiagnostics() } }
    }

    // MARK: Session

    /// Runs one change after the other. The user, Shortcuts and the session itself may all ask at the same moment.
    private func serialized(_ work: @escaping @MainActor () async -> Void) async {
        let previous = transition
        let task = Task { await previous?.value; await work() }
        transition = task
        await task.value
    }
    func start(_ wanted: Mode) async {
        await load()
        await serialized { await self.begin(wanted) }
    }
    func stop(reason: String) async {
        await load()
        await serialized { await self.end(reason: reason) }
    }
    private func begin(_ wanted: Mode) async {
        if wanted == .spotify, mode == .spotify {
            // CarPlay connected again: keep the session, but revive whatever iOS stopped meanwhile.
            monitor.confirmPlayback(at: .now)
            await engine?.pollSoon(); startAudio(); await live.start(song, now: .now)
            return
        }
        if isRunning { await end(reason: "Restarting") }
        let now = Date()
        mode = wanted; monitor = SessionMonitor(now: now); gate = ReloadGate(); seenStorage = -1; othersPlaying = audio.othersPlaying
        note(wanted == .demo ? "Demo started" : "Session started")
        UserDefaults.standard.set(now, forKey: "session-alive")
        startAudio()
        if wanted == .demo { song = .demo(at: now, settings: settings) }
        else {
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricsCache")
            let engine = SessionEngine(settings: settings, tokens: tokens, lyrics: LyricsRepository(store: DirectoryStore(directory: folder), client: LRCLIBClient(http: http)),
                                       http: http, store: storage)
            self.engine = engine
            await engine.start()
            song = await engine.view().song
        }
        await live.start(song, now: .now)
        if wanted == .demo { await publish("Demo started") }
        updateDerived(.now)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.tick() else { return }
                try? await Task.sleep(for: .seconds(pause))
            }
        }
    }
    /// Also cleans up when nothing runs: iOS may have ended the app earlier and left its Live Activity and widget behind.
    private func end(reason: String) async {
        loop?.cancel(); loop = nil
        await engine?.stop(); engine = nil
        mode = .stopped; audio.stop()
        song = SongSnapshot(status: .stopped, settings: settings)
        await live.stop()
        note(reason)
        UserDefaults.standard.removeObject(forKey: "session-alive")
        await publish(reason); await saveLog()
        updateDerived(.now)
    }
    private func startAudio() {
        guard settings.backgroundAudio else { audio.stop(); return }
        guard !audio.isRunning else { return }
        do { try audio.start() } catch { note("Silent audio could not start: \(error.localizedDescription)") }
    }

    /// One turn of the session. Returns the seconds until the next one, or nil when the session is over.
    private func tick() async -> Double? {
        let now = Date()
        let notes = monitor.tick(now: now, audio: audio.state, hasCar: audio.hasCar, interrupted: audio.isInterrupted)
        for line in notes { note(line) }
        if !notes.isEmpty { UserDefaults.standard.set(now, forKey: "session-alive"); await saveLog() }
        if let engine {
            let playing = audio.othersPlaying
            if playing != othersPlaying { othersPlaying = playing; await engine.pollSoon() }
            var view = await engine.view()
            // Both return at once if a request is already running, so a slow server never delays the display.
            if now >= view.nextPoll { Task { await engine.poll() } }
            if view.needsLyrics { Task { await engine.fetchLyrics() } }
            view = await engine.view()
            guard engine === self.engine else { return nil }
            if let confirmed = view.confirmedPlaybackAt { monitor.confirmPlayback(at: confirmed) }
            // While Spotify cannot be asked, audio from another app is the best sign that the music goes on.
            if view.unanswered, playing { monitor.confirmPlayback(at: now) }
            spotifyStatus = view.diagnostic
            if view.storageRevision != seenStorage { seenStorage = view.storageRevision; song = view.song }
            if gate.shouldReload(view, now: now) { await publish(view.song.track?.title == nil ? view.song.status.message : "Song, position or lyrics changed") }
        } else {
            monitor.confirmPlayback(at: now)
            if song.hasEnded(at: now) { song = .demo(at: now, settings: settings); await publish("Demo repeated") }
        }
        if now.timeIntervalSince(lastSave) >= WidgetRefresher.appHeartbeat { await save(song.reanchored(at: now), mirror: false) }
        audio.recoverIfNeeded(now: now)
        await live.update(song, now: now)
        updateDerived(now)
        if let reason = monitor.stopReason(now: now) {
            Task { await stop(reason: reason.rawValue) }
            return nil
        }
        // Wake exactly for the next line, otherwise once a second in the background to save battery.
        let next = song.nextChange(after: now).map { $0.timeIntervalSince(.now) + 0.01 } ?? 1
        return min(foreground ? 0.25 : 1, max(0.05, next))
    }
    private func updateDerived(_ now: Date) {
        let index = song.lineIndex(at: now)
        if index != currentIndex { currentIndex = index }
        if live.status != liveStatus { liveStatus = live.status }
        if audio.state != audioStatus { audioStatus = audio.state }
    }
    private func save(_ snapshot: SongSnapshot, mirror: Bool) async {
        lastSave = .now
        do { try await storage.saveSnapshot(snapshot, mirror: mirror) } catch { note("Could not save data for the widget: \(error.localizedDescription)") }
    }
    private func publish(_ reason: String) async {
        await save(isRunning ? song.reanchored(at: .now) : song, mirror: true)
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
        lastReload = Date().formatted(date: .omitted, time: .standard) + " · " + reason
    }

    // MARK: Settings and login

    /// Saves shortly after the last change, so dragging a slider does not reload the widget for every step.
    func settingsChanged() {
        settingsTask?.cancel()
        settingsTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { await applySettings() }
        }
    }
    func applySettings() async {
        await load()
        await serialized {
            let new = self.settings.validated()
            guard new != self.saved else { return }
            let clientChanged = new.clientID != self.saved.clientID
            self.saved = new; self.settings = new
            do { try await self.storage.write(JSONEncoder().encode(new), for: "settings", mirror: true) }
            catch { self.message = "The settings could not be saved: \(error.localizedDescription)" }
            if clientChanged {
                if self.mode == .spotify { await self.end(reason: "Client ID changed") }
                self.tokens = TokenManager(clientID: new.clientID, store: self.storage, http: self.http)
                await self.refreshLogin()
            }
            self.song.settings = new
            await self.engine?.updateSettings(new)
            if self.isRunning {
                self.startAudio()
                await self.live.start(self.song, now: .now)
            }
            self.updateDerived(.now)
            // The engine reports its own change; everything else has to be published here.
            if self.mode != .spotify { await self.publish("Settings changed") }
        }
    }
    private func refreshLogin() async { loggedIn = ((try? await tokens.saved()) ?? nil) != nil }
    func connectSpotify() async {
        await applySettings()
        guard !connecting, !settings.clientID.isEmpty else { return }
        connecting = true; defer { connecting = false }
        do {
            try await login.connect(using: tokens, clientID: settings.clientID)
            await refreshLogin(); note("Spotify connected")
            if mode == .spotify { await stop(reason: "Restarting with the new login") }
            await start(.spotify)
        } catch { message = Self.loginAdvice(error) }
    }
    func disconnectSpotify() async {
        if mode == .spotify { await stop(reason: "Spotify disconnected") }
        do { try await tokens.logout() } catch { message = "The saved login could not be removed: \(error.localizedDescription)" }
        await refreshLogin()
    }
    private static func loginAdvice(_ error: any Error) -> String {
        switch error as? APIError {
        case .offline: "No network. Try again when you are online."
        case .forbidden: "Spotify denied access. Check that your account is allowed in the Spotify Developer Dashboard."
        case .unauthorized: "Spotify rejected the Client ID. Copy it again from the Spotify Developer Dashboard."
        default: "The Spotify login was not completed. If Spotify showed an error, check the Client ID and that the redirect URI is exactly \(OAuth.redirectURI)."
        }
    }
    /// A second, separate Spotify login for the widget. See `PairingCode`.
    func createPairingCode() async {
        await applySettings()
        guard !connecting, !settings.clientID.isEmpty else { message = "Enter your Client ID in Settings first."; return }
        connecting = true; defer { connecting = false }
        do {
            let own = TokenManager(clientID: settings.clientID, store: MemoryStore(), http: http)
            try await login.connect(using: own, clientID: settings.clientID)
            guard let refresh = try await own.saved()?.refresh else { throw APIError.malformed }
            let code = try PairingCode(clientID: settings.clientID, refresh: refresh, settings: settings).encoded()
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
            message = "The pairing code is on the clipboard for 10 minutes. Hold the Lyrics widget on the Home Screen, tap Edit Widget and paste it. Treat it like a password."
        } catch { message = Self.loginAdvice(error) }
    }

    // MARK: Diagnostics

    func note(_ text: String) { log.add(text, at: .now) }
    private func saveLog() async { try? await storage.write(JSONEncoder().encode(log), for: "event-log") }
    func refreshDiagnostics() async { providerCalls = await ProviderCall.recent(in: storage) }
    var monitorSummary: String {
        isRunning ? "\(monitor.gapCount) gaps, longest \(Int(monitor.longestGap)) s" : "No session"
    }
    func runSelfTest() async {
        guard !testing else { return }
        testing = true; checks = []
        defer { testing = false }
        await load()
        let wasRunning = isRunning
        // The checks need a session, because audio and Live Activity only exist within one.
        if !wasRunning { await start(.demo) }
        let test = SelfTest(storage: storage, http: http, tokens: tokens, sharing: sharing, settings: settings)
        for await check in test.run(audio: audio.state, live: liveStatus, liveActive: live.isActive) { checks.append(check) }
        if !wasRunning { await stop(reason: "Self-test finished") }
        note("Self-test: \(checks.filter { $0.result == .pass }.count) of \(checks.count) passed")
        await refreshDiagnostics()
    }
    /// Contains no tokens, no Client ID and no lyrics.
    var report: String {
        let device = UIDevice.current
        var lines = ["CarPlay Lyrics \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "?") · iOS \(device.systemVersion)",
                     "Storage: \(sharing.description)", "Login: \(loggedIn ? "saved" : "none")", "Spotify: \(spotifyStatus)",
                     "Mode: \(mode) · lyrics: \(song.status.rawValue) · line \(currentIndex.map { String($0 + 1) } ?? "none") of \(song.lines.count)",
                     "Settings: \(settings.preset.rawValue), offset \(settings.offset), widget lead \(settings.widgetLead), minimum \(settings.minimumLineDuration), size \(settings.textSize)",
                     "Audio: \(audioStatus) · Live Activity: \(liveStatus)", "Background: \(monitorSummary)", "Last reload request: \(lastReload)", "", "Self-test"]
        lines += checks.isEmpty ? ["Not run"] : checks.map { "\($0.result.rawValue) \($0.name): \($0.detail)" }
        lines += ["", "Widget timeline requests by iOS (not proof of what the car displayed)"] + (providerCalls.isEmpty ? ["None seen"] : providerCalls.map(\.summary))
        lines += ["", "Events"] + log.entries
        return lines.joined(separator: "\n")
    }
}
