import Foundation

/// The physical key that is held to dictate.
public enum HotkeyTrigger: String, Codable, CaseIterable, Sendable, Identifiable {
    case rightOption
    case fn

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option (⌥)"
        case .fn: "Fn / Globe (🌐)"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    /// WhisperKit's recommended default for M-series Macs: whisper large-v3 turbo (v20240930), ~626 MB, multilingual.
    public static let defaultModelVariant = "openai_whisper-large-v3-v20240930_626MB"

    public var hotkey: HotkeyTrigger = .rightOption
    public var modelVariant: String = AppSettings.defaultModelVariant
    /// Whisper language code ("en", "hi"). Passed straight to the decoder.
    public var language: String = "en"
    /// Appends a space after each insertion so consecutive dictations don't run together.
    public var appendTrailingSpace: Bool = true

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case hotkey, modelVariant, language, appendTrailingSpace
    }

    /// Tolerant decoding: missing or unknown values fall back to defaults instead of wiping all settings.
    public init(from decoder: any Decoder) throws {
        let defaults = AppSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = (try? container.decodeIfPresent(HotkeyTrigger.self, forKey: .hotkey)) ?? defaults.hotkey
        modelVariant = (try? container.decodeIfPresent(String.self, forKey: .modelVariant)) ?? defaults.modelVariant
        language = (try? container.decodeIfPresent(String.self, forKey: .language)) ?? defaults.language
        appendTrailingSpace = (try? container.decodeIfPresent(Bool.self, forKey: .appendTrailingSpace)) ?? defaults.appendTrailingSpace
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
