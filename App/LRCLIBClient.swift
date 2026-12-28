import Foundation

struct LyricsResult {
    var syncedLines: [LyricLine]
    var plainLyrics: String?
    var instrumental: Bool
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
        if !candidates.isEmpty {
            return CandidateRanking.sorted(candidates, title: title,
                                           artist: artist, duration: duration)
        }
        // Fallback: recognition (Shazam) often returns a romanized title
        // (e.g. "Eine Kleine") while LRCLIB stores the original title
        // (アイネクライネ). Resolve the original track name via the public
        // iTunes Search API, then search LRCLIB again with it.
        if let resolved = await Self.resolveOriginalTitle(title: title, artist: artist),
           resolved.title != title {
            return try await searchCandidates(title: resolved.title,
                                              artist: resolved.artist,
                                              album: album, duration: duration)
        }
        throw LRCLIBError.notFound
    }

    private struct ITunesResponse: Decodable {
        struct Item: Decodable {
            var trackName: String?
            var artistName: String?
        }
        var results: [Item]
    }

    private static func resolveOriginalTitle(title: String, artist: String)
        async -> (title: String, artist: String)? {
        for country in ["JP", "TW", "US"] {
            var components = URLComponents(string: "https://itunes.apple.com/search")!
            components.queryItems = [
                URLQueryItem(name: "term", value: "\(title) \(artist)"),
                URLQueryItem(name: "country", value: country),
                URLQueryItem(name: "media", value: "music"),
                URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "limit", value: "5")
            ]
            guard let url = components.url,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let decoded = try? JSONDecoder().decode(ITunesResponse.self, from: data)
            else { continue }
            if let hit = decoded.results.first(where: {
                ($0.trackName?.isEmpty == false)
            }), let name = hit.trackName {
                return (name, hit.artistName ?? artist)
            }
        }
        return nil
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
        request.setValue("LyricsTranslator/0.2 (personal prototype)",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LRCLIBError.http(-1) }
        if http.statusCode == 404 { throw LRCLIBError.notFound }
        guard http.statusCode == 200 else { throw LRCLIBError.http(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
