import Combine
import Foundation
import UIKit
import WidgetKit

@MainActor
final class PlayerViewModel: ObservableObject {
    @Published private(set) var snapshot: LyricSnapshot = .empty
    @Published private(set) var now: Date = Date()
    @Published private(set) var statusMessage: String?
    @Published private(set) var plainLyrics: String?
    @Published private(set) var isLoadingLyrics = false
    @Published private(set) var isTranslating = false

    // MARK: Manual mode state (default; no Premium / Developer App needed)
    @Published var manualLink: String = ""
    @Published var manualTitle: String = ""
    @Published var manualArtist: String = ""
    @Published var manualAlbum: String = ""
    /// Optional track length, "3:45" or plain seconds.
    @Published var manualDurationText: String = ""
    @Published private(set) var manualCandidates: [LyricsCandidate] = []
    @Published private(set) var isSearchingManual = false
    @Published private(set) var manualClock = ManualSyncClock()
    @Published private(set) var isRecognizing = false
    @Published private(set) var recognitionStatus: String?
    @Published private(set) var hasManualTrack = false
    private var manualArtworkURL: String?
    private var manualSnapshot: LyricSnapshot?
    private var manualSearchTask: Task<Void, Never>?
    private var recognitionTask: Task<Void, Never>?
    private let recognizer = ShazamRecognizer()

    let settings: AppSettings
    let spotify: SpotifyClient
    let translator: AppleTranslationCoordinator

    private let lrclib = LRCLIBClient()
    private let oembed = SpotifyOEmbedClient()
    private let cache = TranslationCache()
    private let liveActivity = LiveActivityManager()
    private let keepAlive = BackgroundKeepAlive()

    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var currentTrackID: String?
    private var lastPublishedLineIndex: Int?
    private var nextPollAllowedAt: Date = .distantPast

    init(settings: AppSettings) {
        self.settings = settings
        self.spotify = SpotifyClient(settings: settings)
        self.translator = AppleTranslationCoordinator()
        if let saved = SharedStore.load() {
            snapshot = saved
        }
    }

    var currentLineIndex: Int? { snapshot.currentLineIndex(at: now) }
    var currentLine: LyricLine? {
        guard let index = currentLineIndex, snapshot.lines.indices.contains(index) else { return nil }
        return snapshot.lines[index]
    }
    var nextLine: LyricLine? {
        guard let index = currentLineIndex, snapshot.lines.indices.contains(index + 1) else { return nil }
        return snapshot.lines[index + 1]
    }
    var progress: TimeInterval { snapshot.progress(at: now) }

    func start() {
        keepAlive.setEnabled(settings.backgroundKeepAlive)
        guard pollTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                self.now = Date()
                self.finishManualTrackIfEnded()
                self.publishIfLineChanged()
            }
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollOnce()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func refreshSettings() {
        keepAlive.setEnabled(settings.backgroundKeepAlive)
        if !settings.liveActivityEnabled {
            liveActivity.end()
        }
        publish(forceWidgetReload: true)
    }

