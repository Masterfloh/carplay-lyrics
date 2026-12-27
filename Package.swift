// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CarPlayLyrics",
    platforms: [.iOS("26.0"), .macOS(.v14)],
    products: [.library(name: "LyricsCore", targets: ["LyricsCore"])],
    targets: [
        .target(name: "LyricsCore", path: "Sources/LyricsCore"),
        .testTarget(name: "LyricsCoreTests", dependencies: ["LyricsCore"], path: "Tests/LyricsCoreTests")
    ],
    swiftLanguageModes: [.v6]
)
