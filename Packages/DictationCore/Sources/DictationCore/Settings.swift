import Foundation

/// The physical key that is held to dictate.
public enum HotkeyTrigger: String, Codable, CaseIterable, Sendable, Identifiable {
    case rightOption
    case fn
    case rightCommand
    case rightControl

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option (⌥)"
        case .fn: "Fn / Globe (🌐)"
        case .rightCommand: "Right Command (⌘)"
        case .rightControl: "Right Control (⌃)"
        }
    }

    public var shortName: String {
        switch self {
        case .rightOption: "Right ⌥"
        case .fn: "Fn"
        case .rightCommand: "Right ⌘"
        case .rightControl: "Right ⌃"
        }
    }
}

/// What language the user speaks and how the output should be written.
public enum LanguageMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case english
    case hindi
    /// Hindi/English mix, written in Latin script ("kal meeting hai na?").
    case hinglish
    case auto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: "English"
        case .hindi: "Hindi (देवनागरी)"
        case .hinglish: "Hinglish (Roman script, experimental)"
        case .auto: "Auto-detect"
        }
    }

    /// Language code forced on the Whisper decoder; nil means detect.
    public var whisperLanguage: String? {
        switch self {
        case .english: "en"
        case .hindi, .hinglish: "hi"
        case .auto: nil
        }
    }

    /// Whisper writes Hindi in Devanagari; Hinglish mode transliterates to Latin script.
    public var transliteratesToLatin: Bool { self == .hinglish }
}

public struct VocabularyEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// The exact spelling to output, e.g. "CoreLearnly".
    public var term: String
    /// Extra mis-hearings to map to `term`, e.g. "core learning". Spacing/casing variants are automatic.
    public var aliases: [String]

    public init(id: UUID = UUID(), term: String, aliases: [String] = []) {
        self.id = id
        self.term = term
        self.aliases = aliases
    }

    private enum CodingKeys: String, CodingKey { case id, term, aliases }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        term = try container.decode(String.self, forKey: .term)
        aliases = (try? container.decode([String].self, forKey: .aliases)) ?? []
    }
}

public struct CleanupSettings: Codable, Equatable, Sendable {
    public var enabled = false
    public var model = CleanupSettings.recommendedModel
    public var endpoint = "http://127.0.0.1:11434"
    /// Hard cap; after this the raw transcript is pasted instead.
    public var timeoutSeconds: Double = 3
    /// How long Ollama keeps the model in memory after the last request. 0 = unload right after each use.
    public var keepLoadedMinutes = 5

    public static let keepLoadedChoices = [0, 1, 5, 15, 30]

    /// Ollama `keep_alive` value.
    public var keepAlive: String { "\(max(0, keepLoadedMinutes))m" }

    /// Handles self-corrections and formatting; qwen2.5:3b is faster but only removes fillers reliably.
    public static let recommendedModel = "qwen2.5:7b"

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, model, endpoint, timeoutSeconds, keepLoadedMinutes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CleanupSettings()
        enabled = c.value(.enabled, default: d.enabled)
        model = c.value(.model, default: d.model)
        endpoint = c.value(.endpoint, default: d.endpoint)
        timeoutSeconds = c.value(.timeoutSeconds, default: d.timeoutSeconds)
        keepLoadedMinutes = c.value(.keepLoadedMinutes, default: d.keepLoadedMinutes)
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    /// WhisperKit's recommended default for M-series Macs: whisper large-v3 turbo (v20240930), ~626 MB, multilingual.
    public static let defaultModelVariant = "openai_whisper-large-v3-v20240930_626MB"

    public static let defaultVocabulary: [VocabularyEntry] = [
        "SwiftUI", "UIKit", "Xcode", "CoreLearnly", "Swift Pune", "Kubernetes", "WhisperKit", "Ollama", "iOS", "macOS",
    ].map { VocabularyEntry(term: $0) }

