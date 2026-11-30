import Foundation
import Testing
@testable import DictationCore

@Suite("Ollama setup")
struct OllamaSetupTests {
    @Test func pullProgressSumsLayers() throws {
        var progress = OllamaPullProgress()
        try progress.apply(line: #"{"status":"pulling manifest"}"#)
        #expect(progress.fraction == nil)
        try progress.apply(line: #"{"status":"pulling a1","digest":"sha256:a1","total":1000,"completed":250}"#)
        try progress.apply(line: #"{"status":"pulling b2","digest":"sha256:b2","total":1000}"#)
        #expect(progress.fraction == 0.125)
        try progress.apply(line: #"{"status":"pulling a1","digest":"sha256:a1","total":1000,"completed":1000}"#)
        try progress.apply(line: #"{"status":"pulling b2","digest":"sha256:b2","total":1000,"completed":1000}"#)
        #expect(progress.fraction == 1)
        #expect(progress.downloadedBytes == 2000)
        #expect(!progress.isSuccess)
        try progress.apply(line: #"{"status":"verifying sha256 digest"}"#)
        try progress.apply(line: #"{"status":"success"}"#)
        #expect(progress.isSuccess)
        #expect(progress.status == "success")
    }

    @Test func pullProgressIgnoresJunkAndNeverGoesBackwards() throws {
        var progress = OllamaPullProgress()
        try progress.apply(line: "")
        try progress.apply(line: "not json")
        try progress.apply(line: #"{"digest":"d","total":100,"completed":60}"#)
        try progress.apply(line: #"{"digest":"d","total":100,"completed":10}"#)
        #expect(progress.fraction == 0.6)
    }

    @Test func pullErrorThrows() {
        var progress = OllamaPullProgress()
        #expect(throws: OllamaPullProgress.PullError(message: "pull model manifest: file does not exist")) {
            try progress.apply(line: #"{"error":"pull model manifest: file does not exist"}"#)
        }
    }

    @Test func pullRequestBody() throws {
        let json = String(decoding: try JSONEncoder().encode(OllamaPullRequest(model: "qwen2.5:7b")), as: UTF8.self)
        #expect(json.contains(#""model":"qwen2.5:7b""#))
        #expect(json.contains(#""stream":true"#))
    }

    @Test func modelDependsOnMemory() {
        let gb: UInt64 = 1_073_741_824
        #expect(OllamaSetup.recommendedModel(physicalMemory: 8 * gb) == "qwen2.5:3b")
        #expect(OllamaSetup.recommendedModel(physicalMemory: 16 * gb) == "qwen2.5:7b")
        #expect(OllamaSetup.recommendedModel(physicalMemory: 64 * gb) == "qwen2.5:7b")
    }

    @Test func onlyLocalEndpointsCanBeSetUp() {
        #expect(OllamaSetup.isLocal("http://127.0.0.1:11434"))
        #expect(OllamaSetup.isLocal("http://localhost:11434"))
        #expect(!OllamaSetup.isLocal("http://192.168.1.5:11434"))
        #expect(!OllamaSetup.isLocal("nonsense"))
    }

    @Test func connectionErrorsSayWhatToDo() {
        #expect(OllamaErrorMessage.describe(URLError(.cannotConnectToHost)) == OllamaErrorMessage.notRunning)
        #expect(OllamaErrorMessage.describe(CleanupError.badStatus(404), model: "qwen2.5:7b").contains("qwen2.5:7b"))
        #expect(OllamaErrorMessage.describe(CleanupError.timedOut) == CleanupError.timedOut.localizedDescription)
    }
}
