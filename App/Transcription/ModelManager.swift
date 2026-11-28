import Foundation
import Observation
@preconcurrency import WhisperKit

/// Downloads (once) and loads the Whisper model, publishing progress for the menu.
@MainActor
@Observable
final class ModelManager {
    enum State: Equatable {
        case idle
        case downloading(fraction: Double)
        case loading
        case ready
        case failed(String)

        var shortDescription: String {
            switch self {
            case .idle: "not loaded"
            case let .downloading(fraction): "downloading \(Int(fraction * 100))%"
            case .loading: "loading (first run compiles for your Mac; can take a few minutes)"
            case .ready: "ready"
            case let .failed(message): "error: \(message)"
            }
        }
    }

    private(set) var state: State = .idle
    @ObservationIgnored private let transcriber: WhisperKitTranscriber

    static var modelsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "LocalFlow/Models", directoryHint: .isDirectory)
    }

    init(transcriber: WhisperKitTranscriber) {
        self.transcriber = transcriber
    }

    func load(variant: String) async {
        switch state {
        case .downloading, .loading: return
        default: break
        }
        do {
            let folder = try await localFolder(for: variant)
            state = .loading
            try await transcriber.load(modelFolder: folder)
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Uses the cached model if present; otherwise downloads it. Offline launches never touch the network.
    private func localFolder(for variant: String) async throws -> URL {
        let defaultsKey = "modelFolder.\(variant)"
        if let path = UserDefaults.standard.string(forKey: defaultsKey),
           FileManager.default.fileExists(atPath: path) {
            return URL(filePath: path, directoryHint: .isDirectory)
        }

        state = .downloading(fraction: 0)
        let folder = try await WhisperKit.download(variant: variant, downloadBase: Self.modelsDirectory) { progress in
            let fraction = progress.fractionCompleted
            Task { @MainActor [weak self] in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(fraction: fraction)
            }
        }
        UserDefaults.standard.set(folder.path, forKey: defaultsKey)
        return folder
    }
}
