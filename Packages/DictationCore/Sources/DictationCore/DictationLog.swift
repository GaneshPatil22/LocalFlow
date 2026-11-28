import Foundation

/// Long-term, local-only log of dictations (all text versions + timings) for tuning and latency tracking.
/// Stored as JSON Lines so appends are cheap; capped at `maxEntries` (oldest dropped).
public struct DictationLogStore: Sendable {
    public static let defaultMaxEntries = 5_000

    public let fileURL: URL
    public let maxEntries: Int

    public init(fileURL: URL, maxEntries: Int = DictationLogStore.defaultMaxEntries) {
        self.fileURL = fileURL
        self.maxEntries = maxEntries
    }

    /// All entries, oldest first. Malformed lines are skipped.
    public func load() -> [TranscriptRecord] {
        guard let data = try? Data(contentsOf: fileURL), let text = String(data: data, encoding: .utf8) else { return [] }
        let decoder = JSONCoding.decoder
        return text.split(separator: "\n").compactMap { line in
            try? decoder.decode(TranscriptRecord.self, from: Data(line.utf8))
        }
    }

    /// Appends one entry. `all` is every entry including this one (oldest first); when it exceeds the cap,
    /// the file is rewritten with the newest `maxEntries`.
    public func append(_ record: TranscriptRecord, all: [TranscriptRecord]) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if all.count > maxEntries {
            try rewrite(Array(all.suffix(maxEntries)))
            return
        }
        var line = try JSONCoding.lineEncoder.encode(record)
        line.append(0x0A)
        if fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: fileURL, options: [.atomic])
        }
    }

    public func rewrite(_ records: [TranscriptRecord]) throws {
        let encoder = JSONCoding.lineEncoder
        var data = Data()
        for record in records {
            data.append(try encoder.encode(record))
            data.append(0x0A)
        }
        try data.write(to: fileURL, options: [.atomic])
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Pretty JSON array for sharing/analysis.
    public static func exportJSON(_ records: [TranscriptRecord]) throws -> Data {
        try JSONCoding.prettyEncoder.encode(records)
    }
}

/// Latency summary over logged dictations.
public struct LatencyStats: Equatable, Sendable {
    public var count: Int
    public var medianTotalMs: Int
    public var p90TotalMs: Int
    public var maxTotalMs: Int
    public var medianTranscribeMs: Int
    public var medianCleanupMs: Int?
    public var medianPasteMs: Int
    /// Share of dictations where the LLM cleanup failed or was skipped after being attempted.
    public var cleanupFailureRate: Double?

    public init?(_ records: [TranscriptRecord]) {
        let timed = records.compactMap(\.timing)
        guard !timed.isEmpty else { return nil }
        count = timed.count
        medianTotalMs = Self.percentile(timed.map(\.totalMs), 0.5)
        p90TotalMs = Self.percentile(timed.map(\.totalMs), 0.9)
        maxTotalMs = timed.map(\.totalMs).max() ?? 0
        medianTranscribeMs = Self.percentile(timed.map(\.transcribeMs), 0.5)
        let cleanups = timed.compactMap(\.cleanupMs)
        medianCleanupMs = cleanups.isEmpty ? nil : Self.percentile(cleanups, 0.5)
        medianPasteMs = Self.percentile(timed.map(\.pasteMs), 0.5)
        let attempted = records.filter { $0.cleanedByLLM || $0.cleanupFailure != nil }
        cleanupFailureRate = attempted.isEmpty ? nil : Double(attempted.filter { $0.cleanupFailure != nil }.count) / Double(attempted.count)
    }

    /// Nearest-rank percentile.
    static func percentile(_ values: [Int], _ p: Double) -> Int {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }
}
