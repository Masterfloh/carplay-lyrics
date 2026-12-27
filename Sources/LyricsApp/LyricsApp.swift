import SwiftUI
import LyricsCore

@main struct LyricsApplication: App {
    @State private var model = SessionModel.shared
    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { NowPlayingView(model: model) }.tabItem { Label("Now Playing", systemImage: "text.quote") }
                NavigationStack { SettingsView(model: model) }.tabItem { Label("Settings", systemImage: "gearshape") }
                NavigationStack { DiagnosticsView(model: model) }.tabItem { Label("Diagnostics", systemImage: "waveform.path.ecg") }
            }
            .tint(.teal)
            .task { await model.load() }
            .alert("Session information", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
        }
    }
}

struct NowPlayingView: View {
    @Bindable var model: SessionModel
    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    Text(model.song.track?.title ?? "Ready when you are").font(.title2.bold()).accessibilityIdentifier("track-title")
                    Text(model.song.track?.artists.joined(separator: ", ") ?? "Connect Spotify in Settings, or try the demo.").foregroundStyle(.secondary)
                    Text(model.song.status.message).font(.subheadline)
                    if model.isRunning {
                        Button("Stop session", role: .destructive) { Task { await model.stop() } }.accessibilityIdentifier("stop-session")
                    } else {
                        Button("Start lyrics") { Task { await model.start(demo: false) } }.accessibilityIdentifier("start-session")
                    }
                    Button("Start demo") { Task { await model.start(demo: true) } }.accessibilityIdentifier("start-demo")
                }
                if model.isDemo { Section { Text("Invented lyrics · silent demo · \(Int(model.song.playbackPosition(at: model.now))) seconds").monospacedDigit().accessibilityIdentifier("demo-counter") } }
                Section("Lyrics") {
                    ForEach(Array(model.song.lines.enumerated()), id: \.offset) { index, line in
                        Text(line.text.isEmpty ? "Instrumental break" : line.text)
                            .font(index == model.currentIndex ? .title3.bold() : .body)
                            .foregroundStyle(index == model.currentIndex ? .primary : .secondary)
                            .id(index).accessibilityIdentifier(index == model.currentIndex ? "current-line" : "lyric-\(index)")
                    }
                    if model.song.lines.isEmpty { Text(model.song.status.message).foregroundStyle(.secondary) }
                }
            }
            .onChange(of: model.currentIndex) { _, value in if let value { proxy.scrollTo(value, anchor: .center) } }
            .navigationTitle("Now Playing")
        }
    }
}

struct SettingsView: View {
    @Bindable var model: SessionModel
    var body: some View {
        Form {
            Section("Spotify") {
                TextField("Client ID", text: $model.settings.clientID).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("client-id")
                Text("Redirect URI: carplay-lyrics-auth://callback").font(.caption).textSelection(.enabled)
                Text(model.tokenStatus)
                Button(model.connecting ? "Connecting…" : "Connect Spotify") { Task { await model.connectSpotify() } }
                    .disabled(model.connecting || model.settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("connect-spotify")
                Button("Disconnect Spotify", role: .destructive) { Task { await model.disconnectSpotify() } }
            }
            Section("Timing") {
                Slider(value: $model.settings.offset, in: -3...3, step: 0.1) { Text("Lyrics offset") }
                Text(String(format: "Offset: %+.1f seconds", model.settings.offset)).monospacedDigit()
                Text("Negative values show earlier playback positions, useful when wireless audio arrives late.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Preset", selection: $model.settings.preset) { ForEach(LyricPreset.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                Slider(value: $model.settings.textSize, in: 18...34, step: 1) { Text("Text size") }
                Toggle("Live Activity", isOn: $model.settings.liveActivity)
                Toggle("Background audio experiment", isOn: $model.settings.backgroundAudio)
                Text("Silent mixed audio may help while locked; iOS can still suspend this app.").font(.caption).foregroundStyle(.secondary)
            }
            Button("Save settings") { Task { await model.saveSettings() } }.accessibilityIdentifier("save-settings")
        }.navigationTitle("Settings")
    }
}

struct DiagnosticsView: View {
    @Bindable var model: SessionModel
    @State private var copied = false
    var body: some View {
        List {
            Section("Self-test") {
                Button(model.testing ? "Testing…" : "Run self-test") { Task { await model.selfTest() } }
                    .disabled(model.testing).accessibilityIdentifier("self-test")
                ForEach(model.checks) { check in
                    VStack(alignment: .leading) {
                        Label(check.name + (check.passed ? " · Pass" : " · Fail"), systemImage: check.passed ? "checkmark.circle" : "exclamationmark.triangle")
                        Text(check.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Current state") {
                Text(model.sharing)
                LabeledContent("Spotify", value: model.spotifyStatus)
                LabeledContent("Tokens", value: model.tokenStatus)
                LabeledContent("Lyrics", value: model.song.status.message)
                LabeledContent("Current line", value: model.currentIndex.map { String($0 + 1) } ?? "None")
                LabeledContent("Live Activity", value: model.liveStatus)
                Text("Last reload: " + model.lastReload).font(.caption)
                Text(model.backgroundDuration)
            }
            Section("Widget timing experiment") {
                Slider(value: $model.settings.minimumLineDuration, in: 1...30, step: 1) { Text("Minimum line duration") }
                Text("Minimum line duration: \(Int(model.settings.minimumLineDuration)) seconds")
                Text("Apple does not guarantee this cadence. Provider requests do not prove a line appeared on the car screen.").font(.caption)
                Button("Apply timing") { Task { await model.saveSettings() } }
            }
            Section {
                Button(copied ? "Report copied" : "Copy diagnostic report") { UIPasteboard.general.string = model.report; copied = true }.accessibilityIdentifier("export-report")
                Text("Reports contain status and timing, never login tokens.").font(.caption)
            }
            Section("Recent events") { ForEach(Array(model.events.suffix(20).enumerated()), id: \.offset) { _, event in Text(event).font(.caption.monospaced()) } }
        }.navigationTitle("Diagnostics")
    }
}
