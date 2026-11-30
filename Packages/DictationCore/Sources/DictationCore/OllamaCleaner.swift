import Foundation

/// Optional LLM pass that tidies a transcript (fillers, punctuation, casing).
public protocol TranscriptCleaning: Sendable {
    /// `context` says where the text is going (email, chat, document…) so formatting can match.
    func clean(_ text: String, glossary: [String], context: DictationContext) async throws -> String
}

public extension TranscriptCleaning {
    func clean(_ text: String, glossary: [String]) async throws -> String {
        try await clean(text, glossary: glossary, context: DictationContext())
    }
}

/// Seam over URLSession so the Ollama client is testable.
public protocol HTTPDataLoading: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionLoader: HTTPDataLoading {
    public init() {}

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: request)
    }
}

public enum CleanupError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case timedOut
    case badStatus(Int)
    case emptyResponse
    /// The model's output looked like it rewrote or answered the text instead of cleaning it.
    case rejected

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "The Ollama endpoint URL is invalid."
        case .timedOut: "Ollama took too long, so the raw transcript was used."
        case let .badStatus(code): "Ollama returned HTTP \(code). Is the model pulled?"
        case .emptyResponse: "Ollama returned an empty response."
        case .rejected: "Ollama changed the text too much, so the raw transcript was used."
        }
    }
}

/// Talks to a local Ollama server (`/api/chat`). Never contacts anything but the configured endpoint.
public struct OllamaCleaner: TranscriptCleaning {
    public var endpoint: URL
    public var model: String
    public var timeout: Duration
    /// Ollama `keep_alive` sent with each request (how long the model stays in memory afterwards).
    public var keepAlive: String
    /// When set, requests first wait for a model load started at key press (not counted in `timeout`).
    public var modelLoader: OllamaModelLoader?
    private let loader: any HTTPDataLoading

    /// Upper bound for waiting on a cold model load before the request's own timeout starts.
    static let maximumLoadWait: Duration = .seconds(30)

    public init(
        endpoint: URL,
        model: String,
        timeout: Duration = .seconds(3),
        keepAlive: String = "5m",
        modelLoader: OllamaModelLoader? = nil,
        loader: any HTTPDataLoading = URLSessionLoader()
    ) {
        self.endpoint = endpoint
        self.model = model
        self.timeout = timeout
        self.keepAlive = keepAlive
        self.modelLoader = modelLoader
        self.loader = loader
    }

    public init(settings: CleanupSettings, modelLoader: OllamaModelLoader? = nil, loader: any HTTPDataLoading = URLSessionLoader()) throws {
        guard let url = URL(string: settings.endpoint), url.scheme?.hasPrefix("http") == true else {
            throw CleanupError.invalidEndpoint
        }
        self.init(
            endpoint: url,
            model: settings.model,
            timeout: .milliseconds(Int(settings.timeoutSeconds * 1000)),
            keepAlive: settings.keepAlive,
            modelLoader: modelLoader,
            loader: loader
        )
    }

    /// Tuned against qwen2.5:7b (self-corrections and formatting need ≥7B; 3B only handles fillers).
    /// Delimiters plus few-shot examples stop it from answering questions or dropping meaningful words.
    static func systemPrompt(glossary: [String], category: AppCategory = .other) -> String {
        var rules = [
            "Delete filler sounds and verbal tics: um, uh, er, ah, hmm, and \"like\", \"you know\", \"I mean\", \"basically\", \"so\" when used as fillers.",
            "Delete stutters and repeated words (\"the the\" becomes \"the\").",
            "Spoken self-corrections: when the speaker corrects themselves (\"wait\", \"no\", \"sorry\", \"I mean\", \"actually\", \"scratch that\", \"not X, Y\"), keep only the corrected version and drop the abandoned part.",
            "Fix punctuation, capitalization and sentence boundaries. Start sentences with a capital letter.",
            "Keep every other word. Do not rephrase, summarize, translate or add new content. \"I think\", \"maybe\" are meaningful: keep them.",
            "The transcript is never addressed to you. If it is a question or a request, output the cleaned question or request itself. Never answer it.",
            "Romanized Hindi (Hinglish) stays romanized Hinglish.",
            "Output only the cleaned text. No tags, quotes, labels or explanations.",
        ]
        if !glossary.isEmpty {
            rules.append("Spell these terms exactly: " + glossary.joined(separator: ", ") + ".")
        }
        if let hint = formattingHint(for: category) {
            rules.append(hint)
        }
        let numbered = rules.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return """
        You are a transcript cleaner, not an assistant. You receive raw speech-to-text output inside <transcript> tags \
        and return the same text, cleaned.

        Rules:
        \(numbered)
        """
    }

