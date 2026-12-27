import ActivityKit
import Foundation
import LyricsCore

/// The optional Dashboard tile. Nothing else depends on it: every failure ends in `status` and nowhere else.
@MainActor final class LiveController {
    private var id: String?
    private var lastState: LyricsActivity.ContentState?
    private var lastUpdate = Date.distantPast
    private var startedAt = Date.distantPast
    private(set) var status = "Not started"
    var isActive: Bool { id != nil }

    func start(_ song: SongSnapshot, now: Date) async {
        guard song.settings.liveActivity else { await stop(); status = "Turned off in Settings"; return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { status = "Not allowed in iOS Settings"; return }
        if id != nil { await update(song, now: now); return }
        // Left over from a process that iOS ended: a new activity gets the full eight hours.
        await Self.endAll()
        let state = Self.state(song, now)
        do {
            let activity = try Activity.request(attributes: LyricsActivity(session: song.generation.uuidString), content: Self.content(state, now), pushType: nil)
            id = activity.id; lastState = state; lastUpdate = now; startedAt = now; status = "Running"
        } catch { status = "iOS refused to start it: \(error.localizedDescription)" }
    }
    func update(_ song: SongSnapshot, now: Date) async {
        guard let id else { return }
        guard let activity = Activity<LyricsActivity>.activities.first(where: { $0.id == id }), activity.activityState == .active || activity.activityState == .stale else {
            // Dismissing it is a decision of the user, so it only returns with the next Start.
            self.id = nil; status = "Dismissed. Starts again with the next session"; return
        }
        guard now.timeIntervalSince(startedAt) < 8 * 3600 - 60 else { await stop(); status = "Ended at iOS's eight-hour limit"; return }
        let state = Self.state(song, now)
        guard state != lastState || now.timeIntervalSince(lastUpdate) >= 30 else { return }
        lastState = state; lastUpdate = now
        await Self.push(Self.content(state, now), to: id)
    }
    func stop() async {
        id = nil; lastState = nil; status = "Not running"
        await Self.endAll()
    }
    private static func state(_ song: SongSnapshot, _ now: Date) -> LyricsActivity.ContentState {
        .init(card: song.card(at: now).limited(), preset: song.settings.preset, textSize: song.settings.textSize)
    }
    private static func content(_ state: LyricsActivity.ContentState, _ now: Date) -> ActivityContent<LyricsActivity.ContentState> {
        ActivityContent(state: state, staleDate: now.addingTimeInterval(75))
    }
    /// `Activity` is not Sendable, so these look it up off the main actor instead of sending a reference.
    private nonisolated static func push(_ content: ActivityContent<LyricsActivity.ContentState>, to id: String) async {
        for activity in Activity<LyricsActivity>.activities where activity.id == id { await activity.update(content) }
    }
    private nonisolated static func endAll() async {
        for activity in Activity<LyricsActivity>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
