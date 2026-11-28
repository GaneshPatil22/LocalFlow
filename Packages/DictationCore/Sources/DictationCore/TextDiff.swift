import Foundation

/// Word-level diff (LCS) used to show what cleanup removed or added.
public enum TextDiff {
    public enum Token: Equatable, Sendable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// Compares on normalized words (case and surrounding punctuation ignored) so "um," vs "Um" or
    /// "today" vs "today." count as the same word; the displayed text keeps the original spelling.
    public static func words(from original: String, to revised: String) -> [Token] {
        let old = original.split(whereSeparator: \.isWhitespace).map(String.init)
        let new = revised.split(whereSeparator: \.isWhitespace).map(String.init)
        let oldKeys = old.map(normalize)
        let newKeys = new.map(normalize)

        // LCS table (dictations are short, so O(n·m) is fine).
        var lcs = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                lcs[i][j] = oldKeys[i] == newKeys[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }

        var tokens: [Token] = []
        var i = 0, j = 0
        while i < old.count, j < new.count {
            if oldKeys[i] == newKeys[j] {
                tokens.append(.same(new[j]))
                i += 1; j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                tokens.append(.removed(old[i]))
                i += 1
            } else {
                tokens.append(.added(new[j]))
                j += 1
            }
        }
        tokens += old[i...].map(Token.removed)
        tokens += new[j...].map(Token.added)
        return tokens
    }

    /// Words present in the original but missing from the revision, e.g. ["um", "basically"].
    public static func removedWords(from original: String, to revised: String) -> [String] {
        words(from: original, to: revised).compactMap { if case let .removed(word) = $0 { word } else { nil } }
    }

    static func normalize(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
    }
}
