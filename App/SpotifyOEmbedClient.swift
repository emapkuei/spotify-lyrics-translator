import Foundation

/// Resolves a pasted Spotify track link to basic public metadata via
/// Spotify's public oEmbed endpoint:
///   GET https://open.spotify.com/oembed?url=<url-encoded track URL>
///
/// Verified against Spotify's developer documentation: this endpoint needs
/// no login, no OAuth token and no Developer App. The documented response
/// contains the item `title` and a `thumbnail_url` — notably it does NOT
/// include the artist name, so the app fills in the title/artwork and lets
/// the user confirm the artist from LRCLIB search candidates.
struct SpotifyOEmbedClient {
    struct Result {
        var title: String
        var thumbnailURL: String?
    }

    enum OEmbedError: LocalizedError {
        case invalidLink
        case http(Int)
        case missingTitle

        var errorDescription: String? {
            switch self {
            case .invalidLink:
                return "看不懂這個連結，請貼上 Spotify 歌曲連結，或直接手動輸入歌名和歌手。"
            case .http(let code):
                return "解析連結失敗（\(code)），請改用手動輸入歌名和歌手。"
            case .missingTitle:
                return "連結裡沒有歌名資訊，請改用手動輸入歌名和歌手。"
            }
        }
    }

    private struct Response: Decodable {
        var title: String?
        var thumbnailURL: String?

        enum CodingKeys: String, CodingKey {
            case title
            case thumbnailURL = "thumbnail_url"
        }
    }

    func resolve(linkText: String) async throws -> Result {
        guard let parsed = SpotifyLinkParser.parse(linkText) else {
            throw OEmbedError.invalidLink
        }
        var components = URLComponents(string: "https://open.spotify.com/oembed")!
        components.queryItems = [URLQueryItem(name: "url", value: parsed.canonicalURL)]
        guard let url = components.url else { throw OEmbedError.invalidLink }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OEmbedError.http(-1)
        }
        guard http.statusCode == 200 else { throw OEmbedError.http(http.statusCode) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let title = decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { throw OEmbedError.missingTitle }
        return Result(title: title, thumbnailURL: decoded.thumbnailURL)
    }
}
