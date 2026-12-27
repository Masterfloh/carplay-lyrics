import ActivityKit
import LyricsCore

struct LyricsActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var current: String
        var next: String
        var status: String
        var preset: LyricPreset
        var textSize: Double
        var settings: Settings {
            var value = Settings(); value.preset = preset; value.textSize = textSize; return value
        }
    }
    var session: String
}
