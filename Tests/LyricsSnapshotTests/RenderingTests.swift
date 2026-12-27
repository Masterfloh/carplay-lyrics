import SwiftUI
import WidgetKit
import XCTest
@testable import LyricsCore

/// Renders the card exactly as the widget and the Live Activity use it. The PNGs are exported by CI and checked by eye;
/// the assertions cover what a machine can judge: nothing is clipped, nothing is empty, words stay whole.
final class RenderingTests: XCTestCase {
    private enum Surface: String, CaseIterable { case carPlay, light, dark }
    static let songs: [(String, CardContent)] = [
        ("short", CardContent(title: "Lantern Road", current: "Glow tonight", next: "Follow me home")),
        ("typical", CardContent(title: "Runaway Lanterns (U & I)", current: "A paper moon is waiting by the garden gate", next: "And every window hums a quiet tune")),
        ("long", CardContent(title: "A Remarkably Long Invented Title (Extended Festival Mix)", current: "We counted seventeen lanterns floating over the river while the orchestra was packing up its instruments", next: "Nobody remembered to turn the music down before the morning came")),
        ("merged", CardContent(title: "Lantern Road", current: "Hey now / Hold on / Light it up", next: "One more time")),
        ("german", CardContent(title: "Straßenlaternen", current: "Donaudampfschifffahrtsgesellschaft über Grüße", next: "Überraschungsfeuerwerk")),
        ("cjk", CardContent(title: "提灯の道", current: "提灯が静かな道のそばで光っている夜にあなたを待つ", next: "紙の月が門のそばで待っている")),
        ("pause", CardContent(title: "Lantern Road", current: CardContent.pause, next: "A paper moon is waiting")),
        ("last", CardContent(title: "Lantern Road", current: "The last lantern goes out", next: "")),
        ("paused", CardContent(title: "Lantern Road", current: "A paper moon is waiting", next: "And every window hums", status: "Paused")),
        ("endless", CardContent(title: "Lantern Road", current: String(repeating: "X", count: 400), next: String(repeating: "La ", count: 200))),
    ]

