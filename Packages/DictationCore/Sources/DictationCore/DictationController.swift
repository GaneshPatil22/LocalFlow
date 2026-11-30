import Foundation
import Observation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case recording
    case transcribing
    /// Voice edit: applying the spoken instruction to the selected text.
    case editing
    case failed(String)
}

/// Which hotkey started the recording.
public enum DictationMode: Equatable, Sendable {
    /// Speech becomes text at the cursor.
    case dictate
    /// Speech is an instruction applied to the selected text.
    case edit
}

public enum VoiceEditError: Error, Equatable, LocalizedError {
    case noSelection
    case unavailable
    case emptyInstruction

    public var errorDescription: String? {
        switch self {
        case .noSelection: "Select the text you want to change first, then hold the edit key and say what to do."
        case .unavailable: "Voice editing needs Ollama. Use Settings › AI Cleanup › Set Up Automatically."
        case .emptyInstruction: "Didn't catch an instruction. Try again, e.g. “make it shorter”."
        }
    }
}

/// Orchestrates hotkey → record → transcribe → refine → insert.
/// All collaborators are protocols so the whole flow is unit-testable with fakes.
@MainActor
@Observable
public final class DictationController {
    public private(set) var phase: DictationPhase = .idle
    public private(set) var lastTranscript: String?
    /// The in-flight transcription, exposed so tests (and the app) can await it.
    public private(set) var processingTask: Task<Void, Never>?

    /// Swappable at runtime when settings change (vocabulary, cleanup, language).
    @ObservationIgnored public var refiner: TranscriptRefiner
    /// Called on every phase change (drives the floating indicator and sound cues).
    @ObservationIgnored public var onPhaseChange: ((DictationPhase) -> Void)?
    /// Called once per transcript after the paste attempt (also when pasting failed), with timings.
    @ObservationIgnored public var onTranscript: ((TranscriptRecord) -> Void)?
    /// Called right before `onTranscript` with that record's id and the 16 kHz audio it was made from.
    @ObservationIgnored public var onTranscriptAudio: ((UUID, [Float]) -> Void)?
    /// Returns a user-facing reason why recording can't start right now (e.g. model still loading), or nil.
    @ObservationIgnored public var readinessCheck: (() -> String?)?
    /// Where the text is going, resolved when the key is released (the frontmost app then).
    @ObservationIgnored public var contextProvider: (() -> DictationContext)?
    /// Voice editing collaborators; editing is unavailable when either is nil.
    @ObservationIgnored public var selectionReader: (any SelectionReading)?
    @ObservationIgnored public var editor: (any TextEditing)?
    /// The mode of the current or last recording.
    public private(set) var activeMode: DictationMode = .dictate

    /// Below this RMS the clip is treated as silence and never sent to Whisper (avoids hallucinations).
    @ObservationIgnored public var minimumSpeechRMS: Float = 0.002
    /// Clips shorter than this (in samples at 16 kHz) are discarded.
    @ObservationIgnored public var minimumSampleCount = 16_000 / 4

    @ObservationIgnored private var machine: HotkeyStateMachine
    @ObservationIgnored private let recorder: any AudioRecording
    @ObservationIgnored private let transcriber: any Transcribing
    @ObservationIgnored private let inserter: any TextInserting
    @ObservationIgnored private let now: () -> TimeInterval
    /// Incremented per transcription so a cancelled one can't touch state owned by a newer one.
    @ObservationIgnored private var generation = 0

    public init(
        recorder: any AudioRecording,
        transcriber: any Transcribing,
        inserter: any TextInserting,
        refiner: TranscriptRefiner = TranscriptRefiner(),
        minimumHold: TimeInterval = 0.25,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.recorder = recorder
        self.transcriber = transcriber
        self.inserter = inserter
        self.refiner = refiner
        self.machine = HotkeyStateMachine(minimumHold: minimumHold)
        self.now = now
    }

    public func handle(_ event: HotkeyEvent, mode: DictationMode = .dictate) {
        // While one key is recording or busy, the other key's presses and releases are ignored.
        if event != .escape, machine.state != .idle, mode != activeMode { return }
        switch machine.handle(event, at: now()) {
        case .none:
            break

        case .startRecording:
            activeMode = mode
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
            let releasedAt = now()
            let samples = recorder.stop()
            let context = contextProvider?() ?? DictationContext()
            generation += 1
            let current = generation
            if activeMode == .edit {
                processingTask = Task { await self.processEdit(samples, context: context, releasedAt: releasedAt, generation: current) }
            } else {
                processingTask = Task { await self.process(samples, context: context, releasedAt: releasedAt, generation: current) }
            }

        case .cancelProcessing:
            generation += 1
            processingTask?.cancel()
            setPhase(.idle)
        }
    }

