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

    private var mainText: String { content.current.isEmpty ? content.status : content.current }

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

        /// The current line wins. If it does not fit completely at a readable size, first the title makes room, then
        /// the next line, then both. "Paused" and "Offline" are worth more than the next line.
        init(_ card: LyricCard, size: CGSize) {
            let compact = card.settings.preset == .compact
            let largest = CGFloat(card.settings.textSize) - (compact ? 5 : 0)
            let hasHeader = !card.header.isEmpty
            let hasNext = card.settings.preset != .big && !card.content.current.isEmpty && !card.content.next.isEmpty
            let hasNote = !card.content.status.isEmpty
            let wanted = [(true, true), hasNote ? (true, false) : (false, true), hasNote ? (false, true) : (true, false), (false, false)]
            var best: Layout?
            for (header, next) in wanted where (hasHeader || !header) && (hasNext || !next) {
                let candidate = Layout(card, size: size, largest: largest, showsHeader: header, showsNext: next)
                guard let known = best else { best = candidate; if candidate.isGood(card, largest) { break }; continue }
                if candidate.isComplete(card) != known.isComplete(card) ? candidate.isComplete(card) : candidate.main.size > known.main.size
                    || (!candidate.isComplete(card) && candidate.main.text.count > known.main.text.count) { best = candidate }
                if candidate.isGood(card, largest) { best = candidate; break }
            }
            self = best ?? Layout(card, size: size, largest: largest, showsHeader: false, showsNext: false)
        }
        private func isComplete(_ card: LyricCard) -> Bool { main.text == card.mainText }
        private func isGood(_ card: LyricCard, _ largest: CGFloat) -> Bool {
            // A message such as "Connect Spotify" only has to be complete.
            isComplete(card) && (card.content.current.isEmpty || main.size >= min(card.content.status.isEmpty ? 18 : 16, max(14, (largest * 0.8).rounded())))
        }

        private init(_ card: LyricCard, size: CGSize, largest: CGFloat, showsHeader: Bool, showsNext: Bool) {
            reserved = Accessory.self == EmptyView.self ? 0 : 24
            var free = size.height
            if showsHeader {
                let fit = TextFitter.fit(card.header, width: size.width - reserved, height: 18, weight: .medium, options: [.init(size: 13, rows: 1), .init(size: 12, rows: 1)])
                header = fit; free -= fit.height + Self.spacing
            }
            let width = size.width - (header == nil ? reserved : 0)
            guard !card.content.current.isEmpty else {
                main = TextFitter.fit(card.mainText, width: width, height: free, weight: .bold, options: TextFitter.options(from: min(20, largest), to: 14, manyRows: 4))
                return
            }
            func fitNext(from first: CGFloat, height: CGFloat) -> TextFitter.Fit {
                TextFitter.fit(card.content.next, width: size.width, height: height, weight: .medium,
                               options: stride(from: max(12, first), through: 12, by: -1).map { .init(size: $0, rows: 2) })
            }
            if showsNext {
                let fit = fitNext(from: max(13, (largest * 0.62).rounded()), height: max(16, free * 0.36))
                next = fit; free -= fit.height + Self.spacing
            }
            main = TextFitter.fit(card.content.current, width: width, height: free, weight: .bold,
                                  options: TextFitter.options(from: largest, to: 14, manyRows: showsNext ? 4 : 8))
            // Whatever the lengths of the two lines: the current one is always clearly bigger.
            if let fit = next, fit.size > main.size - 2 { next = fitNext(from: main.size - 2, height: fit.height) }
        }
    }
}
