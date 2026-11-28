import Foundation

/// 16-bit PCM mono WAV encoding for saved dictation audio.
public enum WAVEncoder {
    public static func encode(_ samples: [Float], sampleRate: Int = 16_000) -> Data {
        let dataSize = samples.count * 2
        var data = Data(capacity: 44 + dataSize)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))              // fmt chunk size
        append(UInt16(1))               // PCM
        append(UInt16(1))               // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))  // byte rate
        append(UInt16(2))               // block align
        append(UInt16(16))              // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(dataSize))
        for sample in samples {
            let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
            append(Int16((clamped * Float(Int16.max)).rounded()))
        }
        return data
    }
}

/// Audio of recent dictations, one WAV per transcript record (named by its id), kept only for the
/// records still in history. Lets the user replay what they actually said, and lets a bad
/// transcript be re-run and debugged.
public struct RecordingStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func url(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).wav")
    }

    public func exists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: url(for: id).path(percentEncoded: false))
    }

    public func save(_ samples: [Float], id: UUID, sampleRate: Int = 16_000) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try WAVEncoder.encode(samples, sampleRate: sampleRate).write(to: url(for: id), options: [.atomic])
    }

    public func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    /// Deletes every recording whose id isn't in `ids` (e.g. records that fell out of history).
    public func prune(keeping ids: Set<UUID>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "wav" {
            let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
            if id.map({ !ids.contains($0) }) ?? true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}
