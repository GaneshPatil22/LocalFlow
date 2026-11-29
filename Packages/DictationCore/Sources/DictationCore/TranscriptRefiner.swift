import Foundation

public struct RefinementOptions: Sendable, Equatable {
    public var appendTrailingSpace: Bool
    public var vocabulary: CustomVocabulary
    public var transliterateToLatin: Bool
    public var cleanupEnabled: Bool
    public var removeRepeatedWords: Bool
    public var applyStyles: Bool
    public var snippets: [Snippet]

    public init(
        appendTrailingSpace: Bool = true,
        vocabulary: CustomVocabulary = CustomVocabulary(entries: []),
        transliterateToLatin: Bool = false,
        cleanupEnabled: Bool = false,
        removeRepeatedWords: Bool = false,
        applyStyles: Bool = false,
        snippets: [Snippet] = []
    ) {
        self.appendTrailingSpace = appendTrailingSpace
        self.vocabulary = vocabulary
        self.transliterateToLatin = transliterateToLatin
        self.cleanupEnabled = cleanupEnabled
        self.removeRepeatedWords = removeRepeatedWords
        self.applyStyles = applyStyles
        self.snippets = snippets
    }
}

public struct RefinedTranscript: Sendable, Equatable {
    public var raw: String
    /// Ready to insert (includes the trailing space if enabled).
    public var text: String
    /// Text after filters/vocabulary, right before the LLM (nil if cleanup didn't run).
    public var preCleanupText: String?
    public var cleanedByLLM: Bool
    /// Why the LLM pass was skipped, if it was attempted and failed.
    public var cleanupFailure: String?
    /// Time spent in the LLM pass (nil if it didn't run).
    public var cleanupSeconds: Double?
    /// Whether a writing style was applied (so it can be logged).
    public var styleApplied = false
}

/// raw Whisper text → filter hallucinations → (transliterate) → vocabulary → repeats → (LLM cleanup, with fallback)
/// → vocabulary → style → snippets.
public struct TranscriptRefiner: Sendable {
    public var options: RefinementOptions
    public var cleaner: (any TranscriptCleaning)?
    private let postProcessor = TranscriptPostProcessor(appendTrailingSpace: false)

    public init(options: RefinementOptions = RefinementOptions(), cleaner: (any TranscriptCleaning)? = nil) {
        self.options = options
        self.cleaner = cleaner
    }

    public func refine(_ raw: String, context: DictationContext = DictationContext()) async -> RefinedTranscript? {
        guard var text = postProcessor.process(raw) else { return nil }

        if options.transliterateToLatin {
            text = Transliteration.toLatin(text)
        }
        text = options.vocabulary.apply(to: text)
        if options.removeRepeatedWords {
            text = RepetitionFilter.apply(to: text)
        }

        var cleanedByLLM = false
        var cleanupFailure: String?
        var preCleanupText: String?
        var cleanupSeconds: Double?
        if options.cleanupEnabled, let cleaner {
            preCleanupText = text
            let started = ContinuousClock.now
            defer {
                let elapsed = ContinuousClock.now - started
                cleanupSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            }
            do {
                let cleaned = try await cleaner.clean(text, glossary: options.vocabulary.terms, context: context)
                // Re-apply: small models sometimes "fix" CoreLearnly into Core Learnly.
                text = options.vocabulary.apply(to: cleaned)
                cleanedByLLM = true
            } catch {
                cleanupFailure = error.localizedDescription
            }
        }

        if options.applyStyles {
            text = StyleTransformer.apply(context.style, to: text, protectedTerms: options.vocabulary.terms)
        }
        if !options.snippets.isEmpty {
            text = SnippetExpander.apply(options.snippets, to: text)
        }
        if options.appendTrailingSpace, !text.hasSuffix("\n") { text += " " }
        return RefinedTranscript(
            raw: raw, text: text, preCleanupText: preCleanupText,
            cleanedByLLM: cleanedByLLM, cleanupFailure: cleanupFailure, cleanupSeconds: cleanupSeconds,
            styleApplied: options.applyStyles
        )
    }
}

public enum Transliteration {
    /// Devanagari (or any script) → plain Latin letters: "कल मीटिंग है" → "kala miting hai".
    /// ICU's output is academic-style, so results are readable but not idiomatic Hinglish;
    /// the optional LLM cleanup pass smooths it further.
    public static func toLatin(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return plain.replacing("।", with: ".")
    }
}
