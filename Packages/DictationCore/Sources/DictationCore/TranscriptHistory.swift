import Foundation

/// Where the time went for one dictation, measured from releasing the hotkey.
public struct DictationTiming: Codable, Equatable, Sendable {
    /// Length of the recorded audio.
    public var audioSeconds: Double
    /// Whisper inference.
    public var transcribeMs: Int
    /// Hallucination filter, transliteration and vocabulary (everything in refinement except the LLM).
    public var refineMs: Int
    /// Ollama cleanup, if it ran (including timeouts/failures).
    public var cleanupMs: Int?
    /// Clipboard write + ⌘V.
    public var pasteMs: Int
    /// Key release → text pasted. What you feel as lag.
    public var totalMs: Int

    public init(audioSeconds: Double, transcribeMs: Int, refineMs: Int, cleanupMs: Int?, pasteMs: Int, totalMs: Int) {
        self.audioSeconds = audioSeconds
        self.transcribeMs = transcribeMs
        self.refineMs = refineMs
        self.cleanupMs = cleanupMs
        self.pasteMs = pasteMs
        self.totalMs = totalMs
    }
}

public struct TranscriptRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    /// What was inserted (without the trailing space).
    public var text: String
    /// Whisper's raw output.
    public var rawText: String
    /// After filters and vocabulary, right before the LLM (nil when cleanup didn't run).
    public var preCleanupText: String?
    public var cleanedByLLM: Bool
    /// Why the LLM pass was skipped, if it was attempted.
    public var cleanupFailure: String?
    /// Why pasting failed, if it did (the text was left on the clipboard).
    public var pasteError: String?
    public var durationSeconds: Double
    public var timing: DictationTiming?
    /// Context, filled in by the app: frontmost app bundle ID, Whisper model, language, cleanup model.
    public var targetApp: String?
    public var modelVariant: String?
    public var languageMode: String?
    public var cleanupModel: String?
    /// App category the text went into (`AppCategory` raw value) and the writing style applied.
    public var appCategory: String?
    public var style: String?
    /// "edit" for voice edits of selected text (nil = dictation). `rawText` is then the spoken instruction.
    public var mode: String?
    /// For voice edits: the selected text before the edit.
    public var sourceText: String?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        text: String,
        rawText: String,
        preCleanupText: String? = nil,
        cleanedByLLM: Bool = false,
        cleanupFailure: String? = nil,
        pasteError: String? = nil,
        durationSeconds: Double = 0,
        timing: DictationTiming? = nil,
        targetApp: String? = nil,
        modelVariant: String? = nil,
        languageMode: String? = nil,
        cleanupModel: String? = nil
    ) {
        self.id = id
        self.date = date
        self.text = text
        self.rawText = rawText
        self.preCleanupText = preCleanupText
        self.cleanedByLLM = cleanedByLLM
        self.cleanupFailure = cleanupFailure
        self.pasteError = pasteError
        self.durationSeconds = durationSeconds
        self.timing = timing
        self.targetApp = targetApp
        self.modelVariant = modelVariant
        self.languageMode = languageMode
        self.cleanupModel = cleanupModel
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, text, rawText, preCleanupText, cleanedByLLM, cleanupFailure, pasteError
        case durationSeconds, timing, targetApp, modelVariant, languageMode, cleanupModel, appCategory, style, mode, sourceText
    }

    /// Tolerant decoding so history written by older versions still loads.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, default: UUID())
        date = c.value(.date, default: Date(timeIntervalSince1970: 0))
        text = try c.decode(String.self, forKey: .text)
        rawText = c.value(.rawText, default: text)
        preCleanupText = c.value(.preCleanupText, default: nil)
        cleanedByLLM = c.value(.cleanedByLLM, default: false)
        cleanupFailure = c.value(.cleanupFailure, default: nil)
        pasteError = c.value(.pasteError, default: nil)
        durationSeconds = c.value(.durationSeconds, default: 0)
        timing = c.value(.timing, default: nil)
        targetApp = c.value(.targetApp, default: nil)
        modelVariant = c.value(.modelVariant, default: nil)
        languageMode = c.value(.languageMode, default: nil)
        cleanupModel = c.value(.cleanupModel, default: nil)
        appCategory = c.value(.appCategory, default: nil)
        style = c.value(.style, default: nil)
        mode = c.value(.mode, default: nil)
        sourceText = c.value(.sourceText, default: nil)
    }
}

/// The most recent transcripts, newest first, capped at `limit`.
public struct TranscriptHistory: Codable, Equatable, Sendable {
    public static let defaultLimit = 20

    public private(set) var records: [TranscriptRecord] = []
    public var limit: Int

    public init(records: [TranscriptRecord] = [], limit: Int = TranscriptHistory.defaultLimit) {
        self.limit = limit
        self.records = Array(records.prefix(limit))
    }

    public mutating func add(_ record: TranscriptRecord) {
        records.insert(record, at: 0)
        if records.count > limit { records.removeLast(records.count - limit) }
    }

    public mutating func remove(id: UUID) {
        records.removeAll { $0.id == id }
    }

    public mutating func clear() {
        records.removeAll()
    }
}

/// JSON file persistence for `TranscriptHistory` (local only, never leaves the Mac).
public struct HistoryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> TranscriptHistory {
        guard let data = try? Data(contentsOf: fileURL),
              let history = try? JSONCoding.decoder.decode(TranscriptHistory.self, from: data)
        else { return TranscriptHistory() }
        return history
    }

    public func save(_ history: TranscriptHistory) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONCoding.prettyEncoder.encode(history).write(to: fileURL, options: [.atomic])
    }
}

enum JSONCoding {
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static var prettyEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static var lineEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
