import AppKit
import DictationCore
import Foundation
import Observation
import OSLog

/// One-click AI Cleanup setup: installs the Ollama app if needed, starts it, downloads the model and
/// reports progress. Every step is skipped when it's already done, so it's also the fix for
/// "Ollama isn't running" and "model isn't downloaded".
@MainActor
@Observable
final class OllamaInstaller {
    enum Step: Equatable {
        case idle
        case checking
        case downloadingApp(fraction: Double?)
        case installingApp
        case startingServer
        case downloadingModel(fraction: Double?, detail: String)
        case done(model: String)
        case failed(String)
    }

    private(set) var step: Step = .idle
    @ObservationIgnored private var task: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.ganeshpatil.LocalFlow", category: "OllamaSetup")

    var isRunning: Bool {
        switch step {
        case .idle, .done, .failed: false
        default: true
        }
    }

    /// Runs the setup; `onSuccess` gets the model name once it's ready.
    func start(model: String, endpoint: String, onSuccess: @escaping @MainActor (String) -> Void) {
        guard !isRunning else { return }
        task = Task {
            do {
                try await run(model: model, endpoint: endpoint)
                step = .done(model: model)
                onSuccess(model)
            } catch is CancellationError {
                step = .idle
            } catch {
                logger.error("Ollama setup failed: \(error.localizedDescription, privacy: .public)")
                step = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        step = .idle
    }

    // MARK: - Steps

    private func run(model: String, endpoint: String) async throws {
        guard let base = URL(string: endpoint), OllamaSetup.isLocal(endpoint) else {
            throw SetupError.remoteEndpoint
        }
        step = .checking
        if await !isServerUp(base) {
            let app: URL
            if let existing = installedAppURL() {
                app = existing
            } else {
                app = try await downloadAndInstallApp()
            }
            step = .startingServer
            try await launch(app)
            try await waitForServer(base)
        }
        try Task.checkCancellation()
        if try await !hasModel(model, base: base) {
            // Ollama's download servers occasionally return 503 mid-pull; a new pull resumes where it stopped.
            var attempt = 1
            while true {
                do {
                    try await pull(model, base: base)
                    break
                } catch where attempt < 5 && Self.isRetryable(error) {
                    logger.error("Pull attempt \(attempt) failed: \(error.localizedDescription, privacy: .public); retrying")
                    attempt += 1
                    step = .downloadingModel(fraction: nil, detail: "Connection hiccup, resuming (attempt \(attempt) of 5)…")
                    try await Task.sleep(for: .seconds(3 * attempt))
                }
            }
        }
    }

    private static func isRetryable(_ error: any Error) -> Bool {
        switch error {
        case let error as OllamaPullProgress.PullError: !error.message.contains("does not exist")
        case let error as URLError: error.code != .cancelled
        case SetupError.pullIncomplete: true
        default: false
        }
    }

    private func isServerUp(_ base: URL) async -> Bool {
        var request = URLRequest(url: base.appending(path: "api/version"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func hasModel(_ model: String, base: URL) async throws -> Bool {
        let cleaner = OllamaCleaner(endpoint: base, model: model)
        let installed = try await cleaner.installedModels()
        // "qwen2.5:7b" is listed as-is; a bare name means ":latest".
        let wanted = model.contains(":") ? model : model + ":latest"
        return installed.contains(wanted)
    }

    private func installedAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: OllamaSetup.appBundleID) { return url }
        for candidate in ["/Applications/Ollama.app", NSHomeDirectory() + "/Applications/Ollama.app"]
        where FileManager.default.fileExists(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    private func downloadAndInstallApp() async throws -> URL {
        step = .downloadingApp(fraction: nil)
        let zip = try await FileDownloader.download(OllamaSetup.downloadURL) { [weak self] fraction in
            Task { @MainActor in
                if case .downloadingApp = self?.step { self?.step = .downloadingApp(fraction: fraction) }
            }
        }
        defer { try? FileManager.default.removeItem(at: zip) }
        try Task.checkCancellation()

        step = .installingApp
        let staging = FileManager.default.temporaryDirectory.appending(path: "LocalFlow-Ollama-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try await Self.runProcess("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])
        let extracted = staging.appending(path: "Ollama.app")
        guard FileManager.default.fileExists(atPath: extracted.path) else { throw SetupError.badDownload }

        // /Applications is writable for admin accounts; otherwise fall back to ~/Applications.
        let destinations = [
            URL(fileURLWithPath: "/Applications/Ollama.app"),
            URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Applications/Ollama.app"),
        ]
        for destination in destinations {
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: extracted, to: destination)
                logger.info("Installed Ollama at \(destination.path, privacy: .public)")
                return destination
            } catch {
                logger.error("Couldn't install Ollama at \(destination.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        throw SetupError.cannotInstall
    }

    private func launch(_ app: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    private func waitForServer(_ base: URL) async throws {
        // First launch of a freshly downloaded app includes Gatekeeper's check, which can take a while.
        for _ in 0..<90 {
            if await isServerUp(base) { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw SetupError.serverDidNotStart
    }

    private func pull(_ model: String, base: URL) async throws {
        step = .downloadingModel(fraction: nil, detail: "Starting…")
        var request = URLRequest(url: base.appending(path: "api/pull"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(OllamaPullRequest(model: model))
        request.timeoutInterval = 300 // between bytes; the whole pull can take much longer

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CleanupError.badStatus(http.statusCode)
        }
        var progress = OllamaPullProgress()
        var lastUpdate = ContinuousClock.now - .seconds(1)
        for try await line in bytes.lines {
            try progress.apply(line: line)
            if ContinuousClock.now - lastUpdate > .milliseconds(200) || progress.isSuccess {
                lastUpdate = .now
                step = .downloadingModel(fraction: progress.fraction, detail: Self.detail(progress))
            }
        }
        guard progress.isSuccess else { throw SetupError.pullIncomplete }
    }

    private static func detail(_ progress: OllamaPullProgress) -> String {
        guard progress.totalBytes > 0, !progress.isSuccess else {
            return progress.status.prefix(1).uppercased() + progress.status.dropFirst()
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "\(formatter.string(fromByteCount: progress.downloadedBytes)) of \(formatter.string(fromByteCount: progress.totalBytes))"
    }

    private static func runProcess(_ path: String, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw SetupError.badDownload }
        }.value
    }

    enum SetupError: LocalizedError {
        case remoteEndpoint, badDownload, cannotInstall, serverDidNotStart, pullIncomplete

        var errorDescription: String? {
            switch self {
            case .remoteEndpoint:
                "The Ollama endpoint isn't on this Mac, so it can't be set up automatically. Set the endpoint back to http://127.0.0.1:11434."
            case .badDownload:
                "The Ollama download was incomplete. Check the internet connection and try again."
            case .cannotInstall:
                "Couldn't copy Ollama into Applications. Download it from ollama.com, install it, then try again."
            case .serverDidNotStart:
                "Ollama was installed but didn't start. Open Ollama from Applications once, then try again."
            case .pullIncomplete:
                "The model download stopped before finishing. Try again: it resumes where it left off."
            }
        }
    }
}

/// URLSession download with progress callbacks (the async `download(from:)` doesn't report progress).
private final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double?) -> Void
    private var continuation: CheckedContinuation<URL, any Error>?
    private let lock = NSLock()

    private init(onProgress: @escaping @Sendable (Double?) -> Void) {
        self.onProgress = onProgress
    }

    static func download(_ url: URL, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        let downloader = FileDownloader(onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                downloader.lock.withLock { downloader.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<URL, any Error>) {
        let continuation = lock.withLock {
            let current = self.continuation
            self.continuation = nil
            return current
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file at `location` is deleted when this returns, so move it first.
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(CleanupError.badStatus(http.statusCode)))
            return
        }
        let destination = FileManager.default.temporaryDirectory.appending(path: "Ollama-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error))
        }
    }
}
