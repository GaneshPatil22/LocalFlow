import Foundation
import Testing
@testable import DictationCore

// MARK: - Fakes

@MainActor
final class FakeRecorder: AudioRecording {
    var samples: [Float] = []
    var startError: (any Error)?
    private(set) var startCount = 0
    private(set) var cancelCount = 0

    func start() throws {
        if let startError { throw startError }
        startCount += 1
    }
    func stop() -> [Float] { samples }
    func cancel() { cancelCount += 1 }
}

actor FakeTranscriber: Transcribing {
    var result: Result<String, any Error> = .success("Hello SwiftUI")
    var delay: Duration = .zero
    var onTranscribe: (@Sendable () -> Void)?
    private(set) var receivedSampleCounts: [Int] = []
    private(set) var receivedHints: [[String]] = []

    func set(_ result: Result<String, any Error>) { self.result = result }
    func set(delay: Duration) { self.delay = delay }
    func set(onTranscribe: @escaping @Sendable () -> Void) { self.onTranscribe = onTranscribe }

    func transcribe(_ samples: [Float], hints: [String]) async throws -> String {
        receivedSampleCounts.append(samples.count)
        receivedHints.append(hints)
        onTranscribe?()
        if delay > .zero { try? await Task.sleep(for: delay) }
        return try result.get()
    }
}

@MainActor
final class FakeInserter: TextInserting {
    var error: (any Error)?
    private(set) var inserted: [String] = []

    func insert(_ text: String) async throws {
        if let error { throw error }
        inserted.append(text)
    }
}

struct TestError: LocalizedError {
    var errorDescription: String? { "boom" }
}

@MainActor
final class FakeClock {
    var time: TimeInterval = 0
}

// MARK: - DictationController

@MainActor
@Suite("DictationController")
struct DictationControllerTests {
    let recorder = FakeRecorder()
    let transcriber = FakeTranscriber()
    let inserter = FakeInserter()
    let clock = FakeClock()
    let controller: DictationController

    /// One second of a 0.1-amplitude square wave: loud enough to pass the silence gate.
    static let speech: [Float] = (0..<16_000).map { $0 % 2 == 0 ? 0.1 : -0.1 }

    init() {
        let clock = clock
        controller = DictationController(
            recorder: recorder,
            transcriber: transcriber,
            inserter: inserter,
            refiner: TranscriptRefiner(options: RefinementOptions(appendTrailingSpace: false)),
            now: { MainActor.assumeIsolated { clock.time } }
        )
        recorder.samples = Self.speech
    }

    private func holdAndRelease(for seconds: TimeInterval = 1) async {
        controller.handle(.triggerDown)
        clock.time += seconds
        controller.handle(.triggerUp)
        await controller.processingTask?.value
    }

    @Test func happyPathInsertsTranscript() async {
        var phases: [DictationPhase] = []
        controller.onPhaseChange = { phases.append($0) }

        await holdAndRelease()

        #expect(inserter.inserted == ["Hello SwiftUI"])
        #expect(controller.lastTranscript == "Hello SwiftUI")
        #expect(controller.phase == .idle)
        #expect(phases == [.recording, .transcribing, .idle])
        #expect(await transcriber.receivedSampleCounts == [16_000])
    }

