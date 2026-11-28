import DictationCore
import Foundation
import Testing

struct RecordingTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func wavHeaderAndSamples() {
        let data = WAVEncoder.encode([0, 1, -1, 2], sampleRate: 16_000)
        #expect(data.count == 44 + 8)
        #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: data[8..<12], as: UTF8.self) == "WAVE")
        func int16(at offset: Int) -> Int16 {
            Int16(bitPattern: UInt16(data[offset]) | UInt16(data[offset + 1]) << 8)
        }
        func uint32(at offset: Int) -> UInt32 {
            (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[offset + $1]) << (8 * $1) }
        }
        #expect(uint32(at: 24) == 16_000)
        #expect(uint32(at: 40) == 8)
        #expect(int16(at: 44) == 0)
        #expect(int16(at: 46) == Int16.max)
        #expect(int16(at: 48) == -Int16.max)
        #expect(int16(at: 50) == Int16.max) // clamped
    }

    @Test func saveExistsPruneClear() throws {
        let store = RecordingStore(directory: tempDir())
        let keep = UUID(), drop = UUID()
        try store.save([0.1, 0.2], id: keep)
        try store.save([0.3], id: drop)
        try Data("junk".utf8).write(to: store.directory.appending(path: "not-a-uuid.wav"))
        #expect(store.exists(keep) && store.exists(drop))

        store.prune(keeping: [keep])
        #expect(store.exists(keep))
        #expect(!store.exists(drop))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: store.directory.path(percentEncoded: false))
        #expect(remaining == ["\(keep.uuidString).wav"])

        store.clear()
        #expect(!store.exists(keep))
    }
}
