import Foundation

/// A spoken shortcut that expands to saved text ("my linkedin" → the URL).
public struct Snippet: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var trigger: String
    public var expansion: String

    public init(id: UUID = UUID(), trigger: String, expansion: String) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
    }

    private enum CodingKeys: String, CodingKey { case id, trigger, expansion }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        trigger = try c.decode(String.self, forKey: .trigger)
        expansion = try c.decode(String.self, forKey: .expansion)
    }
}

public enum SnippetExpander {
    /// Replaces spoken triggers with their expansions. Matching ignores case and the punctuation
    /// Whisper or the cleanup may put between the trigger's words ("My LinkedIn," matches "my linkedin").
    /// If the whole dictation is just the trigger, the expansion is inserted alone, without the
    /// period Whisper adds.
    public static func apply(_ snippets: [Snippet], to text: String) -> String {
        let usable = snippets
            .filter { !words(of: $0.trigger).isEmpty && !$0.expansion.isEmpty }
            .sorted { words(of: $0.trigger).count > words(of: $1.trigger).count } // longest trigger first

        for snippet in usable {
            let parts = words(of: snippet.trigger)
            // Whole-utterance match: "My LinkedIn." → the expansion only.
            if words(of: text).map({ $0.lowercased() }) == parts.map({ $0.lowercased() }) {
                return snippet.expansion
            }
        }

        var result = text
        for snippet in usable {
            let parts = words(of: snippet.trigger).map(NSRegularExpression.escapedPattern(for:))
            let pattern = "(?<![\\p{L}\\p{N}])" + parts.joined(separator: "[\\s,.;:!?'\"-]+") + "(?![\\p{L}\\p{N}])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result, range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: snippet.expansion)
            )
        }
        return result
    }

    static func words(of text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || ($0.isPunctuation && $0 != "'") })
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}

/// Removes stutters: "the the launch" → "the launch", "by by end" → "by end", "I think I think" → "I think".
public enum RepetitionFilter {
    /// Words that are legitimately doubled in normal speech.
    static let allowedRepeats: Set<String> = [
        "had", "that", "very", "really", "no", "yes", "yeah", "bye", "ha", "haha", "hey", "hi", "so", "please",
        "go", "well", "many", "more", "now", "there", "here", "ok", "okay", "blah", "knock", "tick", "tock",
        "chop", "bla", "wow", "oh", "is", "do", "far", "long", "again", "over", "on", "around", "round",
    ]

    public static func apply(to text: String) -> String {
        // Keep line structure: process each line separately.
        text.components(separatedBy: "\n").map(applyToLine).joined(separator: "\n")
    }

    private static func applyToLine(_ line: String) -> String {
        var words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        func key(_ word: String) -> String {
            word.lowercased().trimmingCharacters(in: .punctuationCharacters)
        }
        // Two-word repeats first ("I think I think"), then single words.
        for size in [2, 1] {
            var i = 0
            while i + 2 * size <= words.count {
                let first = words[i..<(i + size)].map(key)
                let second = words[(i + size)..<(i + 2 * size)].map(key)
                let hasLetters = first.contains { $0.contains(where: \.isLetter) }
                // Only collapse when the first copy has no sentence-ending punctuation ("No. No." is deliberate).
                let lastOfFirst = words[i + size - 1]
                let pausedBetween = lastOfFirst.last.map { ".!?".contains($0) } ?? false
                let allowed = size == 1 && allowedRepeats.contains(first[0])
                if first == second, hasLetters, !first.contains(""), !pausedBetween, !allowed {
                    // Keep the second copy (it carries any following punctuation), but the first copy's capitalization.
                    var kept = Array(words[(i + size)..<(i + 2 * size)])
                    if let original = words[i].first, original.isUppercase, let firstKept = kept.first {
                        kept[0] = firstKept.prefix(1).uppercased() + firstKept.dropFirst()
                    }
                    words.replaceSubrange(i..<(i + 2 * size), with: kept)
                } else {
                    i += 1
                }
            }
        }
        return words.joined(separator: " ")
    }
}
