import ActivityKit
import Foundation

struct LyricsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var original: String
        var translation: String?
        var nextOriginal: String?
        var isPlaying: Bool
    }

    var trackTitle: String
    var artist: String
}
