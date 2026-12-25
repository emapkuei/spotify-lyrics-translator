import Combine
import Foundation

enum SourceLanguageOverride: String, CaseIterable, Identifiable {
    case auto = "自動偵測"
    case english = "英文"
    case japanese = "日文"
    case korean = "韓文"

    var id: String { rawValue }

    /// BCP-47 code forced for every line, or nil for auto-detection.
    var forcedCode: String? {
        switch self {
        case .auto: return nil
        case .english: return "en"
        case .japanese: return "ja"
        case .korean: return "ko"
        }
    }
}

enum AppMode: String, CaseIterable, Identifiable {
    /// Default. No Spotify Premium and no Developer App needed: the user
    /// searches for the song and starts a local sync clock by hand.
    case manual = "手動同步（免費）"
    /// Advanced option. Reads Spotify playback via the Web API; requires a
    /// Developer App whose owner has Premium (or being on its allowlist).
    case automatic = "Spotify 自動（進階）"

    var id: String { rawValue }
}

/// User settings. The Spotify Client ID is not a secret (PKCE flow), so it is
/// kept in UserDefaults; tokens live in the Keychain instead.
final class AppSettings: ObservableObject {
    @Published var mode: AppMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "appMode") }
    }
    @Published var spotifyClientID: String {
        didSet { UserDefaults.standard.set(spotifyClientID, forKey: "spotifyClientID") }
    }
    @Published var sourceLanguageOverride: SourceLanguageOverride {
        didSet {
            UserDefaults.standard.set(sourceLanguageOverride.rawValue,
                                      forKey: "sourceLanguageOverride")
        }
    }
    /// Keeps the app polling in the background with a silent audio session.
    /// Off by default; see README for the trade-offs.
    @Published var backgroundKeepAlive: Bool {
        didSet { UserDefaults.standard.set(backgroundKeepAlive, forKey: "backgroundKeepAlive") }
    }
    @Published var liveActivityEnabled: Bool {
        didSet { UserDefaults.standard.set(liveActivityEnabled, forKey: "liveActivityEnabled") }
    }

    /// Must exactly match a Redirect URI registered in the Spotify dashboard.
    var redirectURI: String {
        Bundle.main.object(forInfoDictionaryKey: "SpotifyRedirectURI") as? String
            ?? "lyricstranslator://callback"
    }

    init() {
        mode = AppMode(rawValue: UserDefaults.standard.string(forKey: "appMode") ?? "")
            ?? .manual
        spotifyClientID = UserDefaults.standard.string(forKey: "spotifyClientID") ?? ""
        sourceLanguageOverride = SourceLanguageOverride(
            rawValue: UserDefaults.standard.string(forKey: "sourceLanguageOverride") ?? ""
        ) ?? .auto
        backgroundKeepAlive = UserDefaults.standard.bool(forKey: "backgroundKeepAlive")
        liveActivityEnabled = UserDefaults.standard.object(forKey: "liveActivityEnabled") as? Bool ?? true
    }
}
