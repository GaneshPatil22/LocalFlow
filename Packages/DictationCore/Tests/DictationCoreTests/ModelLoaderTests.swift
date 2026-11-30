import Foundation
import Testing
@testable import DictationCore

/// Fake Ollama: `/api/generate` (model load) takes `loadDelay`; `/api/chat` answers at once.
actor SlowLoadOllama: HTTPDataLoading {
    let loadDelay: Duration
    private(set) var events: [String] = []
    private(set) var bodies: [String: [String]] = [:]

    init(loadDelay: Duration) { self.loadDelay = loadDelay }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url!.lastPathComponent
        bodies[path, default: []].append(request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "")
        events.append("\(path) start")
        if path == "generate" { try await Task.sleep(for: loadDelay) }
        events.append("\(path) end")
        let reply = path == "chat" ? #"{"message":{"content":"I think we should ship it today."}}"# : "{}"
        return (Data(reply.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite("Model loading")
struct ModelLoaderTests {
    let endpoint = URL(string: "http://127.0.0.1:11434")!

    @Test func cleanupWaitsForKeyPressLoadInsteadOfTimingOut() async throws {
        let ollama = SlowLoadOllama(loadDelay: .milliseconds(400))
        let modelLoader = OllamaModelLoader(endpoint: endpoint, model: "qwen2.5:7b", keepAlive: "5m", loader: ollama)
        // 100 ms timeout, 400 ms cold load: only works because the load wait isn't counted.
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "qwen2.5:7b", timeout: .milliseconds(100),
                                    modelLoader: modelLoader, loader: ollama)
        await modelLoader.preload()
        let cleaned = try await cleaner.clean("um I think we should uh ship it today", glossary: [])
        #expect(cleaned == "I think we should ship it today.")
        #expect(await ollama.events == ["generate start", "generate end", "chat start", "chat end"])
        #expect(await !modelLoader.isLoading)
    }

    @Test func preloadIsIgnoredWhileOneIsRunning() async {
        let ollama = SlowLoadOllama(loadDelay: .milliseconds(200))
        let modelLoader = OllamaModelLoader(endpoint: endpoint, model: "m", keepAlive: "5m", loader: ollama)
        await modelLoader.preload()
        await modelLoader.preload()
        await modelLoader.waitForLoad(upTo: .seconds(5))
        #expect(await ollama.bodies["generate"]?.count == 1)
    }

    @Test func waitForLoadGivesUpAtTheLimit() async {
        let ollama = SlowLoadOllama(loadDelay: .seconds(10))
        let modelLoader = OllamaModelLoader(endpoint: endpoint, model: "m", keepAlive: "5m", loader: ollama)
        await modelLoader.preload()
        let start = ContinuousClock.now
        await modelLoader.waitForLoad(upTo: .milliseconds(100))
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func noPreloadMeansNoWait() async throws {
        let ollama = SlowLoadOllama(loadDelay: .zero)
        let modelLoader = OllamaModelLoader(endpoint: endpoint, model: "m", keepAlive: "5m", loader: ollama)
        let cleaner = OllamaCleaner(endpoint: endpoint, model: "m", modelLoader: modelLoader, loader: ollama)
        _ = try await cleaner.clean("um I think we should uh ship it today", glossary: [])
        #expect(await ollama.events == ["chat start", "chat end"])
    }

    @Test func keepAliveComesFromSettings() async throws {
        var settings = CleanupSettings()
        #expect(settings.keepLoadedMinutes == 5)
        #expect(settings.keepAlive == "5m")
        settings.keepLoadedMinutes = 0
        let ollama = SlowLoadOllama(loadDelay: .zero)
        let modelLoader = try OllamaModelLoader(settings: settings, loader: ollama)
        let cleaner = try OllamaCleaner(settings: settings, modelLoader: modelLoader, loader: ollama)
        await modelLoader.preload()
        _ = try await cleaner.clean("um I think we should uh ship it today", glossary: [])
        // "Unload right away": the preload still keeps the model long enough for this dictation…
        #expect(await ollama.bodies["generate"]?.first?.contains(#""keep_alive":"2m""#) == true)
        // …and the cleanup request then unloads it.
        #expect(await ollama.bodies["chat"]?.first?.contains(#""keep_alive":"0m""#) == true)
    }

    @Test func unloadSendsKeepAliveZero() async {
        let ollama = SlowLoadOllama(loadDelay: .zero)
        let modelLoader = OllamaModelLoader(endpoint: endpoint, model: "qwen2.5:7b", keepAlive: "5m", loader: ollama)
        await modelLoader.unload()
        let body = await ollama.bodies["generate"]?.first ?? ""
        #expect(body.contains(#""keep_alive":"0m""#))
        #expect(body.contains(#""model":"qwen2.5:7b""#))
        #expect(modelLoader.unloadRequest.url?.path == "/api/generate")
    }

    @Test func oldSettingsDefaultToFiveMinutes() throws {
        let json = #"{"enabled":true,"model":"qwen2.5:7b","endpoint":"http://127.0.0.1:11434","timeoutSeconds":3}"#
        let settings = try JSONDecoder().decode(CleanupSettings.self, from: Data(json.utf8))
        #expect(settings.keepLoadedMinutes == 5)
        #expect(settings.enabled)
    }
}
