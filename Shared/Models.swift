import Foundation

/// One timed lyric line. `translation` is Traditional Chinese, or nil when the
/// original is already Chinese / translation is unavailable.
struct LyricLine: Codable, Equatable, Identifiable {
    var time: TimeInterval
    var original: String
    var translation: String?

    var id: String { "\(time)-\(original)" }
}

struct TrackInfo: Codable, Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: String? = nil
}

/// Everything the widget / Live Activity needs, shared through the App Group.
/// The full timed line list is included so the widget can pre-schedule a
/// timeline entry per line and keep advancing even while the app is suspended.
struct LyricSnapshot: Codable, Equatable {
    var track: TrackInfo?
    var isPlaying: Bool
    /// Playback position (seconds into the track) at `anchorDate`.
    var anchorProgress: TimeInterval
    var anchorDate: Date
    var lines: [LyricLine]
    var statusMessage: String?
    var updatedAt: Date

    static let empty = LyricSnapshot(
        track: nil, isPlaying: false, anchorProgress: 0,
        anchorDate: Date(), lines: [], statusMessage: "手動同步：在 App 搜尋歌曲並按「開始同步」",
        updatedAt: Date()
    )

    func progress(at date: Date) -> TimeInterval {
        guard isPlaying else { return anchorProgress }
        let elapsed = date.timeIntervalSince(anchorDate)
        let value = anchorProgress + max(0, elapsed)
        if let duration = track?.duration, duration > 0 {
            return min(value, duration)
        }
        return value
    }

    /// Index of the line being sung at `date`, or nil before the first line.
    func currentLineIndex(at date: Date) -> Int? {
        LyricSync.lineIndex(in: lines, at: progress(at: date))
    }

    /// Wall-clock date at which a line starts, assuming playback continues.
    func date(forLineAt index: Int) -> Date? {
        guard isPlaying, lines.indices.contains(index) else { return nil }
        let delta = lines[index].time - anchorProgress
        return anchorDate.addingTimeInterval(delta)
    }
}

enum LyricSync {
    /// Last line whose timestamp is <= progress. Binary search.
    static func lineIndex(in lines: [LyricLine], at progress: TimeInterval) -> Int? {
        guard !lines.isEmpty, progress >= lines[0].time else { return nil }
        var low = 0
        var high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= progress {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}