    private func process(_ samples: [Float], context: DictationContext, releasedAt: TimeInterval, generation current: Int) async {
        var isCurrent: Bool { current == generation && !Task.isCancelled }
        defer { if current == generation { machine.finishProcessing() } }

        guard samples.count >= minimumSampleCount, AudioMath.rms(samples) >= minimumSpeechRMS else {
            setPhase(.idle)
            return
        }

        setPhase(.transcribing)
        let raw: String
        do {
            raw = try await transcriber.transcribe(samples, hints: context.screenTerms)
        } catch {
            if isCurrent { setPhase(.failed(error.localizedDescription)) }
            return
        }
        guard isCurrent else { return }
        let transcribedAt = now()

        guard let refined = await refiner.refine(raw, context: context) else {
            if isCurrent { setPhase(.idle) }
            return
        }
        guard isCurrent else { return }
        let refinedAt = now()
        lastTranscript = refined.text

        var pasteError: String?
        do {
            try await inserter.insert(refined.text)
        } catch {
            pasteError = error.localizedDescription
        }
        let pastedAt = now()

        let cleanupMs = refined.cleanupSeconds.map { Self.ms($0) }
        var record = TranscriptRecord(
            text: refined.text.trimmingCharacters(in: .whitespaces),
            rawText: refined.raw.trimmingCharacters(in: .whitespacesAndNewlines),
            preCleanupText: refined.preCleanupText,
            cleanedByLLM: refined.cleanedByLLM,
            cleanupFailure: refined.cleanupFailure,
            pasteError: pasteError,
            durationSeconds: Double(samples.count) / 16_000,
            timing: DictationTiming(
                audioSeconds: Double(samples.count) / 16_000,
                transcribeMs: Self.ms(transcribedAt - releasedAt),
                refineMs: max(0, Self.ms(refinedAt - transcribedAt) - (cleanupMs ?? 0)),
                cleanupMs: cleanupMs,
                pasteMs: Self.ms(pastedAt - refinedAt),
                totalMs: Self.ms(pastedAt - releasedAt)
            )
        )
        record.targetApp = context.bundleID
        record.appCategory = context.bundleID == nil ? nil : context.category.rawValue
        record.style = refined.styleApplied ? context.style.rawValue : nil
        onTranscriptAudio?(record.id, samples)
        onTranscript?(record)

        if let pasteError {
            setPhase(.failed(pasteError))
        } else {
            setPhase(.idle)
        }
    }

    /// Voice edit: transcribe the instruction, read the selection, rewrite it, paste over it.
    private func processEdit(_ samples: [Float], context: DictationContext, releasedAt: TimeInterval, generation current: Int) async {
        var isCurrent: Bool { current == generation && !Task.isCancelled }
        defer { if current == generation { machine.finishProcessing() } }

        guard samples.count >= minimumSampleCount, AudioMath.rms(samples) >= minimumSpeechRMS else {
            setPhase(.idle)
            return
        }
        guard let selectionReader, let editor else {
            setPhase(.failed(VoiceEditError.unavailable.localizedDescription))
            return
        }

        setPhase(.transcribing)
        let raw: String
        do {
            raw = try await transcriber.transcribe(samples)
        } catch {
            if isCurrent { setPhase(.failed(error.localizedDescription)) }
            return
        }
        guard isCurrent else { return }
        let transcribedAt = now()
        guard let instruction = refiner.refineInstruction(raw), !instruction.isEmpty else {
            setPhase(.failed(VoiceEditError.emptyInstruction.localizedDescription))
            return
        }

        guard let selection = await selectionReader.selectedText(), !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if isCurrent { setPhase(.failed(VoiceEditError.noSelection.localizedDescription)) }
            return
        }
        guard isCurrent else { return }

        setPhase(.editing)
        let editStarted = now()
        let edited: String
        do {
            var editContext = context
            editContext.screenTerms = refiner.options.vocabulary.terms
            edited = refiner.options.vocabulary.apply(to: try await editor.edit(selection, instruction: instruction, context: editContext))
        } catch {
            if isCurrent { setPhase(.failed("Edit failed: " + OllamaErrorMessage.describe(error))) }
            return
        }
        guard isCurrent else { return }
        let editedAt = now()
        lastTranscript = edited

        var pasteError: String?
        do {
            try await inserter.insert(edited)
        } catch {
            pasteError = error.localizedDescription
        }
        let pastedAt = now()

        var record = TranscriptRecord(
            text: edited,
            rawText: instruction,
            cleanedByLLM: true,
            pasteError: pasteError,
            durationSeconds: Double(samples.count) / 16_000,
            timing: DictationTiming(
                audioSeconds: Double(samples.count) / 16_000,
                transcribeMs: Self.ms(transcribedAt - releasedAt),
                refineMs: Self.ms(editStarted - transcribedAt),
                cleanupMs: Self.ms(editedAt - editStarted),
                pasteMs: Self.ms(pastedAt - editedAt),
                totalMs: Self.ms(pastedAt - releasedAt)
            )
        )
        record.targetApp = context.bundleID
        record.appCategory = context.bundleID == nil ? nil : context.category.rawValue
        record.mode = "edit"
        record.sourceText = selection
        onTranscriptAudio?(record.id, samples)
        onTranscript?(record)
        setPhase(pasteError.map { .failed($0) } ?? .idle)
    }

    private static func ms(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }

    private func setPhase(_ newPhase: DictationPhase) {
        phase = newPhase
        onPhaseChange?(newPhase)
    }
}
