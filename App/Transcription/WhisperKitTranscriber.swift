import DictationCore
import Foundation
@preconcurrency import WhisperKit

enum TranscriberError: LocalizedError {
    case notLoaded

    var errorDescription: String? { "The Whisper model isn't loaded yet." }
}

/// Owns the WhisperKit instance. Kept resident after loading so each dictation only pays inference cost.
actor WhisperKitTranscriber: Transcribing {
    private var whisperKit: WhisperKit?
    private var language = "en"

    func setLanguage(_ language: String) {
        self.language = language
    }

    func load(modelFolder: URL) async throws {
        whisperKit = nil
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        // Warm-up pass so the first real dictation doesn't pay for lazy graph/kernel setup.
        _ = try? await kit.transcribe(audioArray: [Float](repeating: 0, count: 16_000), decodeOptions: decodingOptions())
        whisperKit = kit
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let whisperKit else { throw TranscriberError.notLoaded }
        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: decodingOptions())
        return results.map(\.text).joined(separator: " ")
    }

    private func decodingOptions() -> DecodingOptions {
        DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: true,     // forces the language token; skips language detection
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            suppressBlank: true
        )
    }
}
