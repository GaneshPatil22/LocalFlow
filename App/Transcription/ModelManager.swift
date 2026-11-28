import Foundation
import Observation
@preconcurrency import WhisperKit

struct WhisperModelOption: Identifiable, Hashable {
    let variant: String
    let title: String
    let detail: String
    let size: String
    let multilingual: Bool

    var id: String { variant }

    static let catalog: [WhisperModelOption] = [
        .init(variant: "openai_whisper-large-v3-v20240930_626MB", title: "Large v3 Turbo",
              detail: "Recommended. Best accuracy, multilingual (needed for Hindi/Hinglish).", size: "626 MB", multilingual: true),
        .init(variant: "distil-whisper_distil-large-v3_594MB", title: "Distil Large v3",
              detail: "English only. Faster, close to Large accuracy.", size: "594 MB", multilingual: false),
        .init(variant: "openai_whisper-small", title: "Small",
              detail: "Multilingual. Faster, noticeably less accurate.", size: "≈ 480 MB", multilingual: true),
        .init(variant: "openai_whisper-small.en", title: "Small (English)",
              detail: "English only. Faster, less accurate.", size: "≈ 480 MB", multilingual: false),
        .init(variant: "openai_whisper-base.en", title: "Base (English)",
              detail: "English only. Fastest and smallest, least accurate.", size: "≈ 150 MB", multilingual: false),
    ]
}

/// Downloads (once) and loads Whisper models, publishing progress for the UI.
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
            case .loading: "loading (the first load compiles for your Mac and can take a few minutes)"
            case .ready: "ready"
            case let .failed(message): "error: \(message)"
            }
        }

        var isBusy: Bool {
            switch self {
            case .downloading, .loading: true
            default: false
            }
        }
    }

    private(set) var state: State = .idle
    private(set) var loadedVariant: String?
    /// Bumped when the set of downloaded models changes, so views re-query `isDownloaded`.
    private(set) var downloadsRevision = 0

    @ObservationIgnored private let transcriber: WhisperKitTranscriber
    @ObservationIgnored private var desiredVariant: String?

    static var baseDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "LocalFlow/Models", directoryHint: .isDirectory)
    }

    init(transcriber: WhisperKitTranscriber) {
        self.transcriber = transcriber
    }

    /// Loads `variant`, downloading it first if needed. If a load is already running, the latest request wins.
    func load(variant: String) async {
        desiredVariant = variant
        guard !state.isBusy else { return }

        while let target = desiredVariant, target != loadedVariant || state != .ready {
            do {
                let folder = try await localFolder(for: target)
                state = .loading
                try await transcriber.load(modelFolder: folder, tokenizerFolder: Self.baseDirectory)
                loadedVariant = target
                state = .ready
            } catch {
                loadedVariant = nil
                state = .failed(error.localizedDescription)
                if desiredVariant == target { return }
            }
        }
    }

    func isDownloaded(_ variant: String) -> Bool {
        _ = downloadsRevision
        return cachedFolder(for: variant) != nil
    }

    func delete(_ variant: String) {
        guard variant != loadedVariant, let folder = cachedFolder(for: variant) else { return }
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removeObject(forKey: defaultsKey(variant))
        downloadsRevision += 1
    }

    // MARK: - Private

    private func defaultsKey(_ variant: String) -> String { "modelFolder.\(variant)" }

    private func cachedFolder(for variant: String) -> URL? {
        guard let path = UserDefaults.standard.string(forKey: defaultsKey(variant)),
              FileManager.default.fileExists(atPath: path)
        else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    /// Uses the cached model if present; otherwise downloads it. Offline launches never touch the network.
    private func localFolder(for variant: String) async throws -> URL {
        if let cached = cachedFolder(for: variant) { return cached }

        state = .downloading(fraction: 0)
        let folder = try await WhisperKit.download(variant: variant, downloadBase: Self.baseDirectory) { [weak self] progress in
            let fraction = progress.fractionCompleted
            Task { @MainActor in
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(fraction: fraction)
            }
        }
        UserDefaults.standard.set(folder.path, forKey: defaultsKey(variant))
        downloadsRevision += 1
        return folder
    }
}
