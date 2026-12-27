import AVFoundation
import LyricsCore

/// Plays silence, mixed with other audio, so iOS lets the app keep running. It never sets Now Playing information,
/// handles no remote commands and does not duck, so Spotify stays in charge of the car's audio controls.
@MainActor final class SilentAudio: AudioKeepingAlive {
    private var player: AVAudioPlayer?
    private var observers: [any NSObjectProtocol] = []
    private var wanted = false
    private var interruptedAt: Date?
    private var lastAttempt = Date.distantPast
    var onEvent: ((String) -> Void)?
    var onRouteChange: ((_ hadCar: Bool, _ hasCar: Bool) -> Void)?
    var isRunning: Bool { player?.isPlaying == true }
    var state: String { isRunning ? "running" : interruptedAt != nil ? "interrupted" : wanted ? "stopped by iOS" : "off" }
    var isInterrupted: Bool { !isRunning && interruptedAt != nil }
    /// Checked regularly as well, because iOS does not announce every route after a call.
    var hasCar: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio } }
    /// Whether another app, such as Spotify, is playing. A change is a hint to ask Spotify right away.
    var othersPlaying: Bool { AVAudioSession.sharedInstance().isOtherAudioPlaying }

    func start() throws {
        wanted = true; lastAttempt = .now
        if observers.isEmpty { observe() }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        if player == nil {
            player = try AVAudioPlayer(data: Self.silence)
            player?.numberOfLoops = -1
        }
        guard player?.play() == true else { throw AudioError.failedToStart }
        interruptedAt = nil
    }
    func stop() {
        wanted = false; interruptedAt = nil; player?.stop(); player = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false)
    }
    /// Called regularly. iOS does not always announce the end of an interruption, so after a while it just tries.
    func recoverIfNeeded(now: Date) {
        guard wanted, !isRunning, now.timeIntervalSince(lastAttempt) >= 5 else { return }
        if let interruptedAt, now.timeIntervalSince(interruptedAt) < 30 { return }
        do { try start(); onEvent?("Silent audio resumed") } catch { lastAttempt = now }
    }
    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { self?.interruption(began: began) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let hadCar = previous?.outputs.contains { $0.portType == .carAudio } ?? false
            let hasCar = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
            MainActor.assumeIsolated {
                self?.onRouteChange?(hadCar, hasCar)
                self?.recoverIfNeeded(now: .now)
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.player = nil; self?.lastAttempt = .distantPast
                self?.onEvent?("iOS restarted its audio services"); self?.recoverIfNeeded(now: .now)
            }
        })
    }
    private func interruption(began: Bool) {
        if began { interruptedAt = .now; onEvent?("Audio interrupted (call, Siri or alarm)") }
        else { interruptedAt = nil; lastAttempt = .distantPast; onEvent?("Audio interruption ended"); recoverIfNeeded(now: .now) }
    }
    /// Ten seconds of 16-bit mono zeros at 8 kHz as a WAV file.
    private static let silence: Data = {
        let rate: UInt32 = 8000, size = rate * 2 * 10
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); number(36 + size); text("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(rate); number(rate * 2)
        number(UInt16(2)); number(UInt16(16)); text("data"); number(size)
        data.append(Data(count: Int(size)))
        return data
    }()
    enum AudioError: Error { case failedToStart }
}
