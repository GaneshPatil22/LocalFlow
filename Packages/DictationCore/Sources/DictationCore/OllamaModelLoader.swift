import Foundation
import Synchronization

/// Keeps the AI model in memory only while it's being used. LocalFlow calls `preload()` when the hotkey
/// goes down, so the model (about 5 s to load 7B cold) loads while the user is still speaking. Cleanup
/// then waits for that load instead of timing out. Ollama unloads the model `keepAlive` after the last
/// request, and LocalFlow unloads it right away on quit and sleep.
public actor OllamaModelLoader {
    public nonisolated let endpoint: URL
    public nonisolated let model: String
    /// Sent with every request, e.g. "5m". "0m" unloads right after each response.
    public nonisolated let keepAlive: String
    private let loader: any HTTPDataLoading
    private var inFlight: Task<Void, Never>?

    /// A preload keeps the model at least this long, so "unload right away" still survives until the
    /// dictation that triggered it is cleaned up.
    static let minimumPreloadKeepAlive = "2m"

    public init(endpoint: URL, model: String, keepAlive: String, loader: any HTTPDataLoading = URLSessionLoader()) {
        self.endpoint = endpoint
        self.model = model
        self.keepAlive = keepAlive
        self.loader = loader
    }

    public init(settings: CleanupSettings, loader: any HTTPDataLoading = URLSessionLoader()) throws {
        guard let url = URL(string: settings.endpoint), url.scheme?.hasPrefix("http") == true else {
            throw CleanupError.invalidEndpoint
        }
        self.init(endpoint: url, model: settings.model, keepAlive: settings.keepAlive, loader: loader)
    }

    /// Starts loading the model; returns immediately. No-op while a load is already running.
    /// If the model is already loaded, Ollama answers at once and just extends its keep-alive.
    public func preload() {
        guard inFlight == nil else { return }
        let request = Self.request(endpoint: endpoint, model: model, keepAlive: preloadKeepAlive)
        let loader = loader
        inFlight = Task {
            _ = try? await withTimeout(.seconds(60)) { try await loader.data(for: request) }
            self.loadFinished()
        }
    }

    /// Waits for a load started by `preload()`, up to `limit`. Returns at once if nothing is loading.
    public func waitForLoad(upTo limit: Duration) async {
        guard let task = inFlight else { return }
        // Not `withTimeout`: a task group would still wait for the (uncancellable) load to finish.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumed = Mutex(false)
            let resumeOnce: @Sendable () -> Void = {
                if resumed.withLock({ done in defer { done = true }; return !done }) { continuation.resume() }
            }
            let timer = Task {
                try? await Task.sleep(for: limit)
                resumeOnce()
            }
            Task {
                await task.value
                timer.cancel()
                resumeOnce()
            }
        }
    }

    public var isLoading: Bool { inFlight != nil }

    /// Frees the model's memory now.
    public func unload() async {
        let request = unloadRequest
        let loader = loader
        _ = try? await withTimeout(.seconds(2)) { try await loader.data(for: request) }
    }

    /// For callers that must send it synchronously (app termination).
    public nonisolated var unloadRequest: URLRequest {
        Self.request(endpoint: endpoint, model: model, keepAlive: "0m")
    }

    private var preloadKeepAlive: String {
        keepAlive == "0m" ? Self.minimumPreloadKeepAlive : keepAlive
    }

    private func loadFinished() {
        inFlight = nil
    }

    /// `/api/generate` with no prompt loads (or unloads, with keep_alive 0) without generating anything.
    static func request(endpoint: URL, model: String, keepAlive: String) -> URLRequest {
        var request = URLRequest(url: endpoint.appending(path: "api/generate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["model": model, "keep_alive": keepAlive])
        return request
    }
}
