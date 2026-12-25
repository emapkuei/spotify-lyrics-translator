import Foundation

struct LyricsResult {
    var syncedLines: [LyricLine]
    var plainLyrics: String?
    var instrumental: Bool
}

/// One LRCLIB search result the user can pick from in manual mode.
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

enum LRCLIBError: LocalizedError {
    case notFound
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .notFound: return "LRCLIB 找不到這首歌的歌詞。可以改歌名／歌手再搜一次。"
        case .http(let code): return "LRCLIB 請求失敗（\(code)）。"
        }
    }
}

/// LRCLIB (https://lrclib.net) community lyrics database.
/// Personal prototype use only — see README about copyright / App Store limits.
/// Spotify's official Web API has no lyrics endpoint, and this app does not
/// use any undocumented Spotify lyrics API.
struct LRCLIBClient {
    private struct Record: Decodable {
        var id: Int?
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    /// Manual-mode search: returns candidates for the user to choose from,
    /// best matches first (synced lyrics, exact title/artist, close duration).
    func searchCandidates(title: String,
                          artist: String,
                          album: String,
                          duration: TimeInterval) async throws -> [LyricsCandidate] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        if artist.trimmingCharacters(in: .whitespaces).isEmpty {
            // Title-only search (e.g. after resolving a Spotify link, where
            // oEmbed gives the title but not the artist).
            components.queryItems = [URLQueryItem(name: "q", value: title)]
        } else {
            components.queryItems = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist)
            ]
            if !album.trimmingCharacters(in: .whitespaces).isEmpty {
                components.queryItems?.append(
                    URLQueryItem(name: "album_name", value: album))
            }
        }
        let records: [Record] = try await request(url: components.url!)
        let candidates = records.compactMap(Self.candidate(from:))
        guard !candidates.isEmpty else { throw LRCLIBError.notFound }
        return candidates.sorted { lhs, rhs in
            Self.score(lhs, title: title, artist: artist, duration: duration)
                > Self.score(rhs, title: title, artist: artist, duration: duration)
        }
    }

    func fetchLyrics(for track: TrackInfo) async throws -> LyricsResult {
        // 1) Exact signature lookup.
        if let record = try? await get(track: track),
           let result = Self.result(from: record) {
            return result
        }
        // 2) Search fallback, preferring synced lyrics with a close duration.
        let candidates = try await searchCandidates(
            title: track.title, artist: track.artist,
            album: track.album, duration: track.duration)
        guard let best = candidates.first else { throw LRCLIBError.notFound }
        return LyricsResult(syncedLines: best.syncedLines,
                            plainLyrics: best.plainLyrics,
                            instrumental: best.instrumental)
    }

    private static func score(_ candidate: LyricsCandidate,
                              title: String,
                              artist: String,
                              duration: TimeInterval) -> Double {
        var value = 0.0
        if candidate.hasSyncedLyrics { value += 100 }
        if candidate.instrumental { value -= 50 }
        if candidate.trackName.caseInsensitiveCompare(title) == .orderedSame { value += 20 }
        if !artist.isEmpty,
           candidate.artistName.caseInsensitiveCompare(artist) == .orderedSame { value += 20 }
        if duration > 0, candidate.duration > 0 {
            value -= min(40, abs(candidate.duration - duration))
        }
        return value
    }

    private static func candidate(from record: Record) -> LyricsCandidate? {
        let lines = record.syncedLyrics.map(LRCParser.parse) ?? []
        let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPlain = !(plain ?? "").isEmpty
        guard record.instrumental == true || !lines.isEmpty || hasPlain else { return nil }
        let title = record.trackName ?? ""
        let artist = record.artistName ?? ""
        return LyricsCandidate(
            id: record.id.map(String.init) ?? "\(title)-\(artist)-\(record.duration ?? 0)",
            trackName: title,
            artistName: artist,
            albumName: record.albumName ?? "",
            duration: record.duration ?? 0,
            instrumental: record.instrumental == true,
            plainLyrics: hasPlain ? plain : nil,
            syncedLines: lines)
    }

    private static func result(from record: Record) -> LyricsResult? {
        guard let candidate = candidate(from: record) else { return nil }
        return LyricsResult(syncedLines: candidate.syncedLines,
                            plainLyrics: candidate.plainLyrics,
                            instrumental: candidate.instrumental)
    }

    private func get(track: TrackInfo) async throws -> Record {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "album_name", value: track.album),
            URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))
        ]
        return try await request(url: components.url!)
    }

    private func request<T: Decodable>(url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.setValue("LyricsTranslator/0.1 (personal prototype)",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LRCLIBError.http(-1) }
        if http.statusCode == 404 { throw LRCLIBError.notFound }
        guard http.statusCode == 200 else { throw LRCLIBError.http(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
