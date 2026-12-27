import SwiftUI
import WidgetKit
import LyricsCore

public struct LyricCard: View {
    let title: String
    let current: String
    let next: String
    let status: String
    let settings: Settings
    @Environment(\.widgetRenderingMode) private var renderingMode
    public init(title: String, current: String, next: String, status: String, settings: Settings) {
        self.title = title; self.current = current; self.next = next; self.status = status; self.settings = settings
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if settings.preset == .compact {
                Text(excerpt(title, budget: 44)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(excerpt(current.isEmpty ? status : current, budget: settings.preset == .big ? 90 : 68))
                .font(.system(size: settings.preset == .compact ? max(18, settings.textSize - 4) : settings.textSize, weight: .bold))
                .foregroundStyle(.primary).lineLimit(2).minimumScaleFactor(0.8)
                .accessibilityLabel(current.isEmpty ? status : current)
            if settings.preset != .big, !next.isEmpty {
                Text(excerpt(next, budget: 74)).font(.system(size: max(14, settings.textSize * 0.62), weight: .medium))
                    .foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8).accessibilityLabel("Next: " + next)
            }
            if !current.isEmpty, !status.isEmpty {
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .widgetAccentable(renderingMode == .accented)
    }
    private func excerpt(_ text: String, budget: Int) -> String {
        guard text.count > budget else { return text }
        let head = String(text.prefix(budget))
        if let space = head.lastIndex(where: { $0.isWhitespace }) { return String(head[..<space]) + "…" }
        // A single unbreakable token cannot fit; show a neutral label rather than a mid-word cut.
        return "Long lyric · see iPhone"
    }
}
