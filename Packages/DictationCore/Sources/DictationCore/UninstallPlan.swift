import Foundation

/// What the user chose to remove when uninstalling. The app bundle, login item, permissions and
/// caches are always removed; these flags cover the user's data.
public struct UninstallOptions: Equatable, Sendable {
    public var removeModels: Bool
    public var removeHistory: Bool
    public var removeSettings: Bool
    /// Delete the Ollama cleanup model via Ollama's API (Ollama itself is never uninstalled).
    public var removeOllamaModel: Bool

    public init(removeModels: Bool = true, removeHistory: Bool = false, removeSettings: Bool = false, removeOllamaModel: Bool = false) {
        self.removeModels = removeModels
        self.removeHistory = removeHistory
        self.removeSettings = removeSettings
        self.removeOllamaModel = removeOllamaModel
    }

    public static let everything = UninstallOptions(removeModels: true, removeHistory: true, removeSettings: true, removeOllamaModel: true)
    /// Frees the disk space (models, caches) but keeps history, settings and vocabulary for a reinstall.
    public static let keepMyData = UninstallOptions(removeModels: true, removeHistory: false, removeSettings: false, removeOllamaModel: false)
}

/// The concrete list of things an uninstall will delete. Pure: computed from paths, no side effects,
/// so it is unit-tested; the app executes it.
public struct UninstallPlan: Equatable, Sendable {
    /// Files and folders to delete permanently (missing ones are skipped).
    public var pathsToDelete: [URL]
    /// Remove the app's UserDefaults domain (settings, vocabulary, cached model paths).
    public var removesSettingsDomain: Bool
    /// Ollama model to delete through Ollama's API, if any.
    public var ollamaModelToDelete: String?

    public static func make(
        options: UninstallOptions,
        home: URL,
        bundleIdentifier: String,
        ollamaModel: String?
    ) -> UninstallPlan {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        let appSupport = library.appending(path: "Application Support/LocalFlow", directoryHint: .isDirectory)

        var paths: [URL] = []

        // User data in Application Support.
        if options.removeModels && options.removeHistory {
            paths.append(appSupport) // everything LocalFlow ever stored there
        } else {
            if options.removeModels { paths.append(appSupport.appending(path: "Models", directoryHint: .isDirectory)) }
            if options.removeHistory {
                paths.append(appSupport.appending(path: "history.json"))
                paths.append(appSupport.appending(path: "dictation-log.jsonl"))
                paths.append(appSupport.appending(path: "Recordings", directoryHint: .isDirectory))
            }
        }

        // Always: caches and other system-managed per-app leftovers (incl. Sparkle's update cache).
        paths += [
            library.appending(path: "Caches/\(bundleIdentifier)", directoryHint: .isDirectory),
            library.appending(path: "HTTPStorages/\(bundleIdentifier)", directoryHint: .isDirectory),
            library.appending(path: "HTTPStorages/\(bundleIdentifier).binarycookies"),
            library.appending(path: "Saved Application State/\(bundleIdentifier).savedState", directoryHint: .isDirectory),
            library.appending(path: "WebKit/\(bundleIdentifier)", directoryHint: .isDirectory),
        ]

        if options.removeSettings {
            paths.append(library.appending(path: "Preferences/\(bundleIdentifier).plist"))
        }

        let model = ollamaModel?.trimmingCharacters(in: .whitespaces)
        return UninstallPlan(
            pathsToDelete: paths,
            removesSettingsDomain: options.removeSettings,
            ollamaModelToDelete: options.removeOllamaModel && !(model ?? "").isEmpty ? model : nil
        )
    }
}