    @MainActor private func render(_ name: String, _ view: some View, size: CGSize) throws -> UIImage {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height)); renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, name)
        XCTAssertEqual(image.size, size, name)
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        return image
    }
    @MainActor private func card(_ content: CardContent, _ preset: LyricPreset, _ surface: Surface, _ mode: WidgetRenderingMode = .fullColor, textSize: Double = 26) -> some View {
        var settings = Settings(); settings.preset = preset; settings.textSize = textSize
        return LyricCard(content: content, settings: settings, onWallpaper: surface == .carPlay) { RefreshIcon() }
            .padding(12)
            .background {
                switch surface {
                // A bright, busy wallpaper is the hardest case for white text.
                case .carPlay: LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                case .light: Color.white
                case .dark: Color.black
                }
            }
            .environment(\.colorScheme, surface == .light ? .light : .dark).environment(\.widgetRenderingMode, mode)
    }
    /// Everything on one page per preset, so a person can review all of it at a glance.
    @MainActor func testContactSheets() throws {
        for preset in LyricPreset.allCases {
            let sheet = VStack(spacing: 8) {
                ForEach(Surface.allCases, id: \.self) { surface in
                    HStack(spacing: 8) {
                        ForEach(Self.songs, id: \.0) { song in self.card(song.1, preset, surface).frame(width: 170, height: 170).clipShape(.rect(cornerRadius: 24)) }
                    }
                }
            }.padding(8).background(Color.gray)
            _ = try render("sheet-songs-\(preset.rawValue)", sheet, size: CGSize(width: 10 * 178 + 8, height: 3 * 178 + 8))
        }
        let states = DisplayStatus.allCases.map { status -> (String, CardContent) in
            var song = SongSnapshot(track: Track(id: "x", title: "Lantern Road", artists: [], album: "", duration: 100), status: status)
            if [.synced, .paused, .offline].contains(status) { song.lines = [.init(time: 0, text: "A paper moon is waiting"), .init(time: 9, text: "By the garden gate")] }
            return (status.rawValue, song.card(lines: song.lines.isEmpty ? nil : 0...0))
        }
        let columns = 5
        let sheet = VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(states.dropFirst(row * columns).prefix(columns), id: \.0) { state in self.card(state.1, .medium, .carPlay).frame(width: 170, height: 170).clipShape(.rect(cornerRadius: 24)) }
                }
            }
        }.padding(8).background(Color.gray)
        _ = try render("sheet-states", sheet, size: CGSize(width: CGFloat(columns) * 178 + 8, height: 3 * 178 + 8))
    }
    @MainActor func testEveryPresetStateAndRenderingMode() throws {
        for preset in LyricPreset.allCases {
            for surface in Surface.allCases {
                for (modeName, mode) in [("full", WidgetRenderingMode.fullColor), ("accented", .accented), ("vibrant", .vibrant)] {
                    for status in DisplayStatus.allCases {
                        let content = SongSnapshot(status: status).card(lines: nil)
                        let renderer = ImageRenderer(content: card(content, preset, surface, mode).frame(width: 170, height: 170))
                        let image = try XCTUnwrap(renderer.uiImage)
                        XCTAssertTrue(try hasContent(image), "\(preset) \(surface) \(modeName) \(status) is blank")
                    }
                }
            }
        }
    }
    @MainActor func testLiveActivitySizes() throws {
        for (name, size) in [("dashboard", CGSize(width: 240, height: 100)), ("dashboard-small", CGSize(width: 180, height: 80)), ("lock-screen", CGSize(width: 372, height: 154)), ("island", CGSize(width: 340, height: 96))] {
            let sheet = VStack(spacing: 8) {
                ForEach(LyricPreset.allCases, id: \.self) { preset in
                    HStack(spacing: 8) {
                        ForEach([1, 2, 8], id: \.self) { index in
                            LyricCard(content: Self.songs[index].1, settings: { var s = Settings(); s.preset = preset; return s }(), onWallpaper: false)
                                .padding(10).frame(width: size.width, height: size.height).background(Color.black)
                        }
                    }
                }
            }.padding(8).background(Color.gray).environment(\.colorScheme, .dark)
            _ = try render("activity-\(name)", sheet, size: CGSize(width: 3 * (size.width + 8) + 8, height: 3 * (size.height + 8) + 8))
        }
    }
    @MainActor func testCardsFitEverySizeAndTextSize() {
        for size in [CGSize(width: 146, height: 146), CGSize(width: 131, height: 131), CGSize(width: 134, height: 134), CGSize(width: 220, height: 80), CGSize(width: 160, height: 60), CGSize(width: 344, height: 126)] {
            for preset in LyricPreset.allCases {
                for textSize in [18.0, 26, 34] {
                    for (name, content) in Self.songs {
                        var settings = Settings(); settings.preset = preset; settings.textSize = textSize
                        let layout = LyricCard<RefreshIcon>.Layout(LyricCard(content: content, settings: settings, onWallpaper: true) { RefreshIcon() }, size: size)
                        let parts = [layout.header, layout.main, layout.next].compactMap { $0 }
                        let height = parts.map(\.height).reduce(0, +) + CGFloat(parts.count - 1) * 5
                        XCTAssertLessThanOrEqual(height, size.height + 1, "\(name) \(preset) \(textSize) \(size)")
                        XCTAssertGreaterThanOrEqual(layout.main.size, 14, "Too small to read while driving")
                        XCTAssertGreaterThanOrEqual(layout.main.size, (layout.next?.size ?? 0) + 2, "The current line must dominate: \(name) \(preset) \(textSize) \(size)")
                        if preset == .big { XCTAssertNil(layout.next) }
                    }
                }
            }
        }
    }
    @MainActor func testTypicalLinesStayLarge() {
        // A line of average length has to be readable at arm's length: that needs at least 18 points here.
        let layout = LyricCard<RefreshIcon>.Layout(LyricCard(content: Self.songs[1].1, settings: Settings(), onWallpaper: true) { RefreshIcon() }, size: CGSize(width: 146, height: 146))
        XCTAssertGreaterThanOrEqual(layout.main.size, 18); XCTAssertEqual(layout.main.text, Self.songs[1].1.current); XCTAssertNotNil(layout.next)
    }
    /// On a low Dashboard card the title and the next line used to push most of the current line out.
    @MainActor func testCurrentLineWinsOnTightCards() {
        func layout(_ index: Int, _ preset: LyricPreset, _ size: CGSize) -> LyricCard<EmptyView>.Layout {
            var settings = Settings(); settings.preset = preset
            return .init(LyricCard(content: Self.songs[index].1, settings: settings, onWallpaper: false), size: size)
        }
        for preset in LyricPreset.allCases {
            for size in [CGSize(width: 160, height: 60), CGSize(width: 220, height: 80), CGSize(width: 340, height: 96), CGSize(width: 146, height: 146)] {
                for index in [0, 1, 3, 6, 7, 8] {
                    XCTAssertEqual(layout(index, preset, size).main.text, Self.songs[index].1.current, "\(preset) \(size)")
                }
            }
            // A very long line is still complete on the widget; only there the next line gives way.
            XCTAssertEqual(layout(2, preset, CGSize(width: 146, height: 146)).main.text, Self.songs[2].1.current)
            // A word wider than the card breaks, but nothing after it gets lost.
            XCTAssertEqual(layout(4, preset, CGSize(width: 146, height: 146)).main.text, Self.songs[4].1.current)
        }
        XCTAssertNotNil(layout(8, .medium, CGSize(width: 160, height: 60)).header, "\"Paused\" is worth more than the next line")
        XCTAssertNotNil(layout(1, .medium, CGSize(width: 340, height: 96)).next)
    }
    func testFitterKeepsWordsWhole() {
        let options = TextFitter.options(from: 26, to: 14, manyRows: 4)
        XCTAssertEqual(options.first, .init(size: 26, rows: 2)); XCTAssertEqual(options.last, .init(size: 14, rows: 4))
        var random = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            let words = (0..<Int.random(in: 1...40, using: &random)).map { _ in String(repeating: "w", count: Int.random(in: 1...9, using: &random)) }
            let text = words.joined(separator: " ")
            let fit = TextFitter.fit(text, width: 140, height: 90, weight: .bold, options: options)
            XCTAssertLessThanOrEqual(fit.height, 91)
            let shown = fit.text.replacingOccurrences(of: "…", with: "").split(separator: " ").map(String.init)
            XCTAssertEqual(shown, Array(words.prefix(shown.count)), "Only whole words, in order"); XCTAssertFalse(shown.isEmpty)
            XCTAssertEqual(shown.count == words.count, !fit.text.hasSuffix("…"))
        }
        let word = TextFitter.fit(String(repeating: "W", count: 300), width: 140, height: 90, weight: .bold, options: options)
        XCTAssertTrue(word.text.hasSuffix("…")); XCTAssertGreaterThan(word.text.count, 5)
        XCTAssertFalse(TextFitter.fit("", width: 140, height: 90, weight: .bold, options: options).text.contains("…"))
        XCTAssertEqual(TextFitter.fit("Long", width: 1, height: 1, weight: .bold, options: options).text, "…")
    }
    /// True if the picture has more than its background gradient: neighbouring pixels that differ strongly.
    private func hasContent(_ image: UIImage) throws -> Bool {
        let source = try XCTUnwrap(image.cgImage), width = source.width, height = source.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        var edges = 0
        // The refresh icon in the top right corner does not count.
        for y in (height / 4)..<height { for x in 1..<width where abs(Int(pixels[y * width + x]) - Int(pixels[y * width + x - 1])) > 40 { edges += 1 } }
        return edges > 40
    }
}
