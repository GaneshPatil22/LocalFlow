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
    private var languageMode: LanguageMode = .english
    private var promptText: String?
    private var promptTokens: [Int]?

    /// - Parameter prompt: Vocabulary glossary used to bias decoding toward the user's terms, or nil.
    func configure(languageMode: LanguageMode, prompt: String?) {
        self.languageMode = languageMode
        self.promptText = prompt
        updatePromptTokens()
    }

    func load(modelFolder: URL, tokenizerFolder: URL) async throws {
        whisperKit = nil
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        whisperKit = kit
        updatePromptTokens()
        // Warm-up pass so the first real dictation doesn't pay for lazy graph/kernel setup.
        _ = try? await kit.transcribe(audioArray: [Float](repeating: 0, count: 16_000), decodeOptions: decodingOptions())
    }

    func unload() {
        whisperKit = nil
    }

    func transcribe(_ samples: [Float], hints: [String]) async throws -> String {
        guard let whisperKit else { throw TranscriberError.notLoaded }
        var options = decodingOptions()
        if !hints.isEmpty, let tokens = promptTokens(hints: hints) {
            options.promptTokens = tokens
        }
        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: options)
        return results
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Loads an audio file as 16 kHz mono samples (diagnostics only).
    func loadAudio(path: String) throws -> [Float] {
        try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
    }

    /// Screen terms first (most relevant to this dictation), then the vocabulary glossary, kept short:
    /// long prompts can make Whisper drift or insert prompt words.
    private func promptTokens(hints: [String]) -> [Int]? {
        guard let tokenizer = whisperKit?.tokenizer else { return nil }
        var text = hints.joined(separator: ", ")
        if let promptText { text += ", " + promptText }
        if text.count > 300 {
            text = String(text.prefix(300))
            if let comma = text.lastIndex(of: ",") { text = String(text[..<comma]) }
        }
        let begin = tokenizer.specialTokens.specialTokenBegin
        let tokens = tokenizer.encode(text: " " + text).filter { $0 < begin }
        return tokens.isEmpty ? nil : tokens
    }

    private func updatePromptTokens() {
        guard let tokenizer = whisperKit?.tokenizer, let promptText else {
            promptTokens = nil
            return
        }
        let begin = tokenizer.specialTokens.specialTokenBegin
        let tokens = tokenizer.encode(text: " " + promptText).filter { $0 < begin }
        promptTokens = tokens.isEmpty ? nil : tokens
    }

    private func decodingOptions() -> DecodingOptions {
        let detect = languageMode.whisperLanguage == nil
        return DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: languageMode.whisperLanguage,
            temperature: 0,
            usePrefillPrompt: true,     // with a language set, forces it and skips detection
            detectLanguage: detect,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            promptTokens: promptTokens,
            suppressBlank: true,
            // Recordings longer than Whisper's 30 s window are split at pauses (energy VAD) and the
            // chunks decoded in parallel. Without this, WhisperKit cuts blindly every 30 s, which can
            // drop words that straddle the boundary.
            concurrentWorkerCount: 4,
            chunkingStrategy: .vad
        )
    }
}