    func signIn() async {
        do {
            try await spotify.authorize()
            statusMessage = nil
            await pollOnce()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func signOut() {
        spotify.signOut()
        if settings.mode == .automatic {
            currentTrackID = nil
            snapshot = .empty
            plainLyrics = nil
            liveActivity.end()
            publish(forceWidgetReload: true)
        }
        statusMessage = "已登出 Spotify 自動模式。手動同步模式不受影響。"
    }

    func setMode(_ mode: AppMode) {
        settings.mode = mode
        if mode == .manual {
            if !hasManualTrack {
                snapshot = .empty
                snapshot.statusMessage = "手動同步：搜尋歌曲、選歌詞，在 Spotify 播放時按「開始同步」。"
                currentTrackID = nil
                plainLyrics = nil
                publish(forceWidgetReload: true)
            } else {
                if let manualSnapshot {
                    snapshot = manualSnapshot
                    currentTrackID = manualSnapshot.track?.id
                }
                syncSnapshotFromManualClock()
                publish(forceWidgetReload: true)
            }
            statusMessage = nil
        } else {
            statusMessage = spotify.isAuthorized
                ? nil
                : "自動模式需要 Spotify Developer App（擁有者需 Premium）或被加入 allowlist。沒有的話請切回手動同步。"
            Task { await pollOnce() }
        }
    }

    /// Re-run translation for the current track (e.g. after downloading a
    /// language pack or changing the source-language override).
    func retranslate() {
        guard let track = snapshot.track else { return }
        let lines = snapshot.lines.map {
            LyricLine(time: $0.time, original: $0.original, translation: nil)
        }
        snapshot.lines = lines
        lyricsTask?.cancel()
        lyricsTask = Task { await translate(lines: lines, for: track) }
    }


    // MARK: - Manual mode (default, free)

    /// Parse a pasted Spotify link via public oEmbed (no login/token),
    /// fill the title/artwork, then search LRCLIB so the user can confirm
    /// the artist from candidates (oEmbed does not return the artist).
    func resolveManualLink() {
        manualSearchTask?.cancel()
        manualSearchTask = Task {
            isSearchingManual = true
            defer { isSearchingManual = false }
            do {
                let resolved = try await oembed.resolve(linkText: manualLink)
                manualTitle = resolved.title
                manualArtworkURL = resolved.thumbnailURL
                statusMessage = "已解析歌名「\(resolved.title)」。oEmbed 不提供歌手，請從下面候選選正確版本，或補上歌手再搜。"
                await searchManualCandidates()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    func searchManual() {
        manualSearchTask?.cancel()
        manualSearchTask = Task {
            isSearchingManual = true
            defer { isSearchingManual = false }
            await searchManualCandidates()
        }
    }

    private func searchManualCandidates() async {
        let title = manualTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            statusMessage = "請先輸入歌名，或貼上 Spotify 歌曲連結按「解析連結」。"
            return
        }
        do {
            manualCandidates = try await lrclib.searchCandidates(
                title: title,
                artist: manualArtist.trimmingCharacters(in: .whitespacesAndNewlines),
                album: manualAlbum.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: Self.parseDuration(manualDurationText))
            statusMessage = manualCandidates.isEmpty
                ? "找不到候選歌詞，改一下歌名／歌手再試。"
                : "找到 \(manualCandidates.count) 個候選，請選正確的歌手／版本（優先選有「同步」標示的）。"
        } catch {
            manualCandidates = []
            statusMessage = error.localizedDescription
        }
    }

    func selectManualCandidate(_ candidate: LyricsCandidate,
                               autoStartAt: TimeInterval? = nil) {
        let track = TrackInfo(
            id: "manual-\(candidate.id)",
            title: candidate.trackName.isEmpty ? manualTitle : candidate.trackName,
            artist: candidate.artistName,
            album: candidate.albumName,
            duration: candidate.duration > 0
                ? candidate.duration
                : Self.parseDuration(manualDurationText),
            artworkURL: manualArtworkURL)
        currentTrackID = track.id
        hasManualTrack = true
        manualClock.reset(at: Date())
        if let autoStartAt, !candidate.syncedLines.isEmpty {
            // Recognition flow: jump to the recognized position and start
            // the clock immediately; snapshot/widget/Live Activity follow
            // through the usual publish path below.
            manualClock.seek(toLyricTime: autoStartAt, at: Date(),
                             duration: track.duration)
            manualClock.start(at: Date())
        }
        snapshot.track = track
        snapshot.lines = candidate.syncedLines
        plainLyrics = candidate.plainLyrics
        if candidate.instrumental {
            snapshot.statusMessage = "這首是純音樂，沒有歌詞。"
        } else if candidate.syncedLines.isEmpty {
            snapshot.statusMessage = "只有純文字歌詞，沒有同步時間軸，無法跟著換句。"
        } else {
            snapshot.statusMessage = nil
        }
        if candidate.syncedLines.isEmpty {
            statusMessage = snapshot.statusMessage
        } else if autoStartAt != nil {
            statusMessage = "已自動開始同步。對不準時用「歌詞太早／太晚」微調，或點任一句歌詞跳過去。"
        } else {
            statusMessage = "已選好歌詞。在 Spotify 按播放的同時，回到這裡按「開始同步」。"
        }
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
        guard !candidate.syncedLines.isEmpty else { return }
        lyricsTask?.cancel()
        let lines = candidate.syncedLines
        lyricsTask = Task { await translate(lines: lines, for: track) }
    }


    // MARK: - Music recognition (ShazamKit + Shortcuts fallback)

    /// In-app listening recognition. With free personal-team signing the
    /// Shazam catalog is expected to refuse (paid Developer Program App
    /// Service required); the error message points to the Shortcuts
    /// fallback, which lands in `handleIncomingURL`.
    func recognizeAndSync() {
        guard !isRecognizing else { return }
        if settings.mode != .manual { setMode(.manual) }
        isRecognizing = true
        recognitionStatus = "正在聆聽…把手機靠近喇叭，音樂音量調大一點。"
        recognitionTask?.cancel()
        recognitionTask = Task {
            defer { isRecognizing = false }
            do {
                let (song, receivedAt) = try await recognizer.recognize()
                recognitionStatus = "辨識到「\(song.title)」\(song.artist.isEmpty ? "" : " — \(song.artist)")，正在找同步歌詞…"
                await applyRecognized(song, receivedAt: receivedAt)
            } catch {
                recognitionStatus = error.localizedDescription
            }
        }
    }

    func cancelRecognition() {
        recognizer.cancel()
        recognitionTask?.cancel()
        isRecognizing = false
        recognitionStatus = "已取消辨識。"
    }

    /// Deep link from the iOS Shortcuts fallback:
    /// lyricstranslator://recognize?title=...&artist=...&offset=...
    /// The Spotify callback URL is handled by ASWebAuthenticationSession
    /// and never reaches here; the parser also rejects it explicitly.
    func handleIncomingURL(_ url: URL) {
        // Shortcuts sometimes opens the URL before its variables are
        // filled, so fall back to the clipboard copy of the full link.
        let clipboardSong = UIPasteboard.general.string
            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .flatMap { RecognitionURLParser.parse($0) }
        guard let song = RecognitionURLParser.parse(url) ?? clipboardSong else {
            recognitionStatus = "收到連結但無法解析：\(url.absoluteString)"
            return
        }
        if settings.mode != .manual { setMode(.manual) }
        let receivedAt = Date()
        recognitionStatus = "捷徑辨識到「\(song.title)」\(song.artist.isEmpty ? "" : " — \(song.artist)")，正在找同步歌詞…"
        manualSearchTask?.cancel()
        manualSearchTask = Task {
            isSearchingManual = true
            defer { isSearchingManual = false }
            await applyRecognized(song, receivedAt: receivedAt)
        }
    }

    /// Shared tail of both recognition paths: fill the manual fields,
    /// search LRCLIB, auto-select the best synced version and start the
    /// clock at the recognized position (corrected for search time).
    private func applyRecognized(_ song: RecognizedSong,
                                 receivedAt: Date) async {
        manualTitle = song.title
        manualArtist = song.artist
        manualAlbum = ""
        manualDurationText = ""
        if let artwork = song.artworkURL {
            manualArtworkURL = artwork
        }
        do {
            let candidates = try await lrclib.searchCandidates(
                title: song.title, artist: song.artist,
                album: "", duration: 0)
            manualCandidates = candidates
            guard let best = CandidateRanking.best(
                in: candidates, title: song.title, artist: song.artist)
            else {
                recognitionStatus = "辨識到「\(song.title)」，但 LRCLIB 找不到歌詞。可以改歌名／歌手手動搜尋。"
                return
            }
            // No offset (Shortcuts fallback): start at 0; the user taps
            // the current line to jump. With an offset, correct for the
            // time spent searching.
            let startAt = song.offset.map {
                RecognitionOffset.corrected(
                    baseOffset: $0,
                    elapsedSinceRecognition:
                        Date().timeIntervalSince(receivedAt),
                    duration: best.duration)
            } ?? 0
            selectManualCandidate(best, autoStartAt: startAt)
            recognitionStatus = best.hasSyncedLyrics
                ? "已自動選好同步版並開始同步（從 \(Int(startAt)) 秒處）。換歌時再按一次辨識即可。"
                : "找到歌詞但沒有同步版，無法自動換句；可以從候選清單改選其他版本。"
        } catch {
            manualCandidates = []
            recognitionStatus = "辨識到「\(song.title)」，但找歌詞失敗：\(error.localizedDescription) 歌名／歌手已填好，可以手動按「搜尋歌詞」再試。"
        }
    }

    func toggleManualPlayback() {
        guard hasManualTrack else { return }
        if manualClock.isPlaying {
            manualClock.pause(at: Date())
        } else {
            manualClock.start(at: Date())
        }
        now = Date()
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
    }

    func manualSeek(by delta: TimeInterval) {
        guard hasManualTrack else { return }
        manualClock.seek(by: delta, at: Date(),
                         duration: snapshot.track?.duration ?? 0)
        now = Date()
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
    }

    func manualAdjustOffset(by delta: TimeInterval) {
        guard hasManualTrack else { return }
        manualClock.adjustOffset(by: delta)
        now = Date()
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
    }

    func manualJump(toLineAt index: Int) {
        guard hasManualTrack, snapshot.lines.indices.contains(index) else { return }
        manualClock.seek(toLyricTime: snapshot.lines[index].time, at: Date(),
                         duration: snapshot.track?.duration ?? 0)
        now = Date()
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
    }

    func manualRestart() {
        guard hasManualTrack else { return }
        manualClock.reset(at: Date())
        now = Date()
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
        statusMessage = "已回到開頭。在 Spotify 重新播放時按「開始同步」。"
    }

    private func finishManualTrackIfEnded() {
        guard settings.mode == .manual, hasManualTrack, manualClock.isPlaying,
              let duration = snapshot.track?.duration, duration > 0,
              manualClock.effectiveProgress(at: now, duration: duration) >= duration
        else { return }
        manualClock.pause(at: now)
        syncSnapshotFromManualClock()
        publish(forceWidgetReload: true)
        statusMessage = "這首播完了。換歌時請重新搜尋並按「開始同步」。"
    }

    /// Mirror the manual clock into the shared snapshot so the widget
    /// timeline and Live Activity / CarPlay follow the same position.
    private func syncSnapshotFromManualClock() {
        let date = Date()
        snapshot.isPlaying = manualClock.isPlaying
        snapshot.anchorProgress = manualClock.effectiveProgress(
            at: date, duration: snapshot.track?.duration ?? 0)
        snapshot.anchorDate = date
        snapshot.updatedAt = date
    }

    static func parseDuration(_ text: String) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2 else { return 0 }
            return parts[0] * 60 + parts[1]
        }
        return Double(trimmed) ?? 0
    }

    // MARK: - Polling (automatic mode only)

    private func pollOnce() async {
        // Manual mode is the default and must never be blocked by Spotify
        // login state; polling only runs in the advanced automatic mode.
        guard settings.mode == .automatic else { return }
        guard spotify.isAuthorized else {
            statusMessage = settings.spotifyClientID.isEmpty
                ? "自動模式需要先到設定頁填入 Spotify Client ID（Developer App 擁有者需 Premium）。沒有 Premium 請用手動同步模式。"
                : "尚未登入 Spotify（自動模式）。"
            return
        }
        guard Date() >= nextPollAllowedAt else { return }
        do {
            let playback = try await spotify.currentlyPlaying()
            apply(playback)
        } catch SpotifyError.rateLimited(let retryAfter) {
            nextPollAllowedAt = Date().addingTimeInterval(retryAfter)
            statusMessage = SpotifyError.rateLimited(retryAfter: retryAfter).localizedDescription
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func apply(_ playback: PlaybackState) {
        let trackChanged = playback.track?.id != currentTrackID
        let playStateChanged = playback.isPlaying != snapshot.isPlaying

        snapshot.track = playback.track
        snapshot.isPlaying = playback.isPlaying
        snapshot.anchorProgress = playback.progress
        snapshot.anchorDate = playback.capturedAt
        snapshot.updatedAt = Date()

        if playback.track == nil {
            currentTrackID = nil
            snapshot.lines = []
            snapshot.statusMessage = "Spotify 目前沒有播放歌曲。"
            statusMessage = snapshot.statusMessage
            liveActivity.end()
            publish(forceWidgetReload: true)
            return
        }

        if trackChanged, let track = playback.track {
            currentTrackID = track.id
            snapshot.lines = []
            snapshot.statusMessage = "正在找歌詞…"
            plainLyrics = nil
            lastPublishedLineIndex = nil
            lyricsTask?.cancel()
            lyricsTask = Task { await loadLyrics(for: track) }
        }
        publish(forceWidgetReload: trackChanged || playStateChanged)
    }

    // MARK: - Lyrics + translation

    private func loadLyrics(for track: TrackInfo) async {
        isLoadingLyrics = true
        defer { isLoadingLyrics = false }
        do {
            let result = try await lrclib.fetchLyrics(for: track)
            guard currentTrackID == track.id, !Task.isCancelled else { return }
            if result.instrumental {
                snapshot.lines = []
                snapshot.statusMessage = "這首是純音樂，沒有歌詞。"
                statusMessage = snapshot.statusMessage
                publish(forceWidgetReload: true)
                return
            }
            plainLyrics = result.plainLyrics
            if result.syncedLines.isEmpty {
                snapshot.lines = []
                snapshot.statusMessage = "只有純文字歌詞，沒有同步時間軸。"
                statusMessage = snapshot.statusMessage
                publish(forceWidgetReload: true)
                return
            }
            snapshot.lines = result.syncedLines
            snapshot.statusMessage = nil
            statusMessage = nil
            publish(forceWidgetReload: true)
            await translate(lines: result.syncedLines, for: track)
        } catch {
            guard currentTrackID == track.id else { return }
            snapshot.statusMessage = error.localizedDescription
            statusMessage = error.localizedDescription
            publish(forceWidgetReload: true)
        }
    }

    private func translate(lines: [LyricLine], for track: TrackInfo) async {
        // Group unique, non-Chinese lines by detected (or forced) language.
        var groups: [String: [String]] = [:]
        var translations: [String: String] = [:] // original -> translation
        for line in lines {
            let text = line.original.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, translations[text] == nil else { continue }
            let code = settings.sourceLanguageOverride.forcedCode
                ?? LanguageDetector.detect(text)
            if code == "zh" || code == "und" {
                translations[text] = text // marker: no second line needed
                continue
            }
            if let cached = cache.get(sourceCode: code, text: text) {
                translations[text] = cached
            } else if groups[code]?.contains(text) != true {
                groups[code, default: []].append(text)
            }
        }

        if !groups.isEmpty {
            isTranslating = true
            defer { isTranslating = false }
            for (code, texts) in groups {
                // Chunk to keep each Apple Translation batch modest.
                for chunk in texts.chunked(into: 40) {
                    guard currentTrackID == track.id, !Task.isCancelled else { return }
                    do {
                        let output = try await translator.translate(lines: chunk, sourceCode: code)
                        for (original, translated) in zip(chunk, output) {
                            translations[original] = translated
                            cache.set(sourceCode: code, text: original, translation: translated)
                        }
                    } catch {
                        statusMessage = "\(error.localizedDescription)（先顯示原文）"
                        for original in chunk where translations[original] == nil {
                            translations[original] = original
                        }
                    }
                }
            }
        }

        guard currentTrackID == track.id else { return }
        snapshot.lines = lines.map { line in
            var updated = line
            let text = line.original.trimmingCharacters(in: .whitespaces)
            if let translated = translations[text], translated != text {
                updated.translation = translated
            } else {
                updated.translation = nil
            }
            return updated
        }
        snapshot.updatedAt = Date()
        publish(forceWidgetReload: true)
    }

    // MARK: - Publishing to widget / Live Activity

    private func publishIfLineChanged() {
        let index = currentLineIndex
        guard index != lastPublishedLineIndex else { return }
        lastPublishedLineIndex = index
        liveActivity.update(snapshot: snapshot, enabled: settings.liveActivityEnabled)
    }

    private func publish(forceWidgetReload: Bool) {
        snapshot.updatedAt = Date()
        if settings.mode == .manual, hasManualTrack {
            manualSnapshot = snapshot
        }
        SharedStore.save(snapshot)
        if forceWidgetReload {
            WidgetCenter.shared.reloadAllTimelines()
        }
        lastPublishedLineIndex = currentLineIndex
        liveActivity.update(snapshot: snapshot, enabled: settings.liveActivityEnabled)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
