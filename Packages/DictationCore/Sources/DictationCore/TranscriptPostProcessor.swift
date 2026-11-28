import Foundation

/// Cleans raw Whisper output into text that is safe to insert.
public struct TranscriptPostProcessor: Sendable {
    public var appendTrailingSpace: Bool

    /// Phrases Whisper commonly hallucinates on silence or noise (normalized: lowercase, letters/digits/spaces).
    /// "thank you" is intentionally absent — people do dictate it. Silence is handled by the RMS gate.
    public static let hallucinations: Set<String> = [
        "you",
        "bye",
        "thanks for watching",
        "thank you for watching",
        "thank you so much for watching",
        "please subscribe",
        "like and subscribe",
        "subtitles by the amaraorg community",
        "transcription by castingwords",
    ]

    public init(appendTrailingSpace: Bool = true) {
        self.appendTrailingSpace = appendTrailingSpace
    }

    /// Returns `nil` when there is nothing worth inserting.
    public func process(_ raw: String) -> String? {
        var text = raw
            .replacing(/<\|[^|]*\|>/, with: "")                 // <|startoftranscript|>, <|en|>…
            .replacing(/\[[^\]]*\]/, with: "")                  // [BLANK_AUDIO], [Music]
            .replacing(/(?i)\((?:music|applause|laughter|laughs|silence|inaudible|blank_audio)\)/, with: "")
            .replacing("♪", with: "")
        text = text
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return nil }

        let normalized = String(text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " })
            .trimmingCharacters(in: .whitespaces)
        if normalized.isEmpty || Self.hallucinations.contains(normalized) {
            return nil
        }

        return appendTrailingSpace ? text + " " : text
    }
}
