import AppKit
import DictationCore
import SwiftUI

struct MenuView: View {
    let model: AppModel

    var body: some View {
        if let version = model.updates.availableVersion {
            Button("⬆︎ Update Available: LocalFlow \(version)…") { model.updates.checkForUpdates() }
            Divider()
        }
        Text(model.statusLine)

        if case let .failed(message) = model.dictation.phase {
            Text("Last error: \(message)")
        }
        if model.settings.cleanup.enabled, case .unavailable = model.ollamaStatus {
            Text("Cleanup: Ollama isn't running, so raw transcripts are used")
            Button("Set Up AI Cleanup…") { model.showOllamaSetup() }
        }

        if !model.missingPermissions.isEmpty {
            Divider()
            Button("Finish Setup (permissions missing)…") { model.showOnboarding() }
        }
        if !model.isHotkeyActive && (model.permissions.inputMonitoring || model.permissions.accessibility) {
            Button("Relaunch LocalFlow") { model.relaunch() }
        }

        Divider()

        if !model.history.records.isEmpty {
            Menu("Paste Recent Transcript") {
                ForEach(model.history.records.prefix(10)) { record in
                    Button(Self.truncated(record.text)) { model.pasteAgain(record) }
                }
                Divider()
                Button("Show All in Settings…") { model.showSettings() }
            }
        }

        Picker("Hotkey", selection: model.binding(\.hotkey)) {
            ForEach(HotkeyTrigger.allCases) { Text($0.displayName).tag($0) }
        }
        Picker("Language", selection: model.binding(\.languageMode)) {
            ForEach(LanguageMode.allCases) { Text($0.displayName).tag($0) }
        }
        Picker("Translate To", selection: model.binding(\.translateTo)) {
            Text("Off").tag(String?.none)
            ForEach(TranslationLanguage.all, id: \.self) { Text($0).tag(Optional($0)) }
        }
        Toggle("AI Cleanup (Ollama)", isOn: model.binding(\.cleanup.enabled))

        if case .failed = model.modelManager.state {
            Button("Retry Loading Model") { model.retryModelLoad() }
        }

        Divider()

        Button("Settings…") { model.showSettings() }
            .keyboardShortcut(",")
        Button("How to Use LocalFlow…") { model.showHowTo() }
        Button("Setup Guide…") { model.showOnboarding() }
        Button("Check for Updates…") { model.updates.checkForUpdates() }
            .disabled(!model.updates.canCheckForUpdates)
        Button("Quit LocalFlow") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
        Text("LocalFlow \(UpdateController.currentVersion)")
    }

    private static func truncated(_ text: String) -> String {
        text.count > 60 ? String(text.prefix(57)) + "…" : text
    }
}
