import Foundation

public struct RefinementOptions: Sendable, Equatable {
    public var appendTrailingSpace: Bool
    public var vocabulary: CustomVocabulary
    public var transliterateToLatin: Bool
    public var cleanupEnabled: Bool
    public var removeRepeatedWords: Bool
    public var applyStyles: Bool
    public var snippets: [Snippet]
    /// Translate the dictation into this language (via `translator`); nil = off.
    public var translateTo: String?

    public init(
        appendTrailingSpace: Bool = true,
        vocabulary: CustomVocabulary = CustomVocabulary(entries: []),
        transliterateToLatin: Bool = false,
        cleanupEnabled: Bool = false,
        removeRepeatedWords: Bool = false,
        applyStyles: Bool = false,
        snippets: [Snippet] = [],
        translateTo: String? = nil
    ) {
        self.appendTrailingSpace = appendTrailingSpace
        self.vocabulary = vocabulary
        self.transliterateToLatin = transliterateToLatin
        self.cleanupEnabled = cleanupEnabled
        self.removeRepeatedWords = removeRepeatedWords
        self.applyStyles = applyStyles
        self.snippets = snippets
        self.translateTo = translateTo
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
    /// Used for translation (independent of the cleanup toggle).
    public var translator: (any TextEditing)?
    private let postProcessor = TranscriptPostProcessor(appendTrailingSpace: false)

    public init(
        options: RefinementOptions = RefinementOptions(),
        cleaner: (any TranscriptCleaning)? = nil,
        translator: (any TextEditing)? = nil
    ) {
        self.options = options
        self.cleaner = cleaner
        self.translator = translator
    }

    /// A spoken edit instruction ("make it shorter"): filtered and vocabulary-corrected, nothing else.
    public func refineInstruction(_ raw: String) -> String? {
        guard var text = postProcessor.process(raw) else { return nil }
        if options.transliterateToLatin { text = Transliteration.toLatin(text) }
        return options.vocabulary.apply(to: text)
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
        let glossary = options.vocabulary.terms + context.screenTerms
        if let language = options.translateTo, let translator {
            // One AI pass that translates and cleans (fillers, self-corrections) at the same time.
            preCleanupText = text
            let started = ContinuousClock.now
            defer { cleanupSeconds = Self.seconds(since: started) }
            do {
                var editContext = context
                editContext.screenTerms = glossary
                let translated = try await translator.edit(
                    text, instruction: TranslationLanguage.dictationInstruction(for: language), context: editContext
                )
                text = options.vocabulary.apply(to: translated)
                cleanedByLLM = true
            } catch {
                cleanupFailure = "Translation skipped: " + OllamaErrorMessage.describe(error)
            }
        } else if options.cleanupEnabled, let cleaner {
            preCleanupText = text
            let started = ContinuousClock.now
            defer { cleanupSeconds = Self.seconds(since: started) }
            do {
                let cleaned = try await cleaner.clean(text, glossary: glossary, context: context)
                // Re-apply: small models sometimes "fix" CoreLearnly into Core Learnly.
                text = options.vocabulary.apply(to: cleaned)
                cleanedByLLM = true
            } catch {
                cleanupFailure = OllamaErrorMessage.describe(error)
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

extension TranscriptRefiner {
    static func seconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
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
