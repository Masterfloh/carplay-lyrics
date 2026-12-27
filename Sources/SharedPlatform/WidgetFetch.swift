import Foundation
import LyricsCore

enum WidgetFetch {
    static func refreshIfNeeded(_ original: SongSnapshot?, now: Date) async -> SongSnapshot {
        let fallback = original ?? SongSnapshot(status: .sharingUnavailable)
        guard fallback.status != .stopped,
              original == nil || (fallback.endDate.map { $0 <= now } ?? false) || now.timeIntervalSince(fallback.capturedAt) > 60 else { return fallback }
        let storage = SharedStorage.shared
        guard let data = try? await storage.read("tokens"),
              let token = try? JSONDecoder().decode(TokenSet.self, from: data) else { return fallback }
        guard token.expiresAt > now.addingTimeInterval(30) else {
            var value = fallback; value.status = .loginNeeded; value.lines = []; return value
        }
        if let policyData = try? await storage.read("spotify-policy"),
           let policy = try? JSONDecoder().decode(PollPolicy.self, from: policyData), !policy.mayPoll(at: now) { return fallback }
        let http = URLSessionTransport()
        do {
            let start = Date()
            let playback = try await SpotifyClient(http: http).current(token: token.access, now: now)
            let received = Date()
            let lyrics: LyricsResult
            if let track = playback.track {
                let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricsCache")
                lyrics = try await LyricsRepository(store: DirectoryStore(directory: directory), client: LRCLIBClient(http: http)).lookup(track, now: received)
            } else { lyrics = .init(status: playback.status) }
            // A newer app poll, Stop or another song always wins over a late provider request.
            if let current = await storage.loadSnapshot(), let original,
               current.generation != original.generation || current.capturedAt > original.capturedAt { return current }
            let position = (playback.position ?? 0) + (playback.playing ? received.timeIntervalSince(start) / 2 : 0)
            let value = SongSnapshot(track: playback.track, lines: lyrics.lines,
                                     status: playback.playing || lyrics.status != .synced ? lyrics.status : .paused,
                                     position: position, capturedAt: received, isPlaying: playback.playing,
                                     settings: fallback.settings, generation: fallback.generation)
            try await storage.saveSnapshot(value)
            return value
        } catch {
            if case APIError.throttled(let until) = error {
                var policy = PollPolicy(); policy.failure(.throttled(until: until), now: now)
                try? await storage.write(JSONEncoder().encode(policy), for: "spotify-policy")
            }
            var value = fallback
            value.status = error as? APIError == .unauthorized ? .loginNeeded : .offline
            return value
        }
    }
}
