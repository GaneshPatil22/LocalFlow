import Foundation
import Testing
@testable import DictationCore

@Suite("TranscriptPostProcessor")
struct TranscriptPostProcessorTests {
    let processor = TranscriptPostProcessor(appendTrailingSpace: false)

    @Test func trimsAndCollapsesWhitespace() {
        #expect(processor.process("  Hello   SwiftUI \n world  ") == "Hello SwiftUI world")
    }

    @Test func stripsSpecialTokensAndAnnotations() {
        #expect(processor.process("<|startoftranscript|><|en|> Ship it. [BLANK_AUDIO] (music) ♪") == "Ship it.")
    }

    @Test(arguments: ["", "   ", "[BLANK_AUDIO]", "(Music)", " Thanks for watching!", "you", "You.", "..."])
    func dropsEmptyAndHallucinatedOutput(raw: String) {
        #expect(processor.process(raw) == nil)
    }

    @Test func keepsRealSentencesContainingHallucinationWords() {
        #expect(processor.process("Thank you for the review.") == "Thank you for the review.")
        #expect(processor.process("Thank you.") == "Thank you.")
    }

    @Test func appendsTrailingSpaceWhenEnabled() {
        let spaced = TranscriptPostProcessor(appendTrailingSpace: true)
        #expect(spaced.process(" Hi there. ") == "Hi there. ")
    }
}

@Suite("SampleBuffer")
struct SampleBufferTests {
    @Test func appendAndDrain() {
        let buffer = SampleBuffer(reservingCapacity: 4)
        buffer.append([0.1, 0.2])
        [Float](arrayLiteral: 0.3).withUnsafeBufferPointer { buffer.append($0) }
        #expect(buffer.count == 3)
        #expect(buffer.drain() == [0.1, 0.2, 0.3])
        #expect(buffer.count == 0)
        #expect(buffer.drain().isEmpty)
    }

    @Test func concurrentAppendsAreNotLost() async {
        let buffer = SampleBuffer()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<100 {
                group.addTask { buffer.append([Float](repeating: 1, count: 160)) }
            }
        }
        #expect(buffer.count == 16_000)
    }

    @Test func rms() {
        #expect(AudioMath.rms([]) == 0)
        #expect(AudioMath.rms([0, 0, 0]) == 0)
        #expect(abs(AudioMath.rms([0.5, -0.5, 0.5, -0.5]) - 0.5) < 0.0001)
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test func roundTripsThroughStore() throws {
        let suite = "DictationCoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        #expect(store.load() == AppSettings())

        var settings = AppSettings()
        settings.hotkey = .fn
        settings.languageMode = .hinglish
        settings.vocabulary = [VocabularyEntry(term: "CoreLearnly", aliases: ["core learning"])]
        settings.cleanup.enabled = true
        store.save(settings)
        #expect(store.load() == settings)
    }

    @Test func decodingFillsMissingAndInvalidFieldsWithDefaults() throws {
        let json = Data(#"{"hotkey":"capsLock","languageMode":"hindi","cleanup":{"enabled":true}}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.hotkey == .rightOption)
        #expect(settings.languageMode == .hindi)
        #expect(settings.cleanup.enabled)
        #expect(settings.cleanup.model == CleanupSettings.recommendedModel)
        #expect(settings.vocabulary == AppSettings.defaultVocabulary)
        #expect(!settings.hasCompletedOnboarding)
        #expect(settings.modelVariant == AppSettings.defaultModelVariant)
        #expect(settings.appendTrailingSpace)
    }
}
