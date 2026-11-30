import Foundation
import Testing
@testable import DictationCore

@MainActor
final class FakeSelectionReader: SelectionReading {
    var selection: String?
    func selectedText() async -> String? { selection }
}

actor FakeEditor: TextEditing {
    var result: Result<String, any Error> = .success("EDITED")
    private(set) var calls: [(text: String, instruction: String)] = []

    func set(_ result: Result<String, any Error>) { self.result = result }

    func edit(_ text: String, instruction: String, context: DictationContext) async throws -> String {
        calls.append((text, instruction))
        return try result.get()
    }
}

@MainActor
@Suite("Voice editing")
struct VoiceEditControllerTests {
    let recorder = FakeRecorder()
    let transcriber = FakeTranscriber()
    let inserter = FakeInserter()
    let clock = FakeClock()
    let selection = FakeSelectionReader()
    let editor = FakeEditor()
    let controller: DictationController

    init() {
        let clock = clock
        controller = DictationController(
            recorder: recorder, transcriber: transcriber, inserter: inserter,
            refiner: TranscriptRefiner(options: RefinementOptions(appendTrailingSpace: true)),
            now: { MainActor.assumeIsolated { clock.time } }
        )
        recorder.samples = DictationControllerTests.speech
        controller.selectionReader = selection
        controller.editor = editor
    }

    private func holdAndRelease(_ mode: DictationMode) async {
        controller.handle(.triggerDown, mode: mode)
        clock.time += 1
        controller.handle(.triggerUp, mode: mode)
        await controller.processingTask?.value
    }

    @Test func editReplacesSelectionWithoutTrailingSpace() async {
        await transcriber.set(.success(" Make it shorter. "))
        selection.selection = "A very long sentence that goes on."
        var phases: [DictationPhase] = []
        var records: [TranscriptRecord] = []
        controller.onPhaseChange = { phases.append($0) }
        controller.onTranscript = { records.append($0) }

        await holdAndRelease(.edit)

        #expect(inserter.inserted == ["EDITED"])
        #expect(phases == [.recording, .transcribing, .editing, .idle])
        let calls = await editor.calls
        #expect(calls.first?.text == "A very long sentence that goes on.")
        #expect(calls.first?.instruction == "Make it shorter.")
        #expect(records.first?.mode == "edit")
        #expect(records.first?.sourceText == "A very long sentence that goes on.")
        #expect(records.first?.rawText == "Make it shorter.")
    }

    @Test func editWithOllamaDownExplainsTheFix() async {
        await transcriber.set(.success("Make it shorter."))
        selection.selection = "Some long text"
        await editor.set(.failure(URLError(.cannotConnectToHost)))
        await holdAndRelease(.edit)
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .failed("Edit failed: " + OllamaErrorMessage.notRunning))
    }

    @Test func editWithoutSelectionFailsAndPastesNothing() async {
        selection.selection = nil
        await holdAndRelease(.edit)
        #expect(inserter.inserted.isEmpty)
        #expect(controller.phase == .failed(VoiceEditError.noSelection.localizedDescription))
        #expect(await editor.calls.isEmpty)
    }

    @Test func editFailureKeepsSelectionUntouched() async {
        selection.selection = "Hello"
        await editor.set(.failure(CleanupError.timedOut))
        await holdAndRelease(.edit)
        #expect(inserter.inserted.isEmpty)
        if case .failed = controller.phase {} else { Issue.record("expected failure") }
    }

    @Test func editUnavailableWithoutEditor() async {
        controller.editor = nil
        selection.selection = "Hello"
        await holdAndRelease(.edit)
        #expect(controller.phase == .failed(VoiceEditError.unavailable.localizedDescription))
    }

    @Test func otherKeyIsIgnoredWhileRecording() async {
        controller.handle(.triggerDown, mode: .dictate)
        controller.handle(.triggerUp, mode: .edit)   // the edit key's release must not stop dictation
        #expect(controller.phase == .recording)
        clock.time += 1
        controller.handle(.triggerUp, mode: .dictate)
        await controller.processingTask?.value
        #expect(inserter.inserted == ["Hello SwiftUI "])
        #expect(await editor.calls.isEmpty)
    }

    @Test func dictationPassesScreenTermsToWhisper() async {
        controller.contextProvider = { DictationContext(screenTerms: ["Shayaan", "CoreLearnly"]) }
        await holdAndRelease(.dictate)
        #expect(await transcriber.receivedHints == [["Shayaan", "CoreLearnly"]])
    }
}

