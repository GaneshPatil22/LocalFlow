import Foundation
import Testing
@testable import DictationCore

@Suite("CustomVocabulary")
struct CustomVocabularyTests {
    let vocabulary = CustomVocabulary(entries: [
        VocabularyEntry(term: "CoreLearnly", aliases: ["core learning app"]),
        VocabularyEntry(term: "SwiftUI"),
        VocabularyEntry(term: "UIKit"),
        VocabularyEntry(term: "Swift Pune"),
        VocabularyEntry(term: "Kubernetes"),
        VocabularyEntry(term: "Xcode"),
        VocabularyEntry(term: "iOS"),
    ])

    @Test(arguments: [
        ("I work on core learnly daily", "I work on CoreLearnly daily"),
        ("Corelearnly and Core-Learnly", "CoreLearnly and CoreLearnly"),
        ("build it in swift ui and Swift UI", "build it in SwiftUI and SwiftUI"),
        ("ui kit is old", "UIKit is old"),
        ("join swift pune tomorrow", "join Swift Pune tomorrow"),
        ("deploy on kubernetes.", "deploy on Kubernetes."),
        ("open xcode", "open Xcode"),
        ("an IOS app", "an iOS app"),
        ("demo the core learning app", "demo the CoreLearnly"),
    ])
    func rewritesVariants(input: String, expected: String) {
        #expect(vocabulary.apply(to: input) == expected)
    }

    @Test func respectsWordBoundaries() {
        // "xcodeproj" and "kios" must not be touched.
        #expect(vocabulary.apply(to: "the xcodeproj file at kios") == "the xcodeproj file at kios")
    }

    @Test func templateCharactersInTermsAreLiteral() {
        let vocab = CustomVocabulary(entries: [VocabularyEntry(term: "$5 Plan"), VocabularyEntry(term: "a\\b")])
        #expect(vocab.apply(to: "the 5 plan") == "the 5 plan")
        #expect(vocab.apply(to: "buy $5 plan") == "buy $5 Plan")
    }

    @Test func splitsCamelCaseAndAcronyms() {
        #expect(CustomVocabulary.splitIntoParts("CoreLearnly") == ["Core", "Learnly"])
        #expect(CustomVocabulary.splitIntoParts("UIKit") == ["UI", "Kit"])
        #expect(CustomVocabulary.splitIntoParts("SwiftUI") == ["Swift", "UI"])
        #expect(CustomVocabulary.splitIntoParts("iOS") == ["i", "OS"])
        #expect(CustomVocabulary.splitIntoParts("Swift Pune") == ["Swift", "Pune"])
        #expect(CustomVocabulary.splitIntoParts("M2 Max") == ["M2", "Max"])
    }

    @Test func whisperPromptIsBounded() {
        #expect(vocabulary.whisperPrompt()?.hasPrefix("Glossary: CoreLearnly, SwiftUI") == true)
        let long = CustomVocabulary(entries: (0..<200).map { VocabularyEntry(term: "Term\($0)") })
        #expect((long.whisperPrompt(maxCharacters: 100)?.count ?? 0) <= 115)
        #expect(CustomVocabulary(entries: [VocabularyEntry(term: "  ")]).whisperPrompt() == nil)
    }
}

// MARK: - Refiner

struct FakeCleaner: TranscriptCleaning {
    var result: Result<String, CleanupError>

    func clean(_ text: String, glossary: [String], context: DictationContext) async throws -> String {
        try result.get()
    }
}

@Suite("TranscriptRefiner")
struct TranscriptRefinerTests {
    let vocabulary = CustomVocabulary(entries: [VocabularyEntry(term: "CoreLearnly")])

    @Test func appliesVocabularyAndTrailingSpace() async {
        let refiner = TranscriptRefiner(options: RefinementOptions(appendTrailingSpace: true, vocabulary: vocabulary))
        let refined = await refiner.refine(" I love core learnly. ")
        #expect(refined?.text == "I love CoreLearnly. ")
        #expect(refined?.cleanedByLLM == false)
    }

