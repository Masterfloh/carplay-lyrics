import SwiftUI
import WidgetKit
import LyricsCore

/// The card on the CarPlay widget page, the Lock Screen and in the Live Activity. Tests render exactly this view.
struct LyricCard<Accessory: View>: View {
    let content: CardContent
    let settings: Settings
    /// Without a background the text sits directly on the CarPlay wallpaper, whose brightness is unknown.
    let onWallpaper: Bool
    let accessory: Accessory
    @Environment(\.widgetRenderingMode) private var renderingMode

    init(content: CardContent, settings: Settings, onWallpaper: Bool, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.content = content; self.settings = settings; self.onWallpaper = onWallpaper; self.accessory = accessory()
    }
    private var strong: Color { onWallpaper && renderingMode == .fullColor ? .white : .primary }
    private var faded: Color { onWallpaper && renderingMode == .fullColor ? .white.opacity(0.78) : .secondary }
    /// "Paused" and "Offline" join the title, so they never cost lyric space.
    private var header: String {
        let note = content.current.isEmpty ? "" : content.status
        if settings.preset == .big { return note }
        return [note, content.title].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = Layout(self, size: geometry.size)
            VStack(alignment: .leading, spacing: Layout.spacing) {
                if let header = layout.header {
                    text(header, weight: .medium).foregroundStyle(faded).padding(.trailing, layout.reserved)
                }
                text(layout.main, weight: .bold).foregroundStyle(strong).widgetAccentable()
                    .padding(.trailing, layout.header == nil ? layout.reserved : 0)
                if let next = layout.next {
                    text(next, weight: .medium).foregroundStyle(faded).accessibilityLabel("Next: " + content.next)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .shadow(color: onWallpaper && renderingMode == .fullColor ? .black.opacity(0.55) : .clear, radius: 3, y: 1)
            .overlay(alignment: .topTrailing) { accessory.foregroundStyle(faded) }
        }
    }
    private func text(_ fit: TextFitter.Fit, weight: Font.Weight) -> some View {
        Text(fit.text).font(.system(size: fit.size, weight: weight)).lineLimit(fit.rows).minimumScaleFactor(0.9)
            .fixedSize(horizontal: false, vertical: true)
    }

    @MainActor struct Layout {
        static var spacing: CGFloat { 5 }
        var header: TextFitter.Fit?
        var main: TextFitter.Fit
        var next: TextFitter.Fit?
        var reserved: CGFloat
        init(_ card: LyricCard, size: CGSize) {
            reserved = Accessory.self == EmptyView.self ? 0 : 24
            var free = size.height
            if !card.header.isEmpty {
                let fit = TextFitter.fit(card.header, width: size.width - reserved, height: 18, weight: .medium, options: [.init(size: 13, rows: 1), .init(size: 12, rows: 1)])
                header = fit; free -= fit.height + Self.spacing
            }
            let compact = card.settings.preset == .compact
            let largest = CGFloat(card.settings.textSize) - (compact ? 5 : 0)
            let width = size.width - (header == nil ? reserved : 0)
            guard !card.content.current.isEmpty else {
                main = TextFitter.fit(card.content.status, width: width, height: free, weight: .bold, options: TextFitter.options(from: min(20, largest), to: 14, manyRows: 4))
                return
            }
            if card.settings.preset != .big, !card.content.next.isEmpty {
                // The current line matters more: the next one gets at most a third of the space.
                let small = max(13, (largest * 0.62).rounded())
                let fit = TextFitter.fit(card.content.next, width: size.width, height: free * 0.36, weight: .medium,
                                         options: stride(from: small, through: 12, by: -1).map { .init(size: $0, rows: 2) })
                next = fit; free -= fit.height + Self.spacing
            }
            main = TextFitter.fit(card.content.current, width: width, height: free, weight: .bold,
                                  options: TextFitter.options(from: largest, to: 14, manyRows: card.settings.preset == .big ? 6 : 4))
        }
    }
}
