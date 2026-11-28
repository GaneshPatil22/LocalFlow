import Foundation
import Testing
@testable import DictationCore

@Suite("UninstallPlan")
struct UninstallPlanTests {
    let home = URL(filePath: "/Users/tester", directoryHint: .isDirectory)
    let bundleID = "com.example.LocalFlow"

    private func paths(_ plan: UninstallPlan) -> [String] {
        plan.pathsToDelete.map { $0.path(percentEncoded: false).replacingOccurrences(of: "/Users/tester/Library/", with: "") }
    }

    private let alwaysRemoved = [
        "Caches/com.example.LocalFlow/",
        "HTTPStorages/com.example.LocalFlow/",
        "HTTPStorages/com.example.LocalFlow.binarycookies",
        "Saved Application State/com.example.LocalFlow.savedState/",
        "WebKit/com.example.LocalFlow/",
    ]

    @Test func defaultRemovesModelsButKeepsHistoryAndSettings() {
        let plan = UninstallPlan.make(options: UninstallOptions(), home: home, bundleIdentifier: bundleID, ollamaModel: "qwen2.5:3b")
        #expect(paths(plan) == ["Application Support/LocalFlow/Models/"] + alwaysRemoved)
        #expect(!plan.removesSettingsDomain)
        #expect(plan.ollamaModelToDelete == nil)
    }

    @Test func keepMyDataEqualsDefault() {
        #expect(UninstallOptions.keepMyData == UninstallOptions())
    }

    @Test func everythingRemovesWholeAppSupportFolderSettingsAndOllamaModel() {
        let plan = UninstallPlan.make(options: .everything, home: home, bundleIdentifier: bundleID, ollamaModel: "qwen2.5:3b")
        #expect(paths(plan) == ["Application Support/LocalFlow/"] + alwaysRemoved + ["Preferences/com.example.LocalFlow.plist"])
        #expect(plan.removesSettingsDomain)
        #expect(plan.ollamaModelToDelete == "qwen2.5:3b")
    }

    @Test func historyOnly() {
        let options = UninstallOptions(removeModels: false, removeHistory: true)
        let plan = UninstallPlan.make(options: options, home: home, bundleIdentifier: bundleID, ollamaModel: nil)
        #expect(paths(plan) == ["Application Support/LocalFlow/history.json", "Application Support/LocalFlow/dictation-log.jsonl", "Application Support/LocalFlow/Recordings/"] + alwaysRemoved)
    }

    @Test func keepingEverythingStillRemovesCaches() {
        let options = UninstallOptions(removeModels: false, removeHistory: false, removeSettings: false)
        let plan = UninstallPlan.make(options: options, home: home, bundleIdentifier: bundleID, ollamaModel: nil)
        #expect(paths(plan) == alwaysRemoved)
    }

    @Test func blankOllamaModelIsIgnored() {
        let plan = UninstallPlan.make(options: .everything, home: home, bundleIdentifier: bundleID, ollamaModel: "  ")
        #expect(plan.ollamaModelToDelete == nil)
    }

    @Test func neverTouchesAnythingOutsideLocalFlowsOwnLocations() {
        let plan = UninstallPlan.make(options: .everything, home: home, bundleIdentifier: bundleID, ollamaModel: nil)
        for path in plan.pathsToDelete.map({ $0.path(percentEncoded: false) }) {
            #expect(path.hasPrefix("/Users/tester/Library/"))
            #expect(path.contains("LocalFlow"))
        }
    }
}

@Suite("Ollama model management")
struct OllamaModelManagementTests {
    let endpoint = URL(string: "http://127.0.0.1:11434")!

    @Test func listsModelSizes() async throws {
        let loader = FakeLoader(json: #"{"models":[{"name":"qwen2.5:3b","size":1929912432},{"name":"x"}]}"#)
        let details = try await OllamaCleaner(endpoint: endpoint, model: "m", loader: loader).installedModelDetails()
        #expect(details.map(\.name) == ["qwen2.5:3b", "x"])
        #expect(details.map(\.size) == [1_929_912_432, 0])
    }

    @Test func deletesModelWithDeleteRequest() async throws {
        let loader = FakeLoader(json: "")
        try await OllamaCleaner(endpoint: endpoint, model: "m", loader: loader).deleteModel(named: "qwen2.5:3b")
        let request = try #require(loader.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/delete")
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
        #expect(body == ["model": "qwen2.5:3b"])
    }

    @Test func deleteFailureThrows() async {
        let loader = FakeLoader(json: #"{"error":"not found"}"#)
        loader.status = 404
        await #expect(throws: CleanupError.badStatus(404)) {
            try await OllamaCleaner(endpoint: endpoint, model: "m", loader: loader).deleteModel(named: "nope")
        }
    }
}
