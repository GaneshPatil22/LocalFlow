import DictationCore
import Foundation
import Testing

@Suite("Repetition, styles, snippets")
struct SmartTextTests {
    @Test(arguments: [
        ("the the launch is gonna slip", "the launch is gonna slip"),
        ("by by end of day", "by end of day"),
        ("The the new terms page", "The new terms page"),
        ("I think I think we should go", "I think we should go"),
        ("he had had enough", "he had had enough"),
        ("No. No. Absolutely not.", "No. No. Absolutely not."),
        ("very very good", "very very good"),
        ("ship it it today", "ship it today"),
        ("a\nthe the b", "a\nthe b"),
    ])
    func collapsesStutters(input: String, expected: String) {
        #expect(RepetitionFilter.apply(to: input) == expected)
    }

    @Test func casualDropsOnlyTheFinalPeriod() {
        #expect(StyleTransformer.apply(.casual, to: "Hey, are you free? Let's do 12.") == "Hey, are you free? Let's do 12")
        #expect(StyleTransformer.apply(.casual, to: "Are you free?") == "Are you free?")
        #expect(StyleTransformer.apply(.casual, to: "Wait for it...") == "Wait for it...")
        #expect(StyleTransformer.apply(.formal, to: "Done.") == "Done.")
    }

    @Test func veryCasualLowercasesButKeepsTermsAcronymsAndLinks() {
        let out = StyleTransformer.apply(
            .veryCasual,
            to: "Hey, can QA test the SwiftUI build in Swift Pune? See https://Example.com/A.",
            protectedTerms: ["SwiftUI", "Swift Pune"]
        )
        #expect(out == "hey, can QA test the SwiftUI build in Swift Pune? see https://Example.com/A")
    }

    @Test func categorizesAppsWithOverrides() {
        var styles = StyleSettings()
        #expect(styles.category(for: "com.tinyspeck.slackmacgap") == .workChat)
        #expect(styles.category(for: "com.jetbrains.intellij") == .code)
        #expect(styles.category(for: "com.unknown.app") == .other)
        #expect(styles.category(for: nil) == .other)
        styles.appCategories["com.unknown.app"] = .email
        #expect(styles.context(bundleID: "com.unknown.app", appName: nil).style == .formal)
        styles.setStyle(.veryCasual, for: .email)
        #expect(styles.context(bundleID: "com.unknown.app", appName: nil).style == .veryCasual)
    }

    @Test func styleSettingsDecodeTolerantly() throws {
        let decoded = try JSONDecoder().decode(StyleSettings.self, from: Data(#"{"styles":{"email":"casual"}}"#.utf8))
        #expect(decoded.style(for: .email) == .casual)
        #expect(decoded.style(for: .workChat) == .casual) // default for missing key
        #expect(decoded.appCategories.isEmpty)
    }

    @Test func snippetsExpandInlineAndWhole() {
        let snippets = [
            Snippet(trigger: "my linkedin", expansion: "https://linkedin.com/in/me"),
            Snippet(trigger: "my address", expansion: "221B Baker Street\nLondon"),
        ]
        #expect(SnippetExpander.apply(snippets, to: "If you go to my LinkedIn, you'll see it.")
            == "If you go to https://linkedin.com/in/me, you'll see it.")
        #expect(SnippetExpander.apply(snippets, to: "My LinkedIn.") == "https://linkedin.com/in/me")
        #expect(SnippetExpander.apply(snippets, to: "My, address.") == "221B Baker Street\nLondon")
        #expect(SnippetExpander.apply(snippets, to: "Visit mylinkedin page") == "Visit mylinkedin page")
        #expect(SnippetExpander.apply([Snippet(trigger: "price", expansion: "$5 \\1")], to: "the price is") == "the $5 \\1 is")
    }

    @Test func refinerAppliesRepeatsStyleAndSnippetsInOrder() async {
        let refiner = TranscriptRefiner(options: RefinementOptions(
            appendTrailingSpace: true,
            vocabulary: CustomVocabulary(entries: [VocabularyEntry(term: "SwiftUI")]),
            removeRepeatedWords: true,
            applyStyles: true,
            snippets: [Snippet(trigger: "my email", expansion: "Me@Example.com")]
        ))
        let context = DictationContext(bundleID: "com.apple.MobileSMS", category: .personalChat, style: .veryCasual)
        let result = await refiner.refine("Send the the swift ui build to my email.", context: context)
        #expect(result?.text == "send the SwiftUI build to Me@Example.com ")
        #expect(result?.styleApplied == true)
    }

    @Test func multiLineOutputGetsNoTrailingSpaceAfterNewline() async {
        let refiner = TranscriptRefiner(
            options: RefinementOptions(appendTrailingSpace: true, cleanupEnabled: true),
            cleaner: FakeCleaner(result: .success("Hi Marcus,\n\nThe build is ready.\n"))
        )
        let result = await refiner.refine("hi marcus the build is ready", context: DictationContext(category: .email))
        #expect(result?.text == "Hi Marcus,\n\nThe build is ready.\n")
    }
}

@Suite("Cleanup prompt")
struct CleanupPromptTests {
    @Test func promptAddsFormattingHintPerCategory() {
        #expect(OllamaCleanerProbe.prompt(.email).contains("email"))
        #expect(OllamaCleanerProbe.prompt(.document).contains("'- '"))
        #expect(!OllamaCleanerProbe.prompt(.other).contains("going into"))
        #expect(OllamaCleanerProbe.prompt(.other).contains("self-corrections"))
    }

