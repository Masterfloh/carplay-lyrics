import XCTest
import SwiftUI
import WidgetKit
@testable import LyricsCore

final class RenderingTests: XCTestCase {
    @MainActor func testEveryPresetStateAndAppearance() throws {
        for preset in LyricPreset.allCases {
            for dark in [false, true] {
                for (modeName, mode) in [("full", WidgetRenderingMode.fullColor), ("accented", .accented), ("vibrant", .vibrant)] {
                    for status in DisplayStatus.allCases {
                        var settings = Settings(); settings.preset = preset
                        let card = LyricCard(title: "Lantern Road", current: status == .synced ? "A lantern glows beside the quiet road" : "",
                                             next: status == .synced ? "The paper moon is waiting by the gate" : "", status: status.message, settings: settings)
                            .padding(12).frame(width: 170, height: 170)
                            .background(dark ? Color.black : Color.white)
                            .environment(\.colorScheme, dark ? .dark : .light)
                            .environment(\.widgetRenderingMode, mode)
                        let renderer = ImageRenderer(content: card); renderer.scale = 2
                        let image = try XCTUnwrap(renderer.uiImage)
                        XCTAssertEqual(image.size.width, 170)
                        XCTAssertGreaterThan(try XCTUnwrap(image.pngData()).count, 500)
                        let attachment = XCTAttachment(image: image)
                        attachment.name = "widget-\(preset)-\(dark ? "dark" : "light")-\(modeName)-\(status)"
                        attachment.lifetime = .keepAlways; add(attachment)
                    }
                }
            }
        }
    }
    @MainActor func testLongUnicodeAndActivitySizes() throws {
        for size in [CGSize(width: 170, height: 170), CGSize(width: 360, height: 150)] {
            for text in ["", "Glow", String(repeating: "Lanterns guide the winding road. ", count: 20), "Grüße 世界 🌙", String(repeating: "X", count: 500)] {
                let renderer = ImageRenderer(content: LyricCard(title: "An invented long title", current: text, next: text, status: "Demo", settings: Settings()).padding(12).frame(width: size.width, height: size.height).background(Color.black).environment(\.colorScheme, .dark))
                let image = try XCTUnwrap(renderer.uiImage)
                let attachment = XCTAttachment(image: image); attachment.name = "long-\(Int(size.width))-\(text.count)"; attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }
}
