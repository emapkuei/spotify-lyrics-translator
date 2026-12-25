import Foundation

/// Extracts a Spotify track link from pasted text (which may be a bare URL,
/// a `spotify:track:` URI, a `spotify.link` short link, or share text that
/// contains the link among other words).
///
/// Only the public link is parsed. Resolving it to a title uses Spotify's
/// public oEmbed endpoint (no login, no token); see SpotifyOEmbedClient.
enum SpotifyLinkParser {
    struct ParsedLink: Equatable {
        /// Canonical URL to hand to the oEmbed endpoint.
        var canonicalURL: String
        /// Track ID when it can be read from the link itself.
        var trackID: String?
    }

    static func parse(_ text: String) -> ParsedLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // spotify:track:<id>
        if let match = firstMatch(in: trimmed,
                                  pattern: #"spotify:track:([A-Za-z0-9]{10,})"#) {
            return ParsedLink(canonicalURL: "https://open.spotify.com/track/\(match)",
                              trackID: match)
        }

        // https://open.spotify.com/track/<id> and localized variants such as
        // https://open.spotify.com/intl-ja/track/<id>
        if let match = firstMatch(
            in: trimmed,
            pattern: #"https?://open\.spotify\.com/(?:intl-[A-Za-z-]+/)?track/([A-Za-z0-9]{10,})"#) {
            return ParsedLink(canonicalURL: "https://open.spotify.com/track/\(match)",
                              trackID: match)
        }

        // https://spotify.link/<code> short links: the track ID is not in the
        // link, but oEmbed accepts the short link itself.
        if let match = firstMatch(in: trimmed,
                                  pattern: #"(https?://spotify\.link/[A-Za-z0-9]+)"#) {
            return ParsedLink(canonicalURL: match, trackID: nil)
        }

        return nil
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let capture = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[capture])
    }
}