    @Test func silenceIsNeverSentToWhisper() async {
        recorder.samples = [Float](repeating: 0, count: 16_000)
        await holdAndRelease()
        #expect(await transcriber.receivedSampleCounts.isEmpty)
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .idle)
    }

    @Test func tooShortClipIsDiscarded() async {
        recorder.samples = Array(Self.speech.prefix(1_000))
        await holdAndRelease()
        #expect(await transcriber.receivedSampleCounts.isEmpty)
    }

    @Test func quickTapCancelsRecording() async {
        await holdAndRelease(for: 0.1)
        #expect(recorder.cancelCount == 1)
        #expect(await transcriber.receivedSampleCounts.isEmpty)
        #expect(controller.phase == .idle)
    }

    @Test func transcriptionErrorSurfacesAndDoesNotPaste() async {
        await transcriber.set(.failure(TestError()))
        await holdAndRelease()
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .failed("boom"))
    }

    @Test func hallucinatedOutputIsNotPasted() async {
        await transcriber.set(.success(" Thanks for watching!"))
        await holdAndRelease()
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .idle)
    }

    @Test func insertionErrorStillKeepsLastTranscript() async {
        inserter.error = InsertionError.secureInputActive
        await holdAndRelease()
        #expect(controller.lastTranscript == "Hello SwiftUI")
        #expect(controller.phase == .failed(InsertionError.secureInputActive.localizedDescription))
    }

    @Test func recorderStartFailureResetsSoNextPressWorks() async {
        recorder.startError = TestError()
        controller.handle(.triggerDown)
        #expect(controller.phase == .failed("boom"))

        recorder.startError = nil
        controller.handle(.triggerUp)
        await holdAndRelease()
        #expect(inserter.inserted == ["Hello SwiftUI"])
    }

    @Test func readinessCheckBlocksRecording() async {
        controller.readinessCheck = { "Model is still loading" }
        controller.handle(.triggerDown)
        #expect(recorder.startCount == 0)
        #expect(controller.phase == .failed("Model is still loading"))
    }

    @Test func escapeWhileTranscribingCancelsAndPastesNothing() async {
        await transcriber.set(delay: .milliseconds(200))
        controller.handle(.triggerDown)
        clock.time += 1
        controller.handle(.triggerUp)
        let task = controller.processingTask
        try? await Task.sleep(for: .milliseconds(20))

        controller.handle(.escape)
        #expect(controller.phase == .idle)
        await task?.value

        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .idle)
        // Ready for the next dictation immediately.
        controller.handle(.triggerDown)
        #expect(controller.phase == .recording)
    }

    @Test func recordsTimingsForEachStage() async {
        let clock = clock
        await transcriber.set(onTranscribe: { @Sendable in Task { @MainActor in clock.time += 0.4 } })
        await transcriber.set(delay: .milliseconds(30))
        var records: [TranscriptRecord] = []
        controller.onTranscript = { records.append($0) }

        await holdAndRelease()

        let timing = try? #require(records.first?.timing)
        #expect(timing?.audioSeconds == 1)
        #expect(timing?.transcribeMs == 400)
        #expect(timing?.cleanupMs == nil)
        #expect(timing?.totalMs == (timing?.transcribeMs ?? 0) + (timing?.refineMs ?? 0) + (timing?.pasteMs ?? 0))
    }

    @Test func handsAudioToRecorderWithMatchingRecordID() async {
        var audio: [(UUID, Int)] = []
        var records: [TranscriptRecord] = []
        controller.onTranscriptAudio = { audio.append(($0, $1.count)) }
        controller.onTranscript = { records.append($0) }

        await holdAndRelease()

        #expect(audio.count == 1)
        #expect(audio.first?.0 == records.first?.id)
        #expect(audio.first?.1 == 16_000)
    }

    @Test func keepsOriginalPreCleanupAndFinalText() async {
        await transcriber.set(.success(" um we built core learnly "))
        controller.refiner = TranscriptRefiner(
            options: RefinementOptions(
                appendTrailingSpace: true,
                vocabulary: CustomVocabulary(entries: [VocabularyEntry(term: "CoreLearnly")]),
                cleanupEnabled: true
            ),
            cleaner: FakeCleaner(result: .success("We built CoreLearnly."))
        )
        var records: [TranscriptRecord] = []
        controller.onTranscript = { records.append($0) }

        await holdAndRelease()

        let record = records.first
        #expect(record?.rawText == "um we built core learnly")
        #expect(record?.preCleanupText == "um we built CoreLearnly")
        #expect(record?.text == "We built CoreLearnly.")
        #expect(record?.cleanedByLLM == true)
        #expect(record?.timing?.cleanupMs != nil)
    }

    @Test func reportsTranscriptRecordEvenWhenPasteFails() async {
        inserter.error = InsertionError.secureInputActive
        var records: [TranscriptRecord] = []
        controller.onTranscript = { records.append($0) }
        await transcriber.set(.success("  core learnly rocks "))
        controller.refiner = TranscriptRefiner(options: RefinementOptions(
            appendTrailingSpace: true,
            vocabulary: CustomVocabulary(entries: [VocabularyEntry(term: "CoreLearnly")])
        ))

        await holdAndRelease()

        #expect(records.count == 1)
        #expect(records.first?.text == "CoreLearnly rocks")
        #expect(records.first?.rawText == "core learnly rocks")
        #expect(records.first?.durationSeconds == 1)
        #expect(records.first?.pasteError == InsertionError.secureInputActive.localizedDescription)
        #expect(controller.phase == .failed(InsertionError.secureInputActive.localizedDescription))
    }

    @Test func canDictateAgainAfterCompletion() async {
        await holdAndRelease()
        await transcriber.set(.success("Second one"))
        await holdAndRelease()
        #expect(inserter.inserted == ["Hello SwiftUI", "Second one"])
    }
}