    public var hotkey: HotkeyTrigger = .rightOption
    public var modelVariant: String = AppSettings.defaultModelVariant
    public var languageMode: LanguageMode = .english
    /// Appends a space after each insertion so consecutive dictations don't run together.
    public var appendTrailingSpace = true
    public var soundEffects = true
    /// Core Audio device UID; nil = system default input.
    public var inputDeviceUID: String?
    public var vocabulary: [VocabularyEntry] = AppSettings.defaultVocabulary
    /// Feed vocabulary terms to Whisper as a prompt (in addition to deterministic replacement).
    public var biasWhisperWithVocabulary = true
    public var cleanup = CleanupSettings()
    public var hasCompletedOnboarding = false
    /// Keep a local log of every dictation (all text versions + timings) for tuning and latency tracking.
    public var keepDictationLog = true
    /// Save the audio of dictations still in recent history (last 20) so they can be replayed and debugged.
    public var keepRecordings = true
    /// Collapse stutters like "the the" without needing the AI.
    public var removeRepeatedWords = true
    /// Writing style per app category, plus per-app category overrides.
    public var styles = StyleSettings()
    public var snippets: [Snippet] = []
    /// Watch the text field after pasting and suggest vocabulary from the corrections you make.
    public var learnFromCorrections = true
    public var vocabularySuggestions: [VocabularySuggestion] = []
    /// Suggestion ids the user dismissed, so they aren't offered again.
    public var dismissedSuggestions: [String] = []
    /// Apple's voice processing on the microphone: noise suppression and automatic gain.
    public var noiseSuppression = false
    /// Hold `editHotkey` with text selected and say what to change ("make it shorter").
    public var voiceEditingEnabled = true
    public var editHotkey: HotkeyTrigger = .rightCommand
    /// Translate every dictation into this language (a `TranslationLanguage` name). nil = off.
    public var translateTo: String?
    /// Read the text around the cursor and hint its names and terms to Whisper and the AI.
    public var useScreenContext = true

    /// The edit hotkey, unless it collides with the dictation hotkey.
    public var effectiveEditHotkey: HotkeyTrigger? {
        voiceEditingEnabled && editHotkey != hotkey ? editHotkey : nil
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case hotkey, modelVariant, languageMode, appendTrailingSpace, soundEffects, inputDeviceUID
        case vocabulary, biasWhisperWithVocabulary, cleanup, hasCompletedOnboarding, keepDictationLog, keepRecordings
        case removeRepeatedWords, styles, snippets, learnFromCorrections, vocabularySuggestions, dismissedSuggestions, noiseSuppression
        case voiceEditingEnabled, editHotkey, translateTo, useScreenContext
    }

    /// Tolerant decoding: missing or invalid values fall back to defaults instead of wiping all settings.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        hotkey = c.value(.hotkey, default: d.hotkey)
        modelVariant = c.value(.modelVariant, default: d.modelVariant)
        languageMode = c.value(.languageMode, default: d.languageMode)
        appendTrailingSpace = c.value(.appendTrailingSpace, default: d.appendTrailingSpace)
        soundEffects = c.value(.soundEffects, default: d.soundEffects)
        inputDeviceUID = try? c.decodeIfPresent(String.self, forKey: .inputDeviceUID)
        vocabulary = c.value(.vocabulary, default: d.vocabulary)
        biasWhisperWithVocabulary = c.value(.biasWhisperWithVocabulary, default: d.biasWhisperWithVocabulary)
        cleanup = c.value(.cleanup, default: d.cleanup)
        hasCompletedOnboarding = c.value(.hasCompletedOnboarding, default: d.hasCompletedOnboarding)
        keepDictationLog = c.value(.keepDictationLog, default: d.keepDictationLog)
        keepRecordings = c.value(.keepRecordings, default: d.keepRecordings)
        removeRepeatedWords = c.value(.removeRepeatedWords, default: d.removeRepeatedWords)
        styles = c.value(.styles, default: d.styles)
        snippets = c.value(.snippets, default: d.snippets)
        learnFromCorrections = c.value(.learnFromCorrections, default: d.learnFromCorrections)
        vocabularySuggestions = c.value(.vocabularySuggestions, default: d.vocabularySuggestions)
        dismissedSuggestions = c.value(.dismissedSuggestions, default: d.dismissedSuggestions)
        noiseSuppression = c.value(.noiseSuppression, default: d.noiseSuppression)
        voiceEditingEnabled = c.value(.voiceEditingEnabled, default: d.voiceEditingEnabled)
        editHotkey = c.value(.editHotkey, default: d.editHotkey)
        translateTo = try? c.decodeIfPresent(String.self, forKey: .translateTo)
        useScreenContext = c.value(.useScreenContext, default: d.useScreenContext)
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? defaultValue
    }
}

/// Persists `AppSettings` as JSON in `UserDefaults`.
public final class SettingsStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "settings.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return settings
    }

    public func save(_ settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}