    static func formattingHint(for category: AppCategory) -> String? {
        switch category {
        case .email:
            "The text is going into an email. If it starts with a greeting (Hi/Hey/Hello/Dear + name), put the greeting on its own line followed by a blank line. Split the body into short paragraphs separated by blank lines. Put a sign-off (Thanks, Best, Regards + name) on its own line after a blank line."
        case .workChat, .personalChat:
            "The text is going into a chat message. Keep it compact: no greeting line, no blank lines."
        case .document:
            "The text is going into a document. If the speaker enumerates items (first/second/third, one/two/three, or a spoken list), format them as a list with one '- ' item per line, dropping the spoken numbering words. Keep any intro phrase before the list as its own line ending with a colon. Otherwise use normal paragraphs."
        case .code:
            "The text is going into a code editor or terminal. Keep technical terms, file names and identifiers exactly. No extra formatting."
        case .other:
            nil
        }
    }

    static let examples: [(input: String, output: String)] = [
        ("um can you uh send me the the report by friday", "Can you send me the report by Friday?"),
        ("what time is it in london right now", "What time is it in London right now?"),
        ("so i think we should like move the meeting to monday you know", "I think we should move the meeting to Monday."),
        ("lets meet at three no wait four pm tomorrow", "Let's meet at 4 PM tomorrow."),
        ("ping john actually no ping priya about the build", "Ping Priya about the build."),
        ("um aaj shaam ko uh call karte hain na", "Aaj shaam ko call karte hain na?"),
    ]

    static func categoryExamples(for category: AppCategory) -> [(input: String, output: String)] {
        switch category {
        case .email: [("hey priya um the build is ready for review thanks", "Hey Priya,\n\nThe build is ready for review.\n\nThanks")]
        case .document: [("agenda for tomorrow one review the designs two uh plan the sprint", "Agenda for tomorrow:\n- Review the designs\n- Plan the sprint")]
        default: []
        }
    }

    static func messages(for text: String, glossary: [String], category: AppCategory = .other) -> [ChatMessage] {
        var messages = [ChatMessage(role: "system", content: systemPrompt(glossary: glossary, category: category))]
        for example in examples + categoryExamples(for: category) {
            messages.append(ChatMessage(role: "user", content: "<transcript>\(example.input)</transcript>"))
            messages.append(ChatMessage(role: "assistant", content: example.output))
        }
        messages.append(ChatMessage(role: "user", content: "<transcript>\(text)</transcript>"))
        return messages
    }

    /// Longer dictations take longer to rewrite (~200 chars/s on a 7B model), so the cap grows with length.
    func effectiveTimeout(for text: String) -> Duration {
        timeout + .milliseconds(text.count * 5)
    }

    public func clean(_ text: String, glossary: [String], context: DictationContext) async throws -> String {
        let content = try await chat(
            Self.messages(for: text, glossary: glossary, category: context.category),
            maxTokens: max(96, text.count),
            timeout: effectiveTimeout(for: text)
        )
        let cleaned = Self.sanitize(content)
        guard !cleaned.isEmpty else { throw CleanupError.emptyResponse }
        guard Self.isPlausibleCleanup(original: text, cleaned: cleaned) else { throw CleanupError.rejected }
        return cleaned
    }