// MARK: - ClipboardInserter

@MainActor
final class FakePasteboard: PasteboardProtocol {
    private(set) var changeCount = 0
    var items: [PasteboardItemSnapshot] = []

    func snapshot() -> [PasteboardItemSnapshot] { items }

    func restore(_ items: [PasteboardItemSnapshot]) {
        self.items = items
        changeCount += 1
    }

    func writeTransientString(_ text: String) {
        items = [PasteboardItemSnapshot(entries: [PasteboardEntry(type: "public.utf8-plain-text", data: Data(text.utf8))])]
        changeCount += 1
    }

    var string: String? {
        items.first?.entries.first.map { String(decoding: $0.data, as: UTF8.self) }
    }

    /// Simulates the user copying something else.
    func userCopies(_ text: String) {
        writeTransientString(text)
    }
}

@MainActor
@Suite("ClipboardInserter")
struct ClipboardInserterTests {
    let pasteboard = FakePasteboard()
    let original = [
        PasteboardItemSnapshot(entries: [
            PasteboardEntry(type: "public.rtf", data: Data("{\\rtf1 hi}".utf8)),
            PasteboardEntry(type: "public.utf8-plain-text", data: Data("hi".utf8)),
        ]),
        PasteboardItemSnapshot(entries: [PasteboardEntry(type: "public.png", data: Data([0x89, 0x50]))]),
    ]

    @Test func pastesThenRestoresOriginalClipboard() async throws {
        pasteboard.items = original
        var clipboardAtPasteTime: String?
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .zero) {
            clipboardAtPasteTime = pasteboard.string
        }

        try await inserter.insert("dictated")
        await inserter.pendingRestore?.value

        #expect(clipboardAtPasteTime == "dictated")
        #expect(pasteboard.items == original)
    }

    @Test func doesNotRestoreIfClipboardChangedMeanwhile() async throws {
        pasteboard.items = original
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .zero) {
            pasteboard.userCopies("user copied this")
        }

        try await inserter.insert("dictated")
        await inserter.pendingRestore?.value

        #expect(pasteboard.string == "user copied this")
    }

    @Test func failedPasteLeavesTranscriptOnClipboard() async {
        pasteboard.items = original
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .zero) {
            throw InsertionError.accessibilityNotGranted
        }

        await #expect(throws: InsertionError.accessibilityNotGranted) {
            try await inserter.insert("dictated")
        }
        #expect(pasteboard.string == "dictated")
    }

    @Test func emptyClipboardIsRestoredAsEmpty() async throws {
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .zero) {}
        try await inserter.insert("dictated")
        await inserter.pendingRestore?.value
        #expect(pasteboard.items.isEmpty)
    }

    @Test func insertReturnsBeforeRestore() async throws {
        pasteboard.items = original
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .seconds(5)) {}
        try await inserter.insert("dictated")
        // Returned immediately after ⌘V: the transcript is still on the clipboard.
        #expect(pasteboard.string == "dictated")
        inserter.pendingRestore?.cancel()
    }

    @Test func backToBackDictationsRestoreTheUsersClipboard() async throws {
        pasteboard.items = original
        let inserter = ClipboardInserter(pasteboard: pasteboard, restoreDelay: .milliseconds(100)) {}
        try await inserter.insert("first")
        try await inserter.insert("second") // before the first restore fired
        await inserter.pendingRestore?.value
        #expect(pasteboard.items == original)
    }
}
