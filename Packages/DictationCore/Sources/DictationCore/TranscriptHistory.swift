import Foundation

public struct TranscriptRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    /// What was inserted (without the trailing space).
    public var text: String
    /// Whisper's raw output, before cleanup.
    public var rawText: String
    public var cleanedByLLM: Bool
    public var durationSeconds: Double

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        text: String,
        rawText: String,
        cleanedByLLM: Bool = false,
        durationSeconds: Double = 0
    ) {
        self.id = id
        self.date = date
        self.text = text
        self.rawText = rawText
        self.cleanedByLLM = cleanedByLLM
        self.durationSeconds = durationSeconds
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
              let history = try? Self.decoder.decode(TranscriptHistory.self, from: data)
        else { return TranscriptHistory() }
        return history
    }

    public func save(_ history: TranscriptHistory) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(history).write(to: fileURL, options: [.atomic])
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