    @Test func usesCleanerOutputAndReappliesVocabulary() async {
        let refiner = TranscriptRefiner(
            options: RefinementOptions(appendTrailingSpace: false, vocabulary: vocabulary, cleanupEnabled: true),
            cleaner: FakeCleaner(result: .success("I love Core Learnly."))
        )
        let refined = await refiner.refine("um I love uh core learnly")
        #expect(refined?.text == "I love CoreLearnly.")
        #expect(refined?.cleanedByLLM == true)
        #expect(refined?.raw == "um I love uh core learnly")
    }

    @Test func fallsBackToRawWhenCleanerFails() async {
        let refiner = TranscriptRefiner(
            options: RefinementOptions(appendTrailingSpace: false, cleanupEnabled: true),
            cleaner: FakeCleaner(result: .failure(.timedOut))
        )
        let refined = await refiner.refine("um hello there")
        #expect(refined?.text == "um hello there")
        #expect(refined?.cleanedByLLM == false)
        #expect(refined?.cleanupFailure == CleanupError.timedOut.localizedDescription)
    }

    @Test func cleanerIgnoredWhenDisabled() async {
        let refiner = TranscriptRefiner(
            options: RefinementOptions(appendTrailingSpace: false, cleanupEnabled: false),
            cleaner: FakeCleaner(result: .success("SHOULD NOT APPEAR"))
        )
        #expect(await refiner.refine("hello")?.text == "hello")
    }

    @Test func hallucinationsNeverReachTheCleaner() async {
        let refiner = TranscriptRefiner(
            options: RefinementOptions(cleanupEnabled: true),
            cleaner: FakeCleaner(result: .success("Thanks for watching, friend!"))
        )
        #expect(await refiner.refine("[BLANK_AUDIO]") == nil)
    }

    @Test func hinglishTransliteratesDevanagari() async {
        let refiner = TranscriptRefiner(options: RefinementOptions(appendTrailingSpace: false, transliterateToLatin: true))
        let refined = await refiner.refine("नमस्ते, कल मीटिंग है।")
        let text = refined?.text ?? ""
        #expect(!text.isEmpty)
        #expect(text.unicodeScalars.allSatisfy { $0.isASCII })
        #expect(text.lowercased().hasPrefix("namaste"))
    }

    @Test func transliterationLeavesEnglishAlone() {
        #expect(Transliteration.toLatin("Ship the SwiftUI build today.") == "Ship the SwiftUI build today.")
    }
}

// MARK: - Ollama

final class FakeLoader: HTTPDataLoading, @unchecked Sendable {
    var status = 200
    var body: Data
    var delay: Duration = .zero
    private(set) var lastRequest: URLRequest?

    init(json: String) { body = Data(json.utf8) }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lastRequest = request
        if delay > .zero { try await Task.sleep(for: delay) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }

    static func chat(_ content: String) -> FakeLoader {
        let escaped = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
        return FakeLoader(json: #"{"message":{"role":"assistant","content":\#(escaped)}}"#)
    }
}

@Suite("OllamaCleaner")
struct OllamaCleanerTests {
    let endpoint = URL(string: "http://127.0.0.1:11434")!

    @Test func sendsChatRequestAndReturnsCleanedText() async throws {
        let loader = FakeLoader.chat("I think we should ship it today.")
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "qwen2.5:3b", loader: loader)

        let result = try await cleaner.clean("um I think we should uh ship it today", glossary: ["SwiftUI"])

