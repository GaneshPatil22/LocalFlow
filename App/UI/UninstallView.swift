import DictationCore
import SwiftUI

/// Uninstall with a choice of what to keep. The defaults free disk space but keep history and settings.
struct UninstallView: View {
    let model: AppModel
    @State private var options = UninstallOptions.keepMyData
    @State private var info: AppModel.UninstallInfo?
    @State private var isConfirming = false
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "trash.circle.fill").font(.system(size: 40)).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Uninstall LocalFlow").font(.title2.bold())
                    Text("Choose what to remove. Anything you keep is picked up again if you reinstall.")
                        .foregroundStyle(.secondary)
                }
            }

            GroupBox("Always removed") {
                VStack(alignment: .leading, spacing: 4) {
                    bullet("LocalFlow.app (moved to the Trash)")
                    bullet("Launch at login item")
                    bullet("LocalFlow's Microphone and Accessibility permissions")
                    bullet("Caches and temporary files")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("Also remove") {
                VStack(alignment: .leading, spacing: 10) {
                    choice("Speech models", detail: size(info?.modelsBytes), isOn: $options.removeModels)
                    choice("Transcript history and dictation log", detail: info.map { "\($0.historyCount) dictations" }, isOn: $options.removeHistory)
                    choice("Settings and vocabulary", detail: info?.settingsSummary, isOn: $options.removeSettings)
                    if let ollama = info?.ollamaModel {
                        choice("Ollama cleanup model (\(ollama.name))",
                               detail: "\(size(ollama.bytes) ?? "") · only if no other app uses it",
                               isOn: $options.removeOllamaModel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            HStack {
                Button("Keep My Data") { options = .keepMyData }
                Button("Remove Everything") {
                    options = .everything
                    if info?.ollamaModel == nil { options.removeOllamaModel = false }
                }
            }
            .controlSize(.small)

            Text("Ollama itself isn't removed, because other apps may use it. To remove it, quit Ollama and drag it to the Trash, or run `brew uninstall ollama`.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            HStack {
                if isWorking {
                    ProgressView().controlSize(.small)
                    Text("Uninstalling…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { model.closeUninstall() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("Uninstall…", role: .destructive) { isConfirming = true }
                    .disabled(isWorking)
            }
        }
        .padding(24)
        .task { info = await model.uninstallInfo() }
        .confirmationDialog("Uninstall LocalFlow?", isPresented: $isConfirming) {
            Button("Uninstall", role: .destructive) {
                isWorking = true
                Task { await model.performUninstall(options) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmationSummary)
        }
    }

    private var confirmationSummary: String {
        var removed = ["the app, login item, permissions and caches"]
        if options.removeModels { removed.append("speech models") }
        if options.removeHistory { removed.append("transcript history") }
        if options.removeSettings { removed.append("settings and vocabulary") }
        if options.removeOllamaModel, let name = info?.ollamaModel?.name { removed.append("the Ollama model \(name)") }
        return "This removes " + removed.joined(separator: ", ") + ". Deleted data can't be recovered."
    }

    private func bullet(_ text: String) -> some View {
        Label(text, systemImage: "checkmark").font(.callout)
    }

    private func choice(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .toggleStyle(.checkbox)
    }

    private func size(_ bytes: Int64?) -> String? {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
}