@Suite("Translation and screen context")
struct TranslationAndContextTests {
    @Test func translatesInsteadOfCleaning() async {
        let editor = FakeEditor()
        await editor.set(.success("Let's call tomorrow."))
        let refiner = TranscriptRefiner(
            options: RefinementOptions(appendTrailingSpace: false, cleanupEnabled: true, translateTo: "English"),
            cleaner: FakeCleaner(result: .failure(CleanupError.timedOut)),
            translator: editor
        )
        let result = await refiner.refine("um kal call karte hain")
        #expect(result?.text == "Let's call tomorrow.")
        #expect(result?.cleanedByLLM == true)
        #expect(result?.preCleanupText == "um kal call karte hain")
        #expect(await editor.calls.first?.instruction.contains("translate to English") == true)
    }

    @Test func translationFailureFallsBackToOriginal() async {
        let editor = FakeEditor()
        await editor.set(.failure(CleanupError.timedOut))
        let refiner = TranscriptRefiner(options: RefinementOptions(appendTrailingSpace: false, translateTo: "Hindi"), translator: editor)
        let result = await refiner.refine("hello there")
        #expect(result?.text == "hello there")
        #expect(result?.cleanupFailure?.hasPrefix("Translation skipped") == true)
    }

    @Test func extractsUnusualTermsNearestFirst() {
        let before = "Hey, can you check the Kubectl config for Shayaan's CoreLearnly build on the M2 machine? The API is down. Thanks"
        let terms = ScreenContext.terms(before: before, after: "Also ping Priya.", exclude: ["corelearnly"])
        #expect(terms == ["API", "M2", "Shayaan's", "Kubectl", "Priya"])
    }

    @Test func ignoresSentenceStartsLinksAndCommonWords() {
        let terms = ScreenContext.terms(before: "The build is ready. Monday works. See https://Example.com or mail@Me.com. I am OK.")
        #expect(terms.isEmpty)
    }

    @Test func limitsTerms() {
        let text = (1...30).map { "use Term\($0)x" }.joined(separator: " ")
        #expect(ScreenContext.terms(before: text, limit: 5).count == 5)
    }

    @Test func editRequestCarriesInstructionAndText() async throws {
        let loader = RecordingLoader()
        let cleaner = OllamaCleaner(endpoint: URL(string: "http://127.0.0.1:11434")!, model: "m", loader: loader)
        _ = try await cleaner.edit("The room is 12.", instruction: "the room is 14", context: DictationContext(screenTerms: ["Shayaan"]))
        let body = try #require(await loader.lastBody)
        #expect(body.contains("<text>The room is 12."))
        #expect(body.contains("<instruction>the room is 14"))
        #expect(body.contains("Shayaan"))
    }
}

@Suite("Edit hotkey")
struct EditHotkeyTests {
    @Test func decodesRightCommandAndControl() {
        var command = HotkeyDecoder(trigger: .rightCommand)
        #expect(command.flagsChanged(keyCode: 54, flags: 0x0010_0010) == .triggerDown)
        #expect(command.keyDown(keyCode: 8) == .otherKey) // ⌘C is a shortcut, not an edit
        #expect(command.flagsChanged(keyCode: 54, flags: 0) == .triggerUp)
        #expect(command.flagsChanged(keyCode: 55, flags: 0x0010_0008) == nil) // left ⌘ ignored

        var control = HotkeyDecoder(trigger: .rightControl)
        #expect(control.flagsChanged(keyCode: 62, flags: 0x0004_2000) == .triggerDown)
        #expect(control.flagsChanged(keyCode: 62, flags: 0) == .triggerUp)
    }

    @Test func editHotkeyDefaultsAndCollision() throws {
        var settings = AppSettings()
        #expect(settings.effectiveEditHotkey == .rightCommand)
        settings.hotkey = .rightCommand
        #expect(settings.effectiveEditHotkey == nil)

        settings.hotkey = .rightOption
        settings.voiceEditingEnabled = false
        #expect(settings.effectiveEditHotkey == nil)

        let missing = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(missing.effectiveEditHotkey == .rightCommand)
        var roundTrip = AppSettings()
        roundTrip.voiceEditingEnabled = false
        roundTrip.editHotkey = .rightControl
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(roundTrip))
        #expect(decoded.voiceEditingEnabled == false)
        #expect(decoded.editHotkey == .rightControl)
    }
}
