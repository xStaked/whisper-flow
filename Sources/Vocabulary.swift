import Foundation

/// Applies user-defined replacements to a transcript.
///
/// Whisper mangles the words it has never seen: product names, surnames, jargon.
/// Rather than retraining anything, the user teaches the app the mapping once
/// (`"yipee flow" -> "WhisperFlow"`) and it is applied to every dictation.
enum Vocabulary {

    /// Whole-word, case-insensitive replacement. Longer keys go first so that
    /// "whisper flow pro" is not partially rewritten by "whisper flow".
    static func apply(_ replacements: [String: String], to text: String) -> (String, Int) {
        guard !replacements.isEmpty else { return (text, 0) }

        var result = text
        var applied = 0

        let ordered = replacements
            .filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.key.count > $1.key.count }

        for (spoken, written) in ordered {
            let escaped = NSRegularExpression.escapedPattern(for: spoken)
            // \b does not work with accents, so anchor on non-letters instead.
            let pattern = "(?i)(?<![^\\s\\p{P}])(\(escaped))(?!\\w)"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }

            let range = NSRange(result.startIndex..., in: result)
            let matches = regex.numberOfMatches(in: result, range: range)
            guard matches > 0 else { continue }

            result = regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: written)
            )
            applied += matches
        }

        return (result, applied)
    }
}
