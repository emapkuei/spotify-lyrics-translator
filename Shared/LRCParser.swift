import Foundation

/// Parser for LRC synced lyrics as returned by LRCLIB.
/// Handles multiple timestamps per line, [offset:] tags and
/// centisecond / millisecond fractions.
enum LRCParser {
    static func parse(_ text: String) -> [LyricLine] {
        var offset: TimeInterval = 0
        var result: [LyricLine] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.lowercased().hasPrefix("[offset:") {
                let value = line
                    .replacingOccurrences(of: "[offset:", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "]", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if let ms = Double(value) { offset = ms / 1000.0 }
                continue
            }

            var rest = Substring(line)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["),
                  let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                guard let time = parseTimestamp(tag) else { break }
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }

            let lyric = rest.trimmingCharacters(in: .whitespaces)
            for time in times {
                result.append(LyricLine(time: max(0, time + offset), original: lyric))
            }
        }

        result.sort { $0.time < $1.time }
        // Drop exact duplicates (same time + same text).
        var deduped: [LyricLine] = []
        for line in result {
            if let last = deduped.last, last.time == line.time, last.original == line.original {
                continue
            }
            deduped.append(line)
        }
        return deduped
    }

    /// "mm:ss", "mm:ss.xx" or "mm:ss.xxx" -> seconds.
    static func parseTimestamp(_ tag: String) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0, seconds < 60 else {
            return nil
        }
        return minutes * 60 + seconds
    }
}