    @Test func passesContextToCleaner() async throws {
        let loader = RecordingLoader()
        let cleaner = OllamaCleaner(endpoint: URL(string: "http://127.0.0.1:11434")!, model: "m", loader: loader)
        _ = try await cleaner.clean("hey priya the build is ready thanks", glossary: [], context: DictationContext(category: .email))
        let body = try #require(await loader.lastBody)
        #expect(body.contains("going into an email"))
        #expect(body.contains("Hey Priya,"))
    }
}

/// Reaches the internal prompt builder through the public API surface used in tests.
enum OllamaCleanerProbe {
    static func prompt(_ category: AppCategory) -> String {
        // The system prompt is the first message of the request body.
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var text = ""
        Task {
            let loader = RecordingLoader()
            let cleaner = OllamaCleaner(endpoint: URL(string: "http://127.0.0.1:11434")!, model: "m", loader: loader)
            _ = try? await cleaner.clean("hello there my friend how are you", glossary: [], context: DictationContext(category: category))
            text = await loader.lastBody ?? ""
            semaphore.signal()
        }
        semaphore.wait()
        let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        let messages = json?["messages"] as? [[String: Any]]
        return messages?.first?["content"] as? String ?? ""
    }
}

actor RecordingLoader: HTTPDataLoading {
    var lastBody: String?

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lastBody = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
        let reply = #"{"message":{"content":"Hello there, my friend, how are you?"}}"#
        return (Data(reply.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite("Correction learning")
struct CorrectionLearnerTests {
    @Test func learnsSpellingAndSpacingFixes() {
        let pasted = "We launched core learning with swift ui today."
        let before = "Notes: " + pasted + " More."
        let after = "Notes: We launched CoreLearnly with SwiftUI today. More."
        let found = CorrectionLearner.corrections(pasted: pasted, before: before, after: after)
        #expect(found == [
            Correction(heard: "core learning", corrected: "CoreLearnly"),
            Correction(heard: "swift ui", corrected: "SwiftUI"),
        ])
    }

    @Test func learnsNameRespelling() {
        let found = CorrectionLearner.corrections(pasted: "Ask Shayan about it", before: "Ask Shayan about it", after: "Ask Shayaan about it")
        #expect(found == [Correction(heard: "Shayan", corrected: "Shayaan")])
    }

    @Test(arguments: [
        ("Meet on Monday", "Meet on Tuesday"),          // content edit
        ("their build", "there build"),                // ordinary word
        ("the build", "The build"),                    // sentence-start capitalization
        ("Ship it today", "Ship it today please"),     // pure addition
        ("Ship it today", ""),                         // deleted
    ])
    func ignoresNonVocabularyEdits(pasted: String, after: String) {
        #expect(CorrectionLearner.corrections(pasted: pasted, before: pasted, after: after).isEmpty)
    }

    @Test func ignoresEditsOutsideThePastedText() {
        let found = CorrectionLearner.corrections(
            pasted: "core learning", before: "Hello Jon. core learning", after: "Hello John. core learning"
        )
        #expect(found.isEmpty)
    }

    @Test func mergeCountsSkipsKnownAndDismissed() {
        let corrections = [Correction(heard: "core learning", corrected: "CoreLearnly"), Correction(heard: "swift ui", corrected: "SwiftUI")]
        let vocabulary = [VocabularyEntry(term: "SwiftUI")]
        var suggestions = CorrectionLearner.merge(corrections, into: [], vocabulary: vocabulary, dismissed: [])
        #expect(suggestions.map(\.term) == ["CoreLearnly"])
        suggestions = CorrectionLearner.merge(corrections, into: suggestions, vocabulary: vocabulary, dismissed: [])
        #expect(suggestions.first?.count == 2)
        let dismissed = Set(suggestions.map(\.id))
        #expect(CorrectionLearner.merge(corrections, into: [], vocabulary: vocabulary, dismissed: dismissed).isEmpty)
    }
}

@Suite("Usage stats")
struct UsageStatsTests {
    @Test func computesWordsSpeedAndTimeSaved() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let timing = DictationTiming(audioSeconds: 30, transcribeMs: 1000, refineMs: 0, cleanupMs: nil, pasteMs: 0, totalMs: 1000)
        let words = Array(repeating: "word", count: 75).joined(separator: " ")
        let records = [
            TranscriptRecord(date: now, text: words, rawText: words, durationSeconds: 30, timing: timing),
            TranscriptRecord(date: now.addingTimeInterval(-3 * 86_400), text: words, rawText: words, durationSeconds: 30, timing: timing),
            TranscriptRecord(date: now.addingTimeInterval(-30 * 86_400), text: words, rawText: words, durationSeconds: 30, timing: timing),
        ]
        let stats = try #require(UsageStats(records, now: now, calendar: Calendar(identifier: .gregorian)))
        #expect(stats.totalWords == 225)
        #expect(stats.wordsToday == 75)
        #expect(stats.wordsThisWeek == 150)
        #expect(stats.speakingWPM == 150)
        // Typing 225 words at 40 wpm = 5.6 min, minus 1.5 min speaking and 0.05 min waiting ≈ 4.
        #expect(stats.minutesSaved == 4)
        #expect(UsageStats([]) == nil)
    }
}
