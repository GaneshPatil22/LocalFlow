import Foundation

/// A word LocalFlow noticed you correcting after it was pasted, offered for the vocabulary.
public struct VocabularySuggestion: Codable, Hashable, Sendable, Identifiable {
    /// The correct spelling, e.g. "CoreLearnly".
    public var term: String
    /// What Whisper wrote instead, e.g. "core learning".
    public var heardAs: String
    public var count: Int
    public var lastSeen: Date

    public var id: String { term.lowercased() + "|" + heardAs.lowercased() }

    public init(term: String, heardAs: String, count: Int = 1, lastSeen: Date = Date()) {
        self.term = term
        self.heardAs = heardAs
        self.count = count
        self.lastSeen = lastSeen
    }
}

public struct Correction: Equatable, Sendable {
    public var heard: String
    public var corrected: String

    public init(heard: String, corrected: String) {
        self.heard = heard
        self.corrected = corrected
    }
}

/// Finds vocabulary-style fixes the user made to pasted text, by comparing the text field right after
/// pasting with the same field a little later. Pure, so it's unit-tested; the app reads the field via
/// Accessibility.
public enum CorrectionLearner {
    /// - Parameters:
    ///   - pasted: The text LocalFlow inserted.
    ///   - before: The field's full value right after pasting (contains `pasted`).
    ///   - after: The field's full value later.
    public static func corrections(pasted: String, before: String, after: String) -> [Correction] {
        let pasted = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty, before != after, let range = before.range(of: pasted, options: .backwards) else { return [] }

        // The user's edits must be confined to the pasted text: everything before and after it is unchanged.
        let prefix = before[..<range.lowerBound]
        let suffix = before[range.upperBound...]
        guard after.hasPrefix(prefix), after.hasSuffix(suffix), after.count >= prefix.count + suffix.count else { return [] }
        let editedStart = after.index(after.startIndex, offsetBy: prefix.count)
        let editedEnd = after.index(after.endIndex, offsetBy: -suffix.count)
        guard editedStart <= editedEnd else { return [] }
        let edited = String(after[editedStart..<editedEnd])

        let old = words(pasted)
        let new = words(edited)
        // Rewrote most of it or deleted it: not a vocabulary fix.
        guard !new.isEmpty, old.count <= 200, new.count <= 200 else { return [] }

        var corrections: [Correction] = []
        for (removed, added) in replacements(old: old, new: new) {
            guard (1...3).contains(removed.count), (1...3).contains(added.count) else { continue }
            let heard = removed.joined(separator: " ")
            let corrected = added.joined(separator: " ")
            if isVocabularyFix(heard: heard, corrected: corrected) {
                corrections.append(Correction(heard: heard, corrected: corrected))
            }
        }
        return corrections
    }

    /// Merges new corrections into the suggestion list, skipping known terms and dismissed ones.
    public static func merge(
        _ corrections: [Correction],
        into suggestions: [VocabularySuggestion],
        vocabulary: [VocabularyEntry],
        dismissed: Set<String>,
        now: Date = Date()
    ) -> [VocabularySuggestion] {
        var result = suggestions
        for correction in corrections {
            let candidate = VocabularySuggestion(term: correction.corrected, heardAs: correction.heard, lastSeen: now)
            if dismissed.contains(candidate.id) { continue }
            if vocabulary.contains(where: { covers($0, correction) }) { continue }
            if let index = result.firstIndex(where: { $0.id == candidate.id }) {
                result[index].count += 1
                result[index].lastSeen = now
            } else {
                result.append(candidate)
            }
        }
        return Array(result.sorted { $0.lastSeen > $1.lastSeen }.prefix(50))
    }

    // MARK: - Internals

    /// The vocabulary already turns `heard` into `corrected`.
    static func covers(_ entry: VocabularyEntry, _ correction: Correction) -> Bool {
        guard entry.term.caseInsensitiveCompare(correction.corrected) == .orderedSame else { return false }
        if letters(entry.term) == letters(correction.heard) { return true }
        return entry.aliases.contains { $0.caseInsensitiveCompare(correction.heard) == .orderedSame }
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
    }

    static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Case-sensitive LCS diff grouped into (removed run, added run) replacement pairs.
    static func replacements(old: [String], new: [String]) -> [([String], [String])] {
        var lcs = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                lcs[i][j] = old[i] == new[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var pairs: [([String], [String])] = []
        var removed: [String] = [], added: [String] = []
        func flush() {
            if !removed.isEmpty, !added.isEmpty { pairs.append((removed, added)) }
            removed = []; added = []
        }
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, j < new.count, old[i] == new[j] {
                flush()
                i += 1; j += 1
            } else if j >= new.count || (i < old.count && lcs[i + 1][j] >= lcs[i][j + 1]) {
                removed.append(old[i]); i += 1
            } else {
                added.append(new[j]); j += 1
            }
        }
        flush()
        return pairs
    }

    /// A spelling/casing/spacing fix of a name or term, not a content edit ("Monday" → "Tuesday")
    /// or an ordinary-word fix ("their" → "there").
    static func isVocabularyFix(heard: String, corrected: String) -> Bool {
        let a = letters(heard), b = letters(corrected)
        guard b.count >= 2, a != b || heard != corrected else { return false }
        let correctedLetters = corrected.filter(\.isLetter)
        let hasCapital = correctedLetters.contains(where: \.isUppercase)
        let internalCapital = corrected.split(separator: " ").contains { $0.dropFirst().contains(where: \.isUppercase) }
        let hasDigit = corrected.contains(where: \.isNumber)

        if a == b {
            // Same letters: spacing or casing changed. Only interesting for terms like "SwiftUI", "iOS", "QA",
            // not sentence-start capitalization ("the" → "The").
            let joinedOrSplit = heard.contains(" ") != corrected.contains(" ")
            return internalCapital || (joinedOrSplit && hasCapital) || (correctedLetters.count >= 2 && correctedLetters.allSatisfy(\.isUppercase))
        }
        // Different letters: must look like a respelling (close edit distance) of a proper noun or term.
        guard hasCapital || hasDigit else { return false }
        let distance = editDistance(Array(a), Array(b))
        return Double(distance) / Double(max(a.count, b.count)) <= 0.5
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