        #expect(result == "I think we should ship it today.")
        let request = try #require(loader.lastRequest)
        #expect(request.url?.absoluteString == "http://127.0.0.1:11434/api/chat")
        #expect(request.httpMethod == "POST")
        let json = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(json["model"] as? String == "qwen2.5:3b")
        #expect(json["stream"] as? Bool == false)
        #expect(json["keep_alive"] as? String == "30m")
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages.first?["content"]?.contains("SwiftUI") == true)
        #expect(messages.last?["content"] == "<transcript>um I think we should uh ship it today</transcript>")
        #expect(messages.count == 2 + OllamaCleaner.examples.count * 2)
    }

    @Test func timesOut() async {
        let loader = FakeLoader.chat("late")
        loader.delay = .seconds(2)
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "m", timeout: .milliseconds(50), loader: loader)
        await #expect(throws: CleanupError.timedOut) {
            try await cleaner.clean("hello there friend", glossary: [])
        }
    }

    @Test func badStatusThrows() async {
        let loader = FakeLoader(json: #"{"error":"model not found"}"#)
        loader.status = 404
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "m", loader: loader)
        await #expect(throws: CleanupError.badStatus(404)) {
            try await cleaner.clean("hello there friend", glossary: [])
        }
    }

    @Test func rejectsAnswersInsteadOfCleanups() async {
        let loader = FakeLoader.chat(String(repeating: "Sure! Here is a detailed answer to your question. ", count: 5))
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "m", loader: loader)
        await #expect(throws: CleanupError.rejected) {
            try await cleaner.clean("what is the capital of France", glossary: [])
        }
    }

    @Test(arguments: [
        ("\"Hello there.\"", "Hello there."),
        ("Here is the cleaned text: Hello there.", "Hello there."),
        ("<think>reasoning</think>\nHello there.", "Hello there."),
        ("  “Hello there.”  ", "Hello there."),
        ("<transcript>Hello there.</transcript>", "Hello there."),
    ])
    func sanitizesModelChatter(raw: String, expected: String) {
        #expect(OllamaCleaner.sanitize(raw) == expected)
    }

    @Test func listsInstalledModels() async throws {
        let loader = FakeLoader(json: #"{"models":[{"name":"qwen2.5:3b"},{"name":"llama3.2:3b"}]}"#)
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "m", loader: loader)
        #expect(try await cleaner.installedModels() == ["qwen2.5:3b", "llama3.2:3b"])
        #expect(loader.lastRequest?.url?.path == "/api/tags")
    }

    @Test func invalidEndpointIsRejected() {
        var settings = CleanupSettings()
        settings.endpoint = "not a url"
        #expect(throws: CleanupError.invalidEndpoint) { try OllamaCleaner(settings: settings) }
    }
}

// MARK: - History

@Suite("TranscriptHistory")
struct TranscriptHistoryTests {
    @Test func keepsNewestFirstAndCapsAtLimit() {
        var history = TranscriptHistory(limit: 3)
        for index in 1...5 { history.add(TranscriptRecord(text: "t\(index)", rawText: "t\(index)")) }
        #expect(history.records.map(\.text) == ["t5", "t4", "t3"])
    }

    @Test func defaultLimitIsTwenty() {
        var history = TranscriptHistory()
        for index in 1...25 { history.add(TranscriptRecord(text: "\(index)", rawText: "")) }
        #expect(history.records.count == 20)
    }

    @Test func removeAndClear() {
        var history = TranscriptHistory()
        let keep = TranscriptRecord(text: "keep", rawText: "")
        let drop = TranscriptRecord(text: "drop", rawText: "")
        history.add(keep)
        history.add(drop)
        history.remove(id: drop.id)
        #expect(history.records == [keep])
        history.clear()
        #expect(history.records.isEmpty)
    }

    @Test func persistsToDisk() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "LocalFlowTests-\(UUID())/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = HistoryStore(fileURL: url)
        #expect(store.load().records.isEmpty)

        var history = TranscriptHistory()
        history.add(TranscriptRecord(date: Date(timeIntervalSince1970: 1_700_000_000), text: "hi", rawText: "um hi", cleanedByLLM: true, durationSeconds: 1.5))
        try store.save(history)
        #expect(store.load() == history)
    }
}

@Suite("AudioLevelMeter")
struct AudioLevelMeterTests {
    @Test func normalizesOnDecibelScale() {
        #expect(AudioLevelMeter.normalizedLevel(rms: 0) == 0)
        #expect(AudioLevelMeter.normalizedLevel(rms: 0.000_1) == 0)   // -80 dBFS
        #expect(AudioLevelMeter.normalizedLevel(rms: 1) == 1)         // 0 dBFS
        #expect(abs(AudioLevelMeter.normalizedLevel(rms: 0.01) - 0.25) < 0.001) // -40 dBFS
    }

    @Test func smoothsTowardTarget() {
        let meter = AudioLevelMeter()
        meter.update(rms: 1)
        let afterAttack = meter.level
        #expect(afterAttack > 0.5 && afterAttack < 1)
        meter.update(rms: 0)
        #expect(meter.level < afterAttack && meter.level > 0)
        meter.reset()
        #expect(meter.level == 0)
    }
}

// MARK: - Live integration (opt-in)

