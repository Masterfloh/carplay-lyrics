import AVFoundation
import LyricsCore

@MainActor final class SilentAudio: AudioKeepingAlive {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var wanted = false
    private var interrupted = false
    var event: ((String) -> Void)?
    var carDisconnected: (() -> Void)?
    var isRunning: Bool { player?.isPlaying == true }
    func start() throws {
        wanted = true
        if observers.isEmpty { observe() }
        guard !interrupted else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        if player == nil {
            player = try AVAudioPlayer(data: Self.silence())
            player?.numberOfLoops = -1
        }
        guard player?.play() == true else { throw AudioError.failedToStart }
        event?("Mixed silent audio active")
    }
    func stop() {
        wanted = false; player?.stop(); player = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        interrupted = false
    }
    func recoverIfNeeded() {
        guard wanted, !interrupted, !isRunning else { return }
        do { try start() } catch { event?("Audio recovery failed") }
    }
    private func observe() {
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            let resume = ((note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0) & AVAudioSession.InterruptionOptions.shouldResume.rawValue != 0
            Task { @MainActor in
                guard let self else { return }
                self.interrupted = began
                if began { self.player?.pause(); self.event?("Audio interruption began") }
                else {
                    self.event?("Audio interruption ended; resume permission \(resume)")
                    if resume { self.recoverIfNeeded() }
                }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let previousCar = (note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs.contains { $0.portType == .carAudio } ?? false
            Task { @MainActor in
                guard let self else { return }
                let currentCar = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
                self.event?("Audio route changed")
                if previousCar && !currentCar { self.carDisconnected?() }
                else { self.recoverIfNeeded() }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.player = nil; self?.event?("Audio services reset"); self?.recoverIfNeeded()
            }
        })
    }
    private static func silence() -> Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { var little = value.littleEndian; withUnsafeBytes(of: &little) { data.append(contentsOf: $0) } }
        text("RIFF"); number(UInt32(36 + 16000)); text("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(UInt32(8000)); number(UInt32(16000))
        number(UInt16(2)); number(UInt16(16)); text("data"); number(UInt32(16000))
        data.append(Data(repeating: 0, count: 16000))
        return data
    }
    enum AudioError: Error { case failedToStart }
}
