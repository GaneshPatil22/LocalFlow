import Foundation
import Testing
@testable import DictationCore

@Suite("TextDiff")
struct TextDiffTests {
    @Test func marksRemovedAndAddedWords() {
        let tokens = TextDiff.words(from: "um so I think we should ship it", to: "I think we should ship it today.")
        #expect(tokens == [
            .removed("um"), .removed("so"),
            .same("I"), .same("think"), .same("we"), .same("should"), .same("ship"), .same("it"),
            .added("today."),
        ])
    }

    @Test func ignoresCaseAndPunctuationWhenMatching() {
        let tokens = TextDiff.words(from: "hello world", to: "Hello, world.")
        #expect(tokens == [.same("Hello,"), .same("world.")])
    }

    @Test func removedWordsListsWhatCleanupDropped() {
        #expect(TextDiff.removedWords(from: "I actually need the report by friday", to: "I need the report by Friday.") == ["actually"])
    }

    @Test func handlesEmptyInputs() {
        #expect(TextDiff.words(from: "", to: "") == [])
        #expect(TextDiff.words(from: "a b", to: "") == [.removed("a"), .removed("b")])
        #expect(TextDiff.words(from: "", to: "a") == [.added("a")])
    }
}

@Suite("DictationLog")
struct DictationLogTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "LocalFlowTests-\(UUID())/dictation-log.jsonl")
    }

    private func record(_ text: String, totalMs: Int = 500) -> TranscriptRecord {
        TranscriptRecord(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            text: text, rawText: "um \(text)", preCleanupText: "um \(text)", cleanedByLLM: true,
            durationSeconds: 2,
            timing: DictationTiming(audioSeconds: 2, transcribeMs: 300, refineMs: 1, cleanupMs: 180, pasteMs: 19, totalMs: totalMs),
            targetApp: "com.tinyspeck.slackmacgap", modelVariant: "large-v3", languageMode: "english", cleanupModel: "qwen2.5:3b"
        )
    }

    @Test func appendsAndLoadsInOrder() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = DictationLogStore(fileURL: url)
        #expect(store.load().isEmpty)

        var all: [TranscriptRecord] = []
        for text in ["one", "two", "three"] {
            let entry = record(text)
            all.append(entry)
            try store.append(entry, all: all)
        }
        #expect(store.load() == all)
    }

    @Test func capsAtMaxEntriesKeepingNewest() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = DictationLogStore(fileURL: url, maxEntries: 3)
        var all: [TranscriptRecord] = []
        for index in 1...5 {
            let entry = record("t\(index)")
            all.append(entry)
            try store.append(entry, all: all)
        }
        #expect(store.load().map(\.text) == ["t3", "t4", "t5"])
    }

    @Test func skipsMalformedLines() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = DictationLogStore(fileURL: url)
        try store.append(record("good"), all: [record("good")])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{not json}\n".utf8))
        try handle.close()
        #expect(store.load().map(\.text) == ["good"])
    }

    @Test func exportIsPrettyJSONArray() throws {
        let data = try DictationLogStore.exportJSON([record("hello")])
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(json.first?["text"] as? String == "hello")
        #expect(json.first?["rawText"] as? String == "um hello")
        #expect((json.first?["timing"] as? [String: Any])?["totalMs"] as? Int == 500)
    }

    @Test func oldHistoryRecordsStillDecode() throws {
        let legacy = #"{"id":"5A0B6C2E-8D1F-4E2A-9C3B-1D2E3F4A5B6C","date":"2026-11-28T10:00:00Z","text":"hi","rawText":"um hi","cleanedByLLM":false,"durationSeconds":1.5}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(TranscriptRecord.self, from: Data(legacy.utf8))
        #expect(decoded.text == "hi")
        #expect(decoded.rawText == "um hi")
        #expect(decoded.timing == nil)
        #expect(decoded.preCleanupText == nil)
    }
}

@Suite("LatencyStats")
struct LatencyStatsTests {
    private func timed(_ total: Int, cleanup: Int? = nil, failure: String? = nil, cleaned: Bool = false) -> TranscriptRecord {
        TranscriptRecord(
            text: "x", rawText: "x", cleanedByLLM: cleaned, cleanupFailure: failure,
            timing: DictationTiming(audioSeconds: 1, transcribeMs: total / 2, refineMs: 1, cleanupMs: cleanup, pasteMs: 10, totalMs: total)
        )
    }

    @Test func percentilesAndMedians() throws {
        let records = (1...10).map { timed($0 * 100) }
        let stats = try #require(LatencyStats(records))
        #expect(stats.count == 10)
        #expect(stats.medianTotalMs == 500)
        #expect(stats.p90TotalMs == 900)
        #expect(stats.maxTotalMs == 1000)
        #expect(stats.medianPasteMs == 10)
        #expect(stats.medianCleanupMs == nil)
        #expect(stats.cleanupFailureRate == nil)
    }

    @Test func cleanupFailureRate() throws {
        let records = [timed(500, cleanup: 200, cleaned: true), timed(3500, cleanup: 3000, failure: "timed out"), timed(400)]
        let stats = try #require(LatencyStats(records))
        #expect(stats.medianCleanupMs == 200)
        #expect(stats.cleanupFailureRate == 0.5)
    }

    @Test func nilWithoutTimings() {
        #expect(LatencyStats([TranscriptRecord(text: "x", rawText: "x")]) == nil)
    }
}
