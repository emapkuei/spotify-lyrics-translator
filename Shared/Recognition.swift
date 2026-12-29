import Foundation

/// A song identified by music recognition (ShazamKit in-app, or the iOS
/// Shortcuts "Recognize Music" action via the URL scheme fallback).
struct RecognizedSong: Equatable {
    var title: String
    var artist: String
    /// Playback position (seconds into the track) at recognition time,
    /// when the recognizer provides one. nil for the Shortcuts fallback
    /// unless the caller passes an `offset` parameter.
    var offset: TimeInterval?
    var artworkURL: String?

    /// Trims whitespace; returns nil when there is no usable title.
    static func make(title: String?,
                     artist: String?,
                     offset: TimeInterval? = nil,
                     artworkURL: String? = nil) -> RecognizedSong? {
        // Shortcuts may percent-encode twice (once for the variable,
        // once for the clipboard link), leaving "%E3%82%AB…" in the
        // fields. Decode until stable so display and search see the
        // real title/artist.
        func decoded(_ text: String?) -> String {
            var value = (text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for _ in 0..<3 {
                guard value.contains("%"),
                      let next = value.removingPercentEncoding,
                      next != value else { break }
                value = next.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return value
        }
        let cleanTitle = decoded(title)
        guard !cleanTitle.isEmpty else { return nil }
        let cleanArtist = decoded(artist)
        var cleanOffset: TimeInterval?
        if let offset, offset.isFinite, offset >= 0 {
            cleanOffset = offset
        }
        let cleanArtwork = artworkURL?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return RecognizedSong(
            title: cleanTitle,
            artist: cleanArtist,
            offset: cleanOffset,
            artworkURL: (cleanArtwork?.isEmpty == false) ? cleanArtwork : nil)
    }
}

/// Parses the free fallback deep link used by iOS Shortcuts:
///
///     lyricstranslator://recognize?title=...&artist=...&offset=83.5
///
/// `offset` (seconds into the track when recognized) is optional; without
/// it sync starts at 0. The existing Spotify callback
/// (`lyricstranslator://callback`) is deliberately not matched here.
enum RecognitionURLParser {
    static func parse(_ url: URL) -> RecognizedSong? {
        guard url.scheme?.lowercased() == "lyricstranslator",
              url.host?.lowercased() == "recognize"
                || url.path.lowercased().contains("recognize")
        else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name.lowercased() == name })?.value
        }
        let offsetText = value("offset") ?? value("progress")
        let offset = offsetText.flatMap { Double($0) }
        // Path form: lyricstranslator://recognize/<title>/<artist>
        let segments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let pathTitle = segments.count > 0 ? segments[0].removingPercentEncoding : nil
        let pathArtist = segments.count > 1 ? segments[1].removingPercentEncoding : nil
        return RecognizedSong.make(
            title: value("title") ?? pathTitle,
            artist: value("artist") ?? pathArtist,
            offset: offset)
    }
}

enum RecognitionOffset {
    /// Position to start the sync clock at, correcting for the time spent
    /// searching/selecting lyrics after recognition.
    ///
    /// - `predictedCurrentMatchOffset` (ShazamKit) already estimates the
    ///   position at the moment it is read, so only the elapsed time since
    ///   that reading is added. The same applies to a plain `matchOffset`
    ///   read at receipt time and to a Shortcuts `offset` parameter.
    /// - Result is clamped to [0, duration] when duration is known.
    static func corrected(baseOffset: TimeInterval?,
                          elapsedSinceRecognition: TimeInterval,
                          duration: TimeInterval = 0) -> TimeInterval {
        var value = (baseOffset ?? 0) + max(0, elapsedSinceRecognition)
        if !value.isFinite { value = 0 }
        value = max(0, value)
        if duration > 0 { value = min(value, duration) }
        return value
    }
}

/// One LRCLIB search result. Lives in Shared so the ranking logic below is
/// unit-testable without the app target.
struct LyricsCandidate: Identifiable, Equatable {
    var id: String
    var trackName: String
    var artistName: String
    var albumName: String
    var duration: TimeInterval
    var instrumental: Bool
    var plainLyrics: String?
    var syncedLines: [LyricLine]

    var hasSyncedLyrics: Bool { !syncedLines.isEmpty }
}

/// Pure ranking for auto-selecting the best lyrics version after
/// recognition: synced lyrics first, then title/artist match, then
/// closest duration. Instrumental entries are penalized.
enum CandidateRanking {
    static func score(_ candidate: LyricsCandidate,
                      title: String,
                      artist: String,
                      duration: TimeInterval) -> Double {
        var value = 0.0
        if candidate.hasSyncedLyrics { value += 100 }
        if candidate.instrumental { value -= 50 }
        value += matchScore(candidate.trackName, title) * 20
        if !artist.trimmingCharacters(in: .whitespaces).isEmpty {
            value += matchScore(candidate.artistName, artist) * 20
        }
        if duration > 0, candidate.duration > 0 {
            value -= min(40, abs(candidate.duration - duration))
        }
        return value
    }

    static func best(in candidates: [LyricsCandidate],
                     title: String,
                     artist: String,
                     duration: TimeInterval = 0) -> LyricsCandidate? {
        candidates.max {
            score($0, title: title, artist: artist, duration: duration)
                < score($1, title: title, artist: artist, duration: duration)
        }
    }

    static func sorted(_ candidates: [LyricsCandidate],
                       title: String,
                       artist: String,
                       duration: TimeInterval = 0) -> [LyricsCandidate] {
        candidates.sorted {
            score($0, title: title, artist: artist, duration: duration)
                > score($1, title: title, artist: artist, duration: duration)
        }
    }

    /// 1 for an exact (case/space-insensitive) match, 0.5 when one side
    /// contains the other (e.g. "Song" vs "Song - Single"), else 0.
    static func matchScore(_ lhs: String, _ rhs: String) -> Double {
        let a = normalize(lhs)
        let b = normalize(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        if a.contains(b) || b.contains(a) { return 0.5 }
        return 0
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
