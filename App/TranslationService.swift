import Foundation
import SwiftUI
import Translation

/// Replaceable translation backend. Input lines must all share `sourceCode`
/// (Apple Translation batches are single-language). Returns one string per
/// input line, in order.
protocol TranslationService {
    func translate(lines: [String], sourceCode: String) async throws -> [String]
}

enum TranslationServiceError: LocalizedError {
    case timedOut
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .timedOut:
            return "翻譯逾時：可能需要先下載語言包，請保持 App 在前景再試一次。"
        case .unavailable(let message):
            return "翻譯暫時無法使用：\(message)"
        }
    }
}

/// Fallback that returns the original text unchanged. Used if Apple
/// Translation is unavailable for a language pair, so the app still shows
/// synced original lyrics instead of failing.
struct PassthroughTranslationService: TranslationService {
    func translate(lines: [String], sourceCode: String) async throws -> [String] {
        lines
    }
}

/// Apple Translation (on-device) driven through SwiftUI's `.translationTask`,
/// which is the path that can prompt the user to download language packs.
/// `ContentView` must attach `.translationTask(coordinator.configuration)`.
@MainActor
final class AppleTranslationCoordinator: ObservableObject, TranslationService {
    @Published private(set) var configuration: TranslationSession.Configuration?

    private struct Job {
        var lines: [String]
        var sourceCode: String
        var continuation: CheckedContinuation<[String], Error>
        var deadline: Date
    }

    private var queue: [Job] = []
    private var isProcessing = false
    private var lastSourceCode: String?

    func translate(lines: [String], sourceCode: String) async throws -> [String] {
        guard !lines.isEmpty else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            queue.append(Job(lines: lines, sourceCode: sourceCode,
                             continuation: continuation,
                             deadline: Date().addingTimeInterval(90)))
            triggerIfNeeded()
        }
    }

    private func triggerIfNeeded() {
        guard !isProcessing, let next = queue.first else { return }
        if configuration == nil || lastSourceCode != next.sourceCode {
            lastSourceCode = next.sourceCode
            configuration = TranslationSession.Configuration(
                source: Locale.Language(identifier: next.sourceCode),
                target: Locale.Language(identifier: "zh-Hant")
            )
        } else {
            configuration?.invalidate()
        }
    }

    /// Called from the view's `.translationTask` closure with a live session.
    func process(session: TranslationSession) async {
        guard !isProcessing else { return }
        isProcessing = true
        defer {
            isProcessing = false
            triggerIfNeeded()
        }

        while let job = queue.first {
            if Date() > job.deadline {
                queue.removeFirst()
                job.continuation.resume(throwing: TranslationServiceError.timedOut)
                continue
            }
            // A new configuration is required when the source language changes;
            // bail out and let triggerIfNeeded() re-fire the task.
            if job.sourceCode != lastSourceCode {
                return
            }
            queue.removeFirst()
            do {
                try await session.prepareTranslation()
                let requests = job.lines.enumerated().map { index, text in
                    TranslationSession.Request(sourceText: text,
                                               clientIdentifier: String(index))
                }
                let responses = try await session.translations(from: requests)
                var output = job.lines
                for response in responses {
                    if let id = response.clientIdentifier, let index = Int(id),
                       output.indices.contains(index) {
                        output[index] = response.targetText
                    }
                }
                job.continuation.resume(returning: output)
            } catch {
                job.continuation.resume(throwing:
                    TranslationServiceError.unavailable(error.localizedDescription))
            }
        }
    }
}

/// Per-line translation cache so a song is translated once, not every second.
/// Persisted in UserDefaults (translations only, capped size).
@MainActor
final class TranslationCache {
    private var storage: [String: String]
    private let defaultsKey = "translationCache.v1"
    private let maxEntries = 3000

    init() {
        storage = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    private func key(sourceCode: String, text: String) -> String {
        "\(sourceCode)|\(text)"
    }

    func get(sourceCode: String, text: String) -> String? {
        storage[key(sourceCode: sourceCode, text: text)]
    }

    func set(sourceCode: String, text: String, translation: String) {
        storage[key(sourceCode: sourceCode, text: text)] = translation
        if storage.count > maxEntries {
            storage = Dictionary(uniqueKeysWithValues:
                storage.suffix(maxEntries / 2).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(storage, forKey: defaultsKey)
    }
}
