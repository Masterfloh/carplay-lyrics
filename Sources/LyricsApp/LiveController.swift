import ActivityKit
import Foundation
import LyricsCore

@MainActor final class LiveController {
    private var activity: Activity<LyricsActivity>?
    private var lastState: LyricsActivity.ContentState?
    private var lastUpdate = Date.distantPast
    private var startedAt = Date.distantPast
    private(set) var status = "Not started"
    func start(song: SongSnapshot) {
        guard song.settings.liveActivity else { status = "Disabled"; return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { status = "Not allowed by iOS"; return }
        activity = Activity<LyricsActivity>.activities.first
        if activity != nil { status = "Existing activity attached"; startedAt = .now; return }
        do {
            let state = state(for: song, at: .now)
            activity = try Activity.request(attributes: LyricsActivity(session: song.generation.uuidString),
                                            content: ActivityContent(state: state, staleDate: .now.addingTimeInterval(30)), pushType: nil)
            lastState = state; lastUpdate = .now; startedAt = .now; status = "Active; Dashboard visibility unconfirmed"
        } catch { status = "Start denied by system" }
    }
    func update(song: SongSnapshot, now: Date) async {
        guard let activity else { return }
        if activity.activityState == .dismissed || activity.activityState == .ended {
            self.activity = nil; status = "Dismissed or expired · Start to retry"; return
        }
        guard now.timeIntervalSince(startedAt) < 8 * 3600 else { await stop(); status = "Eight-hour limit reached"; return }
        let state = state(for: song, at: now)
        guard state != lastState || now.timeIntervalSince(lastUpdate) >= 20 else { return }
        await Self.push(ActivityContent(state: state, staleDate: now.addingTimeInterval(30)), to: activity.id)
        lastState = state; lastUpdate = now
    }
    /// `Activity` is not Sendable, so look it up off the main actor instead of sending our reference.
    private nonisolated static func push(_ content: ActivityContent<LyricsActivity.ContentState>, to id: String) async {
        for activity in Activity<LyricsActivity>.activities where activity.id == id { await activity.update(content) }
    }
    func stop() async {
        for item in Activity<LyricsActivity>.activities { await item.end(nil, dismissalPolicy: .immediate) }
        activity = nil; lastState = nil; status = "Stopped"
    }
    private func state(for song: SongSnapshot, at now: Date) -> LyricsActivity.ContentState {
        let i = song.lineIndex(at: now)
        return LyricsActivity.ContentState(title: String((song.track?.title ?? "CarPlay Lyrics").prefix(100)),
                                          current: i.map { String(song.lines[$0].text.prefix(240)) } ?? "",
                                          next: i.flatMap { song.lines.indices.contains($0 + 1) ? String(song.lines[$0 + 1].text.prefix(200)) : nil } ?? "",
                                          status: song.status == .synced ? "" : song.status.message,
                                          preset: song.settings.preset, textSize: song.settings.textSize)
    }
}
