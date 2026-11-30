import Foundation

/// Pure logic behind the one-click "Set Up AI Cleanup" flow (the App side downloads, installs and
/// launches Ollama.app, then pulls the model through `/api/pull`).
public enum OllamaSetup {
    /// Official macOS app (a menu-bar app that runs the server and starts at login).
    public static let downloadURL = URL(string: "https://ollama.com/download/Ollama-darwin.zip")!
    public static let appBundleID = "com.electron.ollama"
    public static let approximateAppSize = "about 230 MB"

    /// 7B needs ~5 GB of memory while loaded; on 8 GB Macs that competes with Whisper and the apps in use,
    /// so smaller Macs get 3B (fillers and punctuation only, but fast and light).
    public static func recommendedModel(physicalMemory: UInt64) -> String {
        physicalMemory >= 15 * 1_073_741_824 ? CleanupSettings.recommendedModel : "qwen2.5:3b"
    }

    public static func approximateDownloadSize(of model: String) -> String {
        switch model {
        case "qwen2.5:7b": "about 4.7 GB"
        case "qwen2.5:3b": "about 1.9 GB"
        case "qwen2.5:14b": "about 9 GB"
        default: "a few GB"
        }
    }

    /// Only a server on this Mac can be installed and started automatically.
    public static func isLocal(_ endpoint: String) -> Bool {
        guard let host = URL(string: endpoint)?.host()?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }
}

/// Body for `POST /api/pull`.
public struct OllamaPullRequest: Encodable, Sendable {
    public var model: String
    public var stream = true
    public init(model: String) { self.model = model }
}

/// Tracks `/api/pull` progress across the model's layers (each line reports one layer by digest).
public struct OllamaPullProgress: Sendable, Equatable {
    public private(set) var status = ""
    public private(set) var isSuccess = false
    private var totals: [String: Int64] = [:]
    private var completed: [String: Int64] = [:]

    public init() {}

    /// 0...1 over all layers seen so far; nil before any sized layer.
    public var fraction: Double? {
        let total = totals.values.reduce(0, +)
        guard total > 0 else { return nil }
        return min(1, Double(completed.values.reduce(0, +)) / Double(total))
    }

    public var downloadedBytes: Int64 { completed.values.reduce(0, +) }
    public var totalBytes: Int64 { totals.values.reduce(0, +) }

    private struct Line: Decodable {
        var status: String?
        var digest: String?
        var total: Int64?
        var completed: Int64?
        var error: String?
    }

    public struct PullError: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { "Ollama couldn't download the model: \(message)" }
    }

    /// Applies one NDJSON line. Throws when Ollama reports an error.
    public mutating func apply(line: String) throws {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(Line.self, from: data)
        else { return }
        if let error = parsed.error { throw PullError(message: error) }
        if let status = parsed.status {
            self.status = status
            if status == "success" { isSuccess = true }
        }
        if let digest = parsed.digest, let total = parsed.total, total > 0 {
            totals[digest] = total
            completed[digest] = min(total, max(completed[digest] ?? 0, parsed.completed ?? 0))
        }
    }
}

/// Turns low-level failures talking to Ollama into messages that say what to do next.
public enum OllamaErrorMessage {
    public static let notRunning = "Ollama isn't running. Use Settings › AI Cleanup › Set Up Automatically, or open the Ollama app."

    public static func describe(_ error: any Error, model: String? = nil) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet,
                 .timedOut, .dnsLookupFailed, .badServerResponse:
                return notRunning
            default:
                break
            }
        }
        if case CleanupError.badStatus(404) = error {
            let name = model.map { " (\($0))" } ?? ""
            return "The AI model\(name) isn't downloaded. Use Settings › AI Cleanup › Set Up Automatically."
        }
        return error.localizedDescription
    }
}
