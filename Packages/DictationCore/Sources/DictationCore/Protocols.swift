import Foundation

/// Captures microphone audio as 16 kHz mono Float32 samples.
@MainActor
public protocol AudioRecording: AnyObject {
    func start() throws
    /// Stops capture and returns everything recorded since `start()`.
    func stop() -> [Float]
    /// Stops capture and discards the audio.
    func cancel()
}

/// Speech-to-text on 16 kHz mono samples.
public protocol Transcribing: Sendable {
    /// `hints` are extra terms (e.g. names on screen) to bias spelling for this one transcription.
    func transcribe(_ samples: [Float], hints: [String]) async throws -> String
}

public extension Transcribing {
    func transcribe(_ samples: [Float]) async throws -> String {
        try await transcribe(samples, hints: [])
    }
}

/// Reads the text currently selected in the focused app (for voice editing).
@MainActor
public protocol SelectionReading: AnyObject {
    func selectedText() async -> String?
}

/// Applies a natural-language instruction to a piece of text ("make it shorter", "translate to Hindi").
public protocol TextEditing: Sendable {
    func edit(_ text: String, instruction: String, context: DictationContext) async throws -> String
}

/// Puts text into the currently focused app.
@MainActor
public protocol TextInserting: AnyObject {
    func insert(_ text: String) async throws
}
