import SwiftUI
import LyricsCore

@main struct LyricsApplication: App {
    @State private var model = SessionModel.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Now Playing", systemImage: "text.quote") { NavigationStack { NowPlayingView(model: model) } }
                Tab("Settings", systemImage: "gearshape") { NavigationStack { SettingsView(model: model) } }
                Tab("Diagnostics", systemImage: "waveform.path.ecg") { NavigationStack { DiagnosticsView(model: model) } }
            }
            .tint(.teal)
            .task { await model.appeared() }
            .onChange(of: phase, initial: true) { _, phase in model.scene(isActive: phase == .active) }
            .alert("CarPlay Lyrics", isPresented: Binding { model.message != nil } set: { if !$0 { model.message = nil } }) {
                Button("OK") {}
            } message: { Text(model.message ?? "") }
        }
    }
}

struct NowPlayingView: View {
    @Bindable var model: SessionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    header
                    ForEach(Array(model.song.lines.enumerated()), id: \.offset) { index, line in
                        let isCurrent = index == model.currentIndex
                        Text(line.text.isEmpty ? CardContent.pause : line.text)
                            .font(.title2.weight(isCurrent ? .bold : .semibold))
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index).accessibilityIdentifier(isCurrent ? "current-line" : "line")
                            .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    }
                }.padding(.horizontal, 20).padding(.bottom, 200)
            }
            .onChange(of: model.currentIndex) { _, index in
                guard let index else { return }
                withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(index, anchor: .center) }
            }
        }
        .navigationTitle(model.song.track?.title ?? "Now Playing").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.isRunning {
                Button("Stop") { Task { await model.stop(reason: "Stopped in the app") } }.accessibilityIdentifier("stop-session")
            }
        }
    }
    @ViewBuilder private var header: some View {
        if !model.isRunning {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.loggedIn ? "Ready" : "Connect Spotify first").font(.title2.bold())
                Text(model.loggedIn ? "Lyrics follow whatever Spotify plays. Your CarPlay automation can start this for you."
                     : "Enter your Client ID in Settings. To test the widget right away, start the demo.").foregroundStyle(.secondary)
                Button { Task { await model.start(.spotify) } } label: { Text("Start Lyrics").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).disabled(!model.loggedIn).accessibilityIdentifier("start-session")
                Button { Task { await model.start(.demo) } } label: { Text("Start Demo").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).accessibilityIdentifier("start-demo")
            }.controlSize(.large).padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.song.track?.artists.joined(separator: ", ") ?? "Spotify").accessibilityIdentifier("artist")
                Text(model.song.status.message).accessibilityIdentifier("status")
                if model.mode == .demo {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Second \(Int(model.song.playbackPosition(at: context.date))) of the demo").monospacedDigit().accessibilityIdentifier("demo-counter")
                    }
                }
            }.font(.subheadline).foregroundStyle(.secondary).padding(.top, 12)
        }
    }
}

struct SettingsView: View {
    @Bindable var model: SessionModel
    var body: some View {
        Form {
            Section {
                TextField("Client ID", text: $model.settings.clientID)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable).submitLabel(.done).accessibilityIdentifier("client-id")
                if model.loggedIn {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green).accessibilityIdentifier("connected")
                    Button("Disconnect", role: .destructive) { Task { await model.disconnectSpotify() } }.accessibilityIdentifier("disconnect-spotify")
                } else {
                    Button(model.connecting ? "Connecting…" : "Connect Spotify") { Task { await model.connectSpotify() } }
                        .disabled(model.connecting || model.settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("connect-spotify")
                }
            } header: { Text("Spotify") } footer: {
                Text("Redirect URI for the Spotify Developer Dashboard:\n\(OAuth.redirectURI)").textSelection(.enabled)
            }
            Section {
                Stepper(value: $model.settings.offset, in: -3...3, step: 0.1) { value("Lyrics offset", model.settings.offset.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " s") }
                    .accessibilityIdentifier("offset")
            } header: { Text("Timing") } footer: { Text("Lyrics too early? Choose a negative value. Wireless car audio usually needs one.") }
            Section("Display") {
                Picker("Layout", selection: $model.settings.preset) {
                    Text("Big").tag(LyricPreset.big); Text("Medium").tag(LyricPreset.medium); Text("Compact").tag(LyricPreset.compact)
                }.pickerStyle(.segmented).accessibilityIdentifier("preset")
                LyricCard(content: CardContent(title: "Lantern Road", current: "The current line is big", next: "The next line is faded"), settings: model.settings, onWallpaper: true)
                    .padding(12).frame(width: 170, height: 170)
                    .background(LinearGradient(colors: [.indigo, .teal], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 26))
                    .frame(maxWidth: .infinity).accessibilityIdentifier("preview")
                Stepper(value: $model.settings.textSize, in: 18...34, step: 1) { value("Largest text size", "\(Int(model.settings.textSize))") }
            }
            Section {
                Toggle("Start when the app opens", isOn: $model.settings.autoStart)
                Toggle("Live Activity", isOn: $model.settings.liveActivity).accessibilityIdentifier("live-activity")
                Toggle("Keep running in the background", isOn: $model.settings.backgroundAudio)
            } header: { Text("Session") } footer: {
                Text("Silent audio keeps the app running next to Spotify. A session ends when CarPlay disconnects or after 10 minutes without music.")
            }
        }
        .navigationTitle("Settings").scrollDismissesKeyboard(.immediately)
        .onChange(of: model.settings) { model.settingsChanged() }
    }
    private func value(_ name: String, _ text: String) -> some View { LabeledContent(name) { Text(text).monospacedDigit() } }
}