/// Runs against a real local Ollama. Enable with: LOCALFLOW_OLLAMA_IT=1 make test
@Suite("Ollama live", .enabled(if: ProcessInfo.processInfo.environment["LOCALFLOW_OLLAMA_IT"] == "1"))
struct OllamaLiveTests {
    let cleaner = OllamaCleaner(
        endpoint: URL(string: "http://127.0.0.1:11434")!,
        model: ProcessInfo.processInfo.environment["LOCALFLOW_OLLAMA_MODEL"] ?? CleanupSettings.recommendedModel,
        timeout: .seconds(30)
    )

    @Test func cleansFillersWithoutAnswering() async throws {
        await cleaner.warmUp()
        let cleaned = try await cleaner.clean("um so i think we should uh ship the swift ui build today", glossary: ["SwiftUI"])
        #expect(cleaned.contains("SwiftUI"))
        #expect(cleaned.contains("think"))
        #expect(!cleaned.lowercased().contains("um "))

        let question = try await cleaner.clean("what is the capital of france", glossary: [])
        #expect(question.lowercased().contains("capital of france"))
    }

    @Test func appliesSpokenCorrections() async throws {
        let cleaned = try await cleaner.clean("send it to john no sorry to sarah", glossary: [], context: DictationContext(category: .workChat))
        print("LIVE correction:", cleaned)
        #expect(cleaned.contains("Sarah"))
        #expect(!cleaned.contains("John"))

        let launch = try await cleaner.clean(
            "can you tell the team that the the launch is gonna slip to like not friday the following monday",
            glossary: [], context: DictationContext(category: .workChat)
        )
        print("LIVE launch:", launch)
        #expect(launch.contains("Monday"))
        #expect(!launch.contains("Friday"))
    }

    @Test func formatsEmailsAndLists() async throws {
        let email = try await cleaner.clean(
            "hi marcus the build is ready for review we fixed the login bug thanks ganesh",
            glossary: [], context: DictationContext(category: .email)
        )
        print("LIVE email:", email.debugDescription)
        #expect(email.hasPrefix("Hi Marcus,\n"))

        let list = try await cleaner.clean(
            "things to do today first fix the login bug second update the release notes and third send the build to QA",
            glossary: [], context: DictationContext(category: .document)
        )
        print("LIVE list:", list.debugDescription)
        #expect(list.contains("\n- "))
        #expect(list.lowercased().contains("fix the login bug"))
    }

    @Test func keepsHinglishAndQuestions() async throws {
        let hinglish = try await cleaner.clean("um kal meeting hai na uh mujhe batana", glossary: [], context: DictationContext(category: .personalChat))
        print("LIVE hinglish:", hinglish)
        #expect(hinglish.lowercased().contains("kal meeting hai"))
        let question = try await cleaner.clean("what is the capital of france", glossary: [], context: DictationContext(category: .workChat))
        #expect(question.lowercased().contains("capital of france"))
        #expect(!question.contains("Paris"))
    }

    @Test func editsSelectionByInstruction() async throws {
        let room = try await cleaner.edit("The meeting is at 4 PM in room 12.", instruction: "the room is 14 not 12", context: DictationContext())
        print("LIVE edit room:", room)
        #expect(room.contains("14") && !room.contains("12"))

        let formal = try await cleaner.edit("hey can u send me the report asap thx", instruction: "make it more formal", context: DictationContext())
        print("LIVE edit formal:", formal)
        #expect(formal.lowercased().contains("report"))
        #expect(!formal.contains(" u "))

        let list = try await cleaner.edit("we need milk eggs bread and coffee", instruction: "make it a bullet list", context: DictationContext())
        print("LIVE edit list:", list.debugDescription)
        #expect(list.components(separatedBy: "\n").count >= 4)
    }

    @Test func translatesDictation() async throws {
        let english = try await cleaner.edit(
            "um kal shaam ko uh meeting hai na", instruction: TranslationLanguage.dictationInstruction(for: "English"),
            context: DictationContext()
        )
        print("LIVE translate en:", english)
        #expect(english.lowercased().contains("tomorrow") || english.lowercased().contains("evening"))
        #expect(!english.lowercased().contains("um "))

        let spanish = try await cleaner.edit("The build is ready for review.", instruction: "translate to spanish", context: DictationContext())
        print("LIVE translate es:", spanish)
        #expect(!spanish.contains("build is ready"))
    }
}

