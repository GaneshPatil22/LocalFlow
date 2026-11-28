import AppKit
import DictationCore

/// Executes an `UninstallPlan`. Only ever deletes the paths the plan lists (all inside LocalFlow's
/// own folders), the configured Ollama model if the user opted in, and LocalFlow's own TCC entries.
enum Uninstaller {
    struct Report {
        var freedBytes: Int64 = 0
        var failures: [String] = []
    }

    static func run(_ plan: UninstallPlan, cleanupSettings: CleanupSettings) async -> Report {
        var report = Report()

        if let model = plan.ollamaModelToDelete {
            do {
                let cleaner = try OllamaCleaner(settings: cleanupSettings)
                let size = (try? await cleaner.installedModelDetails().first { $0.name == model }?.size) ?? 0
                try await cleaner.deleteModel(named: model)
                report.freedBytes += size
            } catch {
                report.failures.append("Couldn't delete the Ollama model \(model) (\(error.localizedDescription)). Remove it with: ollama rm \(model)")
            }
        }

        let paths = plan.pathsToDelete
        let fileResult = await Task.detached { deleteFiles(paths) }.value
        report.freedBytes += fileResult.freed
        report.failures += fileResult.failures
        return report
    }

    nonisolated static func deleteFiles(_ paths: [URL]) -> (freed: Int64, failures: [String]) {
        var freed: Int64 = 0
        var failures: [String] = []
        let fileManager = FileManager.default
        for url in paths where fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
            let size = allocatedSize(of: url)
            do {
                try fileManager.removeItem(at: url)
                freed += size
            } catch {
                failures.append("Couldn't delete \(url.path(percentEncoded: false)): \(error.localizedDescription)")
            }
        }
        return (freed, failures)
    }

    /// Disk usage of a file or folder (allocated size, like Finder's "on disk").
    nonisolated static func allocatedSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard values.isDirectory == true else { return Int64(values.totalFileAllocatedSize ?? 0) }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        while let file = enumerator.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Removes LocalFlow's entries from Privacy & Security (Microphone, Accessibility, Input Monitoring…).
    static func resetPermissions(bundleIdentifier: String?) {
        guard let bundleIdentifier else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/tccutil")
        process.arguments = ["reset", "All", bundleIdentifier]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    /// Moves the running app to the Trash (recoverable). Returns a message if that wasn't possible.
    @MainActor
    static func moveAppToTrash() -> String? {
        let bundleURL = Bundle.main.bundleURL
        do {
            try FileManager.default.trashItem(at: bundleURL, resultingItemURL: nil)
            return nil
        } catch {
            NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
            return "Couldn't move LocalFlow.app to the Trash (\(error.localizedDescription)). Drag it to the Trash from the Finder window that just opened."
        }
    }
}