struct DiagnosticsView: View {
    @Bindable var model: SessionModel
    @State private var copiedAt: Date?
    var body: some View {
        List {
            Section {
                Button(model.testing ? "Testing…" : "Run Self-Test") { Task { await model.runSelfTest() } }.disabled(model.testing).accessibilityIdentifier("self-test")
                ForEach(model.checks) { check in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(check.name, systemImage: icon(check.result)).foregroundStyle(color(check.result))
                        Text(check.detail).font(.footnote).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("check-\(check.name)").accessibilityValue(check.result.rawValue)
                }
                Button("Copy Report", systemImage: "doc.on.doc") {
                    Task { await model.refreshDiagnostics(); UIPasteboard.general.string = model.report; copiedAt = .now }
                }.accessibilityIdentifier("export-report")
            } footer: {
                Text((copiedAt.map { "Report copied at \($0.formatted(date: .omitted, time: .standard)). " } ?? "") + "The report contains no login data and no lyrics.")
            }
            Section("Now") {
                row("Storage", model.sharing.description)
                row("Login", model.loggedIn ? "Saved in the Keychain" : "None")
                row("Spotify", model.spotifyStatus)
                row("Lyrics", model.song.status.message)
                row("Line", "\(model.currentIndex.map { String($0 + 1) } ?? "None") of \(model.song.lines.count)")
                row("Widget reload", model.lastReload)
                row("Live Activity", model.liveStatus)
                row("Silent audio", model.audioStatus)
                row("Background", model.monitorSummary)
            }
            Section {
                Stepper(value: $model.settings.minimumLineDuration, in: 1...10, step: 0.5) { LabeledContent("Minimum line duration", value: "\(model.settings.minimumLineDuration.formatted()) s") }.accessibilityIdentifier("minimum-duration")
                Stepper(value: $model.settings.widgetLead, in: 0...3, step: 0.1) { LabeledContent("Widget runs early by", value: "\(model.settings.widgetLead.formatted(.number.precision(.fractionLength(1)))) s") }
            } header: { Text("Widget timing") } footer: {
                Text("If the car skips lines, raise the minimum: quicker lines then share one card. If only the widget is late, let it run early.")
            }
            Section {
                Button("Create Pairing Code") { Task { await model.createPairingCode() } }.disabled(model.connecting).accessibilityIdentifier("pairing-code")
            } header: { Text("If the widget cannot reach the app") } footer: {
                Text("Only needed when the self-test says so. The widget then gets its own Spotify login.")
            }
            Section("Timeline requests by iOS") {
                if model.providerCalls.isEmpty { Text("None seen yet").foregroundStyle(.secondary) }
                ForEach(Array(model.providerCalls.reversed().prefix(8).enumerated()), id: \.offset) { Text($0.element.summary).font(.caption.monospaced()) }
            }
            Section("Events") {
                ForEach(Array(model.log.entries.reversed().prefix(30).enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) }
            }
        }
        .navigationTitle("Diagnostics")
        .onChange(of: model.settings) { model.settingsChanged() }
        .task { await model.refreshDiagnostics() }.refreshable { await model.refreshDiagnostics() }
    }
    private func row(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.footnote).foregroundStyle(.secondary); Text(value) }.accessibilityElement(children: .combine)
    }
    private func icon(_ result: SelfTest.Check.Result) -> String {
        switch result { case .pass: "checkmark.circle.fill"; case .fail: "xmark.octagon.fill"; case .info: "info.circle" }
    }
    private func color(_ result: SelfTest.Check.Result) -> Color {
        switch result { case .pass: .green; case .fail: .red; case .info: .secondary }
    }
}
