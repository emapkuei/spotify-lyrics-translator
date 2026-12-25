import Combine
import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum SpotifyError: LocalizedError {
    case missingClientID
    case notAuthorized
    case authorizationFailed(String)
    case http(Int, String)
    case rateLimited(retryAfter: TimeInterval)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "尚未填入 Spotify Client ID，請到設定頁填入你自己的 Client ID。"
        case .notAuthorized:
            return "尚未登入 Spotify，或登入已過期，請重新登入。"
        case .authorizationFailed(let message):
            return "Spotify 登入失敗：\(message)"
        case .http(let code, let message):
            return "Spotify API 錯誤（\(code)）：\(message)"
        case .rateLimited(let retryAfter):
            return "Spotify 請求太頻繁，\(Int(retryAfter)) 秒後自動重試。"
        }
    }
}

struct PlaybackState {
    var track: TrackInfo?
    var isPlaying: Bool
    var progress: TimeInterval
    /// When `progress` was true (request midpoint approximation).
    var capturedAt: Date
}

/// Spotify Web API client using Authorization Code + PKCE.
/// No client secret is used or stored anywhere.
@MainActor
final class SpotifyClient: NSObject, ObservableObject {
    @Published private(set) var isAuthorized: Bool

    private let settings: AppSettings
    private var accessToken: String?
    private var accessTokenExpiry: Date = .distantPast
    private var authSession: ASWebAuthenticationSession?
    private var pendingVerifier: String?
    private var pendingState: String?

    private static let scopes = "user-read-currently-playing user-read-playback-state"

    init(settings: AppSettings) {
        self.settings = settings
        self.isAuthorized = KeychainStore.get("refreshToken") != nil
        super.init()
    }

    // MARK: - Authorization

    func authorize() async throws {
        let clientID = settings.spotifyClientID.trimmingCharacters(in: .whitespaces)
        guard !clientID.isEmpty else { throw SpotifyError.missingClientID }

        let verifier = Self.makeCodeVerifier()
        let state = UUID().uuidString
        pendingVerifier = verifier
        pendingState = state

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: settings.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(for: verifier))
        ]
        guard let url = components.url else {
            throw SpotifyError.authorizationFailed("無法建立登入網址")
        }
        let callbackScheme = URL(string: settings.redirectURI)?.scheme ?? "lyricstranslator"

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            func resumeOnce(_ result: Result<URL, Error>) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                if let callbackURL {
                    resumeOnce(.success(callbackURL))
                } else {
                    resumeOnce(.failure(SpotifyError.authorizationFailed(
                        error?.localizedDescription ?? "使用者取消登入")))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            if !session.start() {
                resumeOnce(.failure(SpotifyError.authorizationFailed("無法開啟登入頁面")))
            }
        }

        let query = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if let error = value("error") {
            throw SpotifyError.authorizationFailed(error)
        }
        guard value("state") == pendingState, let code = value("code") else {
            throw SpotifyError.authorizationFailed("回傳驗證失敗（state 不符或缺少 code）")
        }
        try await exchangeCode(code, verifier: verifier)
    }

    func signOut() {
        KeychainStore.set(nil, forKey: "refreshToken")
        accessToken = nil
        accessTokenExpiry = .distantPast
        isAuthorized = false
    }

    private func exchangeCode(_ code: String, verifier: String) async throws {
        let tokens = try await tokenRequest(parameters: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": settings.redirectURI,
            "client_id": settings.spotifyClientID.trimmingCharacters(in: .whitespaces),
            "code_verifier": verifier
        ])
        store(tokens)
    }

    private func refreshAccessToken() async throws {
        guard let refreshToken = KeychainStore.get("refreshToken") else {
            isAuthorized = false
            throw SpotifyError.notAuthorized
        }
        do {
            let tokens = try await tokenRequest(parameters: [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": settings.spotifyClientID.trimmingCharacters(in: .whitespaces)
            ])
            store(tokens)
        } catch {
            // Refresh tokens can expire / be revoked; force a fresh login.
            signOut()
            throw SpotifyError.notAuthorized
        }
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var expires_in: TimeInterval
        var refresh_token: String?
    }

    private func store(_ tokens: TokenResponse) {
        accessToken = tokens.access_token
        accessTokenExpiry = Date().addingTimeInterval(tokens.expires_in - 60)
        if let refresh = tokens.refresh_token {
            KeychainStore.set(refresh, forKey: "refreshToken")
        }
        isAuthorized = KeychainStore.get("refreshToken") != nil
    }

    private func tokenRequest(parameters: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = parameters
            .map { "\(Self.formEncode($0.key))=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyError.authorizationFailed("沒有收到回應")
        }
        guard http.statusCode == 200 else {
            throw SpotifyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func validAccessToken() async throws -> String {
        if let accessToken, Date() < accessTokenExpiry {
            return accessToken
        }
        try await refreshAccessToken()
        guard let accessToken else { throw SpotifyError.notAuthorized }
        return accessToken
    }

    // MARK: - Currently playing

    func currentlyPlaying() async throws -> PlaybackState {
        do {
            return try await fetchCurrentlyPlaying()
        } catch SpotifyError.http(401, _) {
            accessTokenExpiry = .distantPast
            return try await fetchCurrentlyPlaying()
        }
    }

    private struct CurrentlyPlayingResponse: Decodable {
        var progress_ms: Int?
        var is_playing: Bool
        var item: Item?

        struct Item: Decodable {
            var id: String?
            var name: String
            var duration_ms: Int?
            var artists: [Artist]?
            var album: Album?

            struct Artist: Decodable { var name: String }
            struct Album: Decodable {
                var name: String
                var images: [Image]
                struct Image: Decodable { var url: String }
            }
        }
    }

    private func fetchCurrentlyPlaying() async throws -> PlaybackState {
        let token = try await validAccessToken()
        var request = URLRequest(
            url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        let capturedAt = started.addingTimeInterval(Date().timeIntervalSince(started) / 2)

        guard let http = response as? HTTPURLResponse else {
            throw SpotifyError.http(-1, "沒有收到回應")
        }
        if http.statusCode == 204 {
            return PlaybackState(track: nil, isPlaying: false, progress: 0, capturedAt: capturedAt)
        }
        if http.statusCode == 429 {
            let retry = TimeInterval(http.value(forHTTPHeaderField: "Retry-After") ?? "5") ?? 5
            throw SpotifyError.rateLimited(retryAfter: retry)
        }
        guard http.statusCode == 200 else {
            throw SpotifyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        let decoded = try JSONDecoder().decode(CurrentlyPlayingResponse.self, from: data)
        var track: TrackInfo?
        if let item = decoded.item {
            track = TrackInfo(
                id: item.id ?? "\(item.name)-\(item.artists?.first?.name ?? "")",
                title: item.name,
                artist: (item.artists ?? []).map(\.name).joined(separator: ", "),
                album: item.album?.name ?? "",
                duration: TimeInterval(item.duration_ms ?? 0) / 1000,
                artworkURL: item.album?.images.first?.url
            )
        }
        return PlaybackState(
            track: track,
            isPlaying: decoded.is_playing,
            progress: TimeInterval(decoded.progress_ms ?? 0) / 1000,
            capturedAt: capturedAt
        )
    }

    // MARK: - PKCE helpers

    private static func makeCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

extension SpotifyClient: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
