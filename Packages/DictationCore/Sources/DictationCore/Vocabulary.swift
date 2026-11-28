import Foundation

/// The user's custom terms: used to bias Whisper (prompt) and to deterministically fix spelling afterwards.
public struct CustomVocabulary: Sendable, Equatable {
    public var entries: [VocabularyEntry]

    public init(entries: [VocabularyEntry]) {
        self.entries = entries
    }

    public var terms: [String] {
        entries.map { $0.term.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Prompt text for Whisper's `promptTokens`. Kept short: long prompts can derail decoding.
    public func whisperPrompt(maxCharacters: Int = 300) -> String? {
        var included: [String] = []
        var length = 0
        for term in terms {
            if length + term.count + 2 > maxCharacters { break }
            included.append(term)
            length += term.count + 2
        }
        guard !included.isEmpty else { return nil }
        return "Glossary: " + included.joined(separator: ", ") + "."
    }

    /// Rewrites spacing/casing variants and aliases of each term to the exact term.
    /// "core learnly", "Core-Learnly", "corelearnly" → "CoreLearnly"; "swift ui" → "SwiftUI".
    public func apply(to text: String) -> String {
        var rules: [(pattern: String, term: String, length: Int)] = []
        for entry in entries {
            let term = entry.term.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { continue }
            for phrase in [term] + entry.aliases {
                let parts = Self.splitIntoParts(phrase)
                guard !parts.isEmpty else { continue }
                let body = parts.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: #"[\s\-_]*"#)
                rules.append((#"(?<![\p{L}\p{N}])"# + body + #"(?![\p{L}\p{N}])"#, term, phrase.count))
            }
        }
        // Longer phrases first so "Swift Pune" wins over a hypothetical "Swift".
        rules.sort { $0.length > $1.length }

        var result = text
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: rule.term)
            )
        }
        return result
    }

    /// Splits on whitespace/hyphens/underscores and camel-case boundaries: "UIKit" → ["UI", "Kit"].
    static func splitIntoParts(_ phrase: String) -> [String] {
        var parts: [String] = []
        for word in phrase.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" }) {
            let chars = Array(word)
            var current = ""
            for (index, char) in chars.enumerated() {
                if !current.isEmpty, char.isUppercase {
                    let previous = chars[index - 1]
                    let next = index + 1 < chars.count ? chars[index + 1] : nil
                    let lowerToUpper = previous.isLowercase || previous.isNumber
                    let acronymEnd = previous.isUppercase && (next?.isLowercase ?? false)
                    if lowerToUpper || acronymEnd {
                        parts.append(current)
                        current = ""
                    }
                }
                current.append(char)
            }
            if !current.isEmpty { parts.append(current) }
        }
        return parts
    }
}
