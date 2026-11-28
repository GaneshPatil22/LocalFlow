import Foundation
import Observation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case recording
    case transcribing
    case failed(String)
}

/// Orchestrates hotkey → record → transcribe → post-process → insert.
/// All collaborators are protocols so the whole flow is unit-testable with fakes.
@MainActor
@Observable
public final class DictationController {
    public private(set) var phase: DictationPhase = .idle
    public private(set) var lastTranscript: String?
    /// The in-flight transcription, exposed so tests (and the app) can await it.
    public private(set) var processingTask: Task<Void, Never>?

    @ObservationIgnored public var postProcessor: TranscriptPostProcessor
    /// Called on every phase change (drives the floating indicator).
    @ObservationIgnored public var onPhaseChange: ((DictationPhase) -> Void)?
    /// Returns a user-facing reason why recording can't start right now (e.g. model still loading), or nil.
    @ObservationIgnored public var readinessCheck: (() -> String?)?

    /// Below this RMS the clip is treated as silence and never sent to Whisper (avoids hallucinations).
    @ObservationIgnored public var minimumSpeechRMS: Float = 0.002
    /// Clips shorter than this (in samples at 16 kHz) are discarded.
    @ObservationIgnored public var minimumSampleCount = 16_000 / 4

    @ObservationIgnored private var machine: HotkeyStateMachine
    @ObservationIgnored private let recorder: any AudioRecording
    @ObservationIgnored private let transcriber: any Transcribing
    @ObservationIgnored private let inserter: any TextInserting
    @ObservationIgnored private let now: () -> TimeInterval

    public init(
        recorder: any AudioRecording,
        transcriber: any Transcribing,
        inserter: any TextInserting,
        postProcessor: TranscriptPostProcessor = TranscriptPostProcessor(),
        minimumHold: TimeInterval = 0.25,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.recorder = recorder
        self.transcriber = transcriber
        self.inserter = inserter
        self.postProcessor = postProcessor
        self.machine = HotkeyStateMachine(minimumHold: minimumHold)
        self.now = now
    }

    public func handle(_ event: HotkeyEvent) {
        switch machine.handle(event, at: now()) {
        case .none:
            break

        case .startRecording:
            if let reason = readinessCheck?() {
                machine.reset()
                setPhase(.failed(reason))
                return
            }
            do {
                try recorder.start()
                setPhase(.recording)
            } catch {
                machine.reset()
                setPhase(.failed(error.localizedDescription))
            }

        case .cancelRecording:
            recorder.cancel()
            setPhase(.idle)

        case .stopAndTranscribe:
            let samples = recorder.stop()
            processingTask = Task { await self.process(samples) }
        }
    }

    private func process(_ samples: [Float]) async {
        defer { machine.finishProcessing() }

        guard samples.count >= minimumSampleCount, AudioMath.rms(samples) >= minimumSpeechRMS else {
            setPhase(.idle)
            return
        }

        setPhase(.transcribing)
        do {
            let raw = try await transcriber.transcribe(samples)
            guard let text = postProcessor.process(raw) else {
                setPhase(.idle)
                return
            }
            lastTranscript = text
            try await inserter.insert(text)
            setPhase(.idle)
        } catch {
            setPhase(.failed(error.localizedDescription))
        }
    }

    private func setPhase(_ newPhase: DictationPhase) {
        phase = newPhase
        onPhaseChange?(newPhase)
    }
}