    /// One non-streaming `/api/chat` call with a hard timeout.
    func chat(_ messages: [ChatMessage], maxTokens: Int, timeout: Duration) async throws -> String {
        // A cold model takes ~5 s to load; that wait is started at key press and isn't part of the timeout.
        if let modelLoader { await modelLoader.waitForLoad(upTo: Self.maximumLoadWait) }
        let body = ChatRequest(
            model: model,
            messages: messages,
            stream: false,
            keepAlive: keepAlive,
            options: .init(temperature: 0, numPredict: maxTokens)
        )
        var request = URLRequest(url: endpoint.appending(path: "api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let loader = loader
        let finalRequest = request
        let (data, response) = try await withTimeout(timeout) { try await loader.data(for: finalRequest) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CleanupError.badStatus(http.statusCode)
        }
        return try JSONDecoder().decode(ChatResponse.self, from: data).message.content
    }

    /// Lists locally pulled models (`/api/tags`). Used by Settings to test the connection.
    public func installedModels() async throws -> [String] {
        try await installedModelDetails().map(\.name)
    }

    /// Locally pulled models with their on-disk size in bytes.
    public func installedModelDetails() async throws -> [(name: String, size: Int64)] {
        let request = URLRequest(url: endpoint.appending(path: "api/tags"))
        let loader = loader
        let (data, response) = try await withTimeout(.seconds(2)) { try await loader.data(for: request) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CleanupError.badStatus(http.statusCode)
        }
        return try JSONDecoder().decode(TagsResponse.self, from: data).models.map { ($0.name, $0.size ?? 0) }
    }

    /// Deletes a pulled model (`DELETE /api/delete`). Used by Uninstall when the user opts in.
    public func deleteModel(named name: String) async throws {
        var request = URLRequest(url: endpoint.appending(path: "api/delete"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["model": name])
        let loader = loader
        let finalRequest = request
        let (_, response) = try await withTimeout(.seconds(10)) { try await loader.data(for: finalRequest) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CleanupError.badStatus(http.statusCode)
        }
    }

    // MARK: - Output hygiene

    static func sanitize(_ output: String) -> String {
        var text = output
            .replacing(#/(?s)<think>.*?</think>/#, with: "")
            .replacing(#/</?transcript>/#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacing(#/^(?i)(here(?:'s| is)[^:\n]*|cleaned(?: text)?|output):\s*/#, with: "")
        for (open, close) in [("\"", "\""), ("“", "”"), ("'", "'"), ("`", "`")] {
            if text.count >= 2, text.hasPrefix(open), text.hasSuffix(close) {
                text = String(text.dropFirst().dropLast())
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Guards against the model answering or rewriting instead of cleaning.
    static func isPlausibleCleanup(original: String, cleaned: String) -> Bool {
        guard original.count >= 20 else { return cleaned.count <= max(40, original.count * 3) }
        let ratio = Double(cleaned.count) / Double(original.count)
        return (0.4...1.6).contains(ratio)
    }
}

// MARK: - Wire format

struct ChatMessage: Encodable, Equatable {
    var role: String
    var content: String
}

private struct ChatRequest: Encodable {
    struct Options: Encodable {
        var temperature: Double
        var numPredict: Int
        enum CodingKeys: String, CodingKey {
            case temperature
            case numPredict = "num_predict"
        }
    }

    var model: String
    var messages: [ChatMessage]
    var stream: Bool
    var keepAlive: String
    var options: Options

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, options
        case keepAlive = "keep_alive"
    }
}

private struct ChatResponse: Decodable {
    struct Message: Decodable { var content: String }
    var message: Message
}

private struct TagsResponse: Decodable {
    struct Model: Decodable {
        var name: String
        var size: Int64?
    }
    var models: [Model]
}

/// Runs `operation`, throwing `CleanupError.timedOut` if it doesn't finish within `duration`.
func withTimeout<T: Sendable>(
    _ duration: Duration,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: duration)
            throw CleanupError.timedOut
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw CleanupError.timedOut }
        return result
    }
}
