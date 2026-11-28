import DictationCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            ModelSettings(model: model)
                .tabItem { Label("Model", systemImage: "cpu") }
            VocabularySettings(model: model)
                .tabItem { Label("Vocabulary", systemImage: "character.book.closed") }
            CleanupSettingsView(model: model)
                .tabItem { Label("AI Cleanup", systemImage: "sparkles") }
            HistorySettings(model: model)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
        }
        .padding(.top, 8)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let model: AppModel
    @State private var devices: [AudioInputDevice] = []

    var body: some View {
        Form {
            Section("Dictation") {
                Picker("Hold to talk", selection: model.binding(\.hotkey)) {
                    ForEach(HotkeyTrigger.allCases) { Text($0.displayName).tag($0) }
                }
                if model.settings.hotkey == .fn {
                    Text("Set System Settings › Keyboard › “Press 🌐 key to” › **Do Nothing**, or macOS will also open the emoji picker or Dictation.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Language", selection: model.binding(\.languageMode)) {
                    ForEach(LanguageMode.allCases) { Text($0.displayName).tag($0) }
                }
                if model.settings.languageMode != .english,
                   WhisperModelOption.catalog.first(where: { $0.variant == model.settings.modelVariant })?.multilingual == false {
                    Label("The selected model is English-only. Pick a multilingual model in the Model tab.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if model.settings.languageMode == .hinglish {
                    Text("Whisper writes Hindi in Devanagari, and LocalFlow converts it to Roman script. Turn on AI Cleanup for more natural Hinglish spelling.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Microphone", selection: model.binding(\.inputDeviceUID)) {
                    Text("System Default").tag(String?.none)
                    ForEach(devices) { Text($0.name).tag(Optional($0.uid)) }
                }
                Toggle("Sound cues on start and stop", isOn: model.binding(\.soundEffects))
                Toggle("Add a space after each insertion", isOn: model.binding(\.appendTrailingSpace))
            }

            Section("System") {
                Toggle("Launch LocalFlow at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if let error = model.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                LabeledContent("Permissions") {
                    HStack {
                        PermissionBadge(title: "Mic", granted: model.permissions.microphone)
                        PermissionBadge(title: "Accessibility", granted: model.permissions.accessibility)
                        PermissionBadge(title: "Hotkey", granted: model.isHotkeyActive)
                        Button("Setup Guide…") { model.showOnboarding() }
                    }
                }
            }

            Section("Updates") {
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { model.updates.automaticallyChecksForUpdates },
                    set: { model.updates.automaticallyChecksForUpdates = $0 }
                ))
                LabeledContent("Version") {
                    HStack {
                        Text(UpdateController.currentVersion)
                        Button("Check Now") { model.updates.checkForUpdates() }
                            .disabled(!model.updates.canCheckForUpdates)
                    }
                }
                Text("Updates come from GitHub Releases, are verified with LocalFlow's signing key, and install with one click. Checking sends no personal data.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Uninstall") {
                HStack {
                    Text("Remove LocalFlow and choose whether to keep your history, settings and models.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Uninstall LocalFlow…", role: .destructive) { model.showUninstall() }
                }
            }

            Section {
                Text("Tips: press **Esc** while transcribing to cancel. Pressing another key while holding the hotkey cancels too, so ⌥ shortcuts keep working.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { devices = AudioDevices.inputDevices() }
    }
}

private struct PermissionBadge: View {
    let title: String
    let granted: Bool

    var body: some View {
        Label(title, systemImage: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(granted ? .green : .red)
            .font(.caption)
    }
}

// MARK: - Model

private struct ModelSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(WhisperModelOption.catalog) { option in
                    ModelRow(model: model, option: option)
                }
            } header: {
                Text("Whisper model")
            } footer: {
                Text("Models download once from Hugging Face into ~/Library/Application Support/LocalFlow/Models. After that, transcription is fully offline. The first load of a model compiles it for your chip, which can take a few minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Status") {
                LabeledContent("Current", value: model.modelManager.state.shortDescription)
                if case let .downloading(fraction) = model.modelManager.state {
                    ProgressView(value: fraction)
                }
                if case .failed = model.modelManager.state {
                    Button("Retry") { model.retryModelLoad() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModelRow: View {
    let model: AppModel
    let option: WhisperModelOption

    private var isSelected: Bool { model.settings.modelVariant == option.variant }

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(option.title).font(.headline)
                    Text(option.size).font(.caption).foregroundStyle(.secondary)
                    if model.modelManager.isDownloaded(option.variant) {
                        Text("Downloaded").font(.caption2).padding(.horizontal, 5).background(.green.opacity(0.2), in: Capsule())
                    }
                }
                Text(option.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !isSelected {
                Button("Use") { model.update { $0.modelVariant = option.variant } }
                    .disabled(model.modelManager.state.isBusy)
                if model.modelManager.isDownloaded(option.variant) {
                    Button(role: .destructive) { model.modelManager.delete(option.variant) } label: {
                        Image(systemName: "trash")
                    }
                    .help("Delete the downloaded model files")
                }
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Vocabulary

private struct VocabularySettings: View {
    let model: AppModel
    @State private var sample = "we built core learnly in swift ui and deploy on kubernetes"
    @State private var preview = ""

    var body: some View {
        Form {
            Section {
                ForEach(model.settings.vocabulary) { entry in
                    VocabularyRow(model: model, entry: entry)
                }
                Button {
                    model.update { $0.vocabulary.append(VocabularyEntry(term: "")) }
                } label: {
                    Label("Add Term", systemImage: "plus")
                }
            } header: {
                Text("Your terms")
            } footer: {
                Text("Spacing and casing variants are fixed automatically (“core learnly” → CoreLearnly, “swift ui” → SwiftUI). Add aliases for other mis-hearings, separated by commas.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Options") {
                Toggle("Also hint these terms to Whisper (glossary prompt)", isOn: model.binding(\.biasWhisperWithVocabulary))
                Text("Helps Whisper spell unusual words. Turn it off if you see glossary words appearing that you didn't say.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Try it") {
                TextField("Sample transcript", text: $sample)
                LabeledContent("Result") { Text(preview).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .task(id: "\(sample)|\(model.settings.vocabulary)") {
            preview = CustomVocabulary(entries: model.settings.vocabulary).apply(to: sample)
        }
    }
}

private struct VocabularyRow: View {
    let model: AppModel
    let entry: VocabularyEntry
    @State private var term: String
    @State private var aliases: String

    init(model: AppModel, entry: VocabularyEntry) {
        self.model = model
        self.entry = entry
        _term = State(initialValue: entry.term)
        _aliases = State(initialValue: entry.aliases.joined(separator: ", "))
    }

    var body: some View {
        HStack {
            TextField("Term", text: $term)
                .frame(width: 170)
            TextField("Aliases (optional)", text: $aliases)
            Button(role: .destructive) {
                model.update { $0.vocabulary.removeAll { $0.id == entry.id } }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
        }
        .onChange(of: term) { save() }
        .onChange(of: aliases) { save() }
    }

    private func save() {
        let parsed = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        model.update { settings in
            guard let index = settings.vocabulary.firstIndex(where: { $0.id == entry.id }) else { return }
            settings.vocabulary[index].term = term
            settings.vocabulary[index].aliases = parsed
        }
    }
}

// MARK: - Cleanup

private struct CleanupSettingsView: View {
    let model: AppModel
    @State private var sample = "um so basically i think we should uh ship the swift ui build today you know"
    @State private var result = ""
    @State private var note = ""
    @State private var isTesting = false

    var body: some View {
        Form {
            Section {
                Toggle("Clean up transcripts with a local LLM", isOn: model.binding(\.cleanup.enabled))
                Text("Removes filler words and fixes punctuation and casing using Ollama on this Mac. If Ollama is off, slow or misbehaves, the raw transcript is pasted instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Ollama") {
                TextField("Model", text: model.binding(\.cleanup.model))
                TextField("Endpoint", text: model.binding(\.cleanup.endpoint))
                LabeledContent("Timeout") {
                    Stepper(value: model.binding(\.cleanup.timeoutSeconds), in: 1...10, step: 0.5) {
                        Text(String(format: "%.1f s", model.settings.cleanup.timeoutSeconds))
                    }
                }
                HStack {
                    Button("Check Connection") { Task { await model.refreshOllamaStatus(warmUp: true) } }
                    statusView
                }
            }

            Section("Try it") {
                TextField("Sample", text: $sample, axis: .vertical).lineLimit(2...4)
                HStack {
                    Button(isTesting ? "Cleaning…" : "Run Cleanup") {
                        isTesting = true
                        Task {
                            let output = await model.previewRefinement(of: sample, useCleanup: true)
                            result = output.text
                            note = output.note
                            isTesting = false
                        }
                    }
                    .disabled(isTesting)
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if !result.isEmpty {
                    Text(result).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshOllamaStatus() }
    }

    @ViewBuilder private var statusView: some View {
        switch model.ollamaStatus {
        case .unknown:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
        case let .connected(models):
            if models.contains(model.settings.cleanup.model) {
                Label("Connected, \(model.settings.cleanup.model) installed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.caption)
            } else {
                VStack(alignment: .leading) {
                    Label("Connected, but \(model.settings.cleanup.model) isn't pulled.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption)
                    Text("Run: ollama pull \(model.settings.cleanup.model)  •  Installed: \(models.joined(separator: ", "))")
                        .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        case let .unavailable(message):
            Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
        }
    }
}

// MARK: - History

private struct HistorySettings: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.history.records.isEmpty {
                ContentUnavailableView("No transcripts yet", systemImage: "waveform",
                                       description: Text("Your last \(TranscriptHistory.defaultLimit) dictations appear here, stored only on this Mac."))
            } else {
                List(model.history.records) { record in
                    HistoryRow(model: model, record: record)
                }
                HStack {
                    Text("Last \(TranscriptHistory.defaultLimit) dictations, stored locally in ~/Library/Application Support/LocalFlow/history.json")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear All", role: .destructive) { model.clearHistory() }
                }
                .padding(10)
            }
        }
    }
}

private struct HistoryRow: View {
    let model: AppModel
    let record: TranscriptRecord
    @State private var showRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(record.text).textSelection(.enabled)
            if showRaw, record.rawText != record.text {
                Text("Raw: \(record.rawText)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 10) {
                Text(record.date, format: .dateTime.day().month().hour().minute())
                Text(String(format: "%.1f s", record.durationSeconds))
                if record.cleanedByLLM { Label("AI cleaned", systemImage: "sparkles") }
                Spacer()
                if record.rawText != record.text {
                    Button(showRaw ? "Hide Raw" : "Show Raw") { showRaw.toggle() }
                }
                Button("Copy") { model.copy(record) }
                Button(role: .destructive) { model.deleteHistoryRecord(record) } label: { Image(systemName: "trash") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
