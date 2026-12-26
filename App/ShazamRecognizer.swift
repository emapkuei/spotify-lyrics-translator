import AVFoundation
import Foundation
import ShazamKit

enum ShazamRecognitionError: LocalizedError {
    case microphoneDenied
    case noMatch
    case timedOut
    case cancelled
    /// Recognition service refused the request. The common cause with a
    /// free (personal-team) signing is that Shazam catalog matching
    /// requires the paid Apple Developer Program with the ShazamKit App
    /// Service enabled for the App ID; there is no entitlement key to add.
    case serviceUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "麥克風權限被拒絕。請到「設定 → 歌詞翻譯 → 麥克風」開啟後再試，或改用下方捷徑備援。"
        case .noMatch(_):
            return "聽不清楚或辨識不到這首歌。把手機靠近喇叭、調大音量再試一次，或改用下方捷徑備援。"
        case .timedOut:
            return "辨識逾時。確認音樂正在播放、音量夠大，再試一次。"
        case .cancelled:
            return "已取消辨識。"
        case .serviceUnavailable(let detail):
            return "App 內辨識無法使用：免費簽署通常沒有 ShazamKit 目錄權限（需要付費 Apple Developer Program 啟用 ShazamKit App Service）。請改用下方「捷徑備援」，一樣可以自動搜尋並開始同步。（\(detail)）"
        }
    }
}

/// In-app music recognition via ShazamKit's managed session (iOS 17+;
/// this app targets iOS 26+). SHManagedSession handles recording and
/// signature generation; we only request microphone permission, run one
/// match attempt with a timeout, and map the result to RecognizedSong.
///
/// Note: matching against the Shazam catalog requires the ShazamKit App
/// Service enabled for the App ID in the (paid) Apple Developer Program.
/// With free personal-team signing the session is expected to fail; that
/// failure is surfaced as `.serviceUnavailable` and the UI points to the
/// Shortcuts fallback instead of crashing.
@MainActor
final class ShazamRecognizer {
    private var session: SHManagedSession?
    private var cancelled = false

    func cancel() {
        cancelled = true
        session?.cancel()
    }

    /// Listens once and returns the recognized song. `receivedAt` in the
    /// result is when the match offset was read, for elapsed correction.
    func recognize(timeout: TimeInterval = 25) async throws
        -> (song: RecognizedSong, receivedAt: Date) {
        cancelled = false
        try await requestMicrophonePermission()

        let session = SHManagedSession()
        self.session = session
        defer { self.session = nil }

        let result: SHManagedSession.Result
        do {
            result = try await withThrowingTaskGroup(
                of: SHManagedSession.Result.self
            ) { group in
                group.addTask { await session.result() }
                group.addTask {
                    try await Task.sleep(
                        nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw ShazamRecognitionError.timedOut
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else {
                    throw ShazamRecognitionError.noMatch
                }
                return first
            }
        } catch let error as ShazamRecognitionError {
            session.cancel()
            throw cancelled ? ShazamRecognitionError.cancelled : error
        } catch {
            session.cancel()
            if cancelled { throw ShazamRecognitionError.cancelled }
            throw ShazamRecognitionError.serviceUnavailable(
                error.localizedDescription)
        }

        if cancelled { throw ShazamRecognitionError.cancelled }

        switch result {
        case .match(let match):
            guard let item = match.mediaItems.first,
                  let song = RecognizedSong.make(
                    title: item.title,
                    artist: item.artist,
                    // predictedCurrentMatchOffset estimates the position
                    // right now; fall back to the raw match offset.
                    offset: item.predictedCurrentMatchOffset > 0
                        ? item.predictedCurrentMatchOffset
                        : item.matchOffset,
                    artworkURL: item.artworkURL?.absoluteString)
            else {
                throw ShazamRecognitionError.noMatch
            }
            return (song, Date())
        case .noMatch(_):
            throw ShazamRecognitionError.noMatch
        case .error(let error, _):
            throw ShazamRecognitionError.serviceUnavailable(
                error.localizedDescription)
        @unknown default:
            throw ShazamRecognitionError.noMatch
        }
    }

    private func requestMicrophonePermission() async throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return
        case .denied:
            throw ShazamRecognitionError.microphoneDenied
        case .undetermined:
            let granted = await AVAudioApplication
                .requestRecordPermission()
            if !granted {
                throw ShazamRecognitionError.microphoneDenied
            }
        @unknown default:
            let granted = await AVAudioApplication
                .requestRecordPermission()
            if !granted {
                throw ShazamRecognitionError.microphoneDenied
            }
        }
    }
}
