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
    func transcribe(_ samples: [Float]) async throws -> String
}

/// Puts text into the currently focused app.
@MainActor
public protocol TextInserting: AnyObject {
    func insert(_ text: String) async throws
}
