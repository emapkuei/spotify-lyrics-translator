import Foundation
import NaturalLanguage

/// Lightweight per-line language guess used to group lines before handing
/// them to Apple Translation (a batch must be a single language) and to skip
/// lines that are already Chinese.
enum LanguageDetector {
    /// Returns a BCP-47-ish code: "zh", "ja", "ko", "en", or another
    /// NLLanguage raw value. Empty / punctuation-only lines return "und".
    static func detect(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "und" }

        var hasKana = false
        var hasHangul = false
        var hasHan = false
        var hasLatin = false
        for scalar in trimmed.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF: hasKana = true       // Hiragana/Katakana
            case 0xAC00...0xD7AF, 0x1100...0x11FF: hasHangul = true     // Hangul
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: hasHan = true        // CJK ideographs
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: hasLatin = true
            default: break
            }
        }
        if hasKana { return "ja" }
        if hasHangul { return "ko" }
        if hasHan && !hasLatin { return "zh" }
        if hasHan && hasLatin {
            // Mixed Han + Latin: let the recognizer decide, default Chinese.
            return recognizedLanguage(of: trimmed) ?? "zh"
        }
        if hasLatin {
            return recognizedLanguage(of: trimmed) ?? "en"
        }
        return "und"
    }

    static func isChinese(_ text: String) -> Bool {
        detect(text) == "zh"
    }

    private static func recognizedLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage,
              language != .undetermined else { return nil }
        return language.rawValue
    }
}
