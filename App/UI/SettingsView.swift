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
            SnippetSettings(model: model)
                .tabItem { Label("Snippets", systemImage: "text.badge.plus") }
            StyleSettingsView(model: model)
                .tabItem { Label("Styles", systemImage: "textformat") }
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
                Toggle("Reduce background noise", isOn: model.binding(\.noiseSuppression))
                Text("Uses Apple's voice processing (the same as FaceTime) to suppress noise and even out your volume. Helps in noisy places or when you speak quietly.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Sound cues on start and stop", isOn: model.binding(\.soundEffects))
                Toggle("Add a space after each insertion", isOn: model.binding(\.appendTrailingSpace))
            }

            Section {
                Toggle("Edit selected text by voice", isOn: model.binding(\.voiceEditingEnabled))
                if model.settings.voiceEditingEnabled {
                    Picker("Hold to edit", selection: model.binding(\.editHotkey)) {
                        ForEach(HotkeyTrigger.allCases.filter { $0 != model.settings.hotkey }) { Text($0.displayName).tag($0) }
                    }
                    if model.settings.editHotkey == model.settings.hotkey {
                        Label("This is also your dictation key. Pick a different one.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Text("Select text in any app, hold \(model.settings.editHotkey.shortName) and say what to change: “make it shorter”, “change Friday to Monday”, “make it more formal”, “turn this into bullet points”, “translate to Hindi”. The selection is replaced with the result. Uses your Ollama model from AI Cleanup (\(model.settings.cleanup.model)).")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Voice editing")
            }

            Section {
                Picker("Translate dictation to", selection: model.binding(\.translateTo)) {
                    Text("Off (keep the language I speak)").tag(String?.none)
                    ForEach(TranslationLanguage.all, id: \.self) { Text($0).tag(Optional($0)) }
                }
                Text("Speak in one language, paste in another. Set **Language** above to the language you speak (or Auto-detect). Translation runs on your Ollama model and also removes fillers. It adds about 0.3–2 s, and quality is best for major languages. Translations into Hindi can have spelling slips on 7B models.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Translation")
            }

            Section {
                Toggle("Use text on screen to spell names and terms", isOn: model.binding(\.useScreenContext))
                Text("When you start dictating, LocalFlow reads the text around your cursor and picks out names and terms (like Shayaan, CoreLearnly or API) so Whisper and the AI spell them the same way. It's read locally, used for that one dictation, and never stored.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Context")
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
            if !model.settings.vocabularySuggestions.isEmpty {
                Section {
                    ForEach(model.settings.vocabularySuggestions) { suggestion in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.term).bold()
                                Text("You changed “\(suggestion.heardAs)” to this\(suggestion.count > 1 ? " \(suggestion.count) times" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Add") { model.accept(suggestion) }
                            Button("Dismiss") { model.dismiss(suggestion) }
                        }
                    }
                } header: {
                    Text("Suggested from your corrections")
                }
            }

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
                Toggle("Learn from my corrections", isOn: model.binding(\.learnFromCorrections))
                Text("After pasting, LocalFlow looks at the same text field once more, 20 seconds later. If you fixed the spelling of a name or term, it's suggested here. Only that field is read, only on this Mac, and only the suggested word is kept.")
                    .font(.caption).foregroundStyle(.secondary)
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
    @State private var sample = "um so basically can you tell the team the the launch is on friday no wait monday you know"
    @State private var result = ""
    @State private var note = ""
    @State private var isTesting = false
    @State private var category: AppCategory = .other

    var body: some View {
        Form {
            Section {
                Toggle("Remove repeated words (“the the” → “the”)", isOn: model.binding(\.removeRepeatedWords))
                Text("Instant, no AI needed. Deliberate repeats like “had had” or “very very” are kept.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Always on")
            }

            Section {
                Toggle("Clean up transcripts with a local LLM", isOn: model.binding(\.cleanup.enabled))
                Text("Removes filler words, applies your spoken corrections (“Friday, no wait, Monday” → “Monday”), fixes punctuation, and formats for the app you're in: emails get a greeting line and paragraphs, notes get bullet lists. Runs with Ollama on this Mac. If Ollama is off, slow or misbehaves, the uncleaned text is pasted instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if needsSetup {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "wand.and.stars").font(.title2).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(setupTitle).font(.headline)
                            Text("One click installs Ollama (if needed), starts it and downloads the AI model. No Terminal needed. Cleanup, voice editing and translation all use it.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Set Up Automatically…") { model.showOllamaSetup() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("Ollama") {
                HStack {
                    TextField("Model", text: model.binding(\.cleanup.model))
                    if case let .connected(models) = model.ollamaStatus, !models.isEmpty {
                        Menu("Installed") {
                            ForEach(models, id: \.self) { name in
                                Button(name) { model.update { $0.cleanup.model = name } }
                            }
                        }
                        .fixedSize()
                    }
                }
                Text("**\(CleanupSettings.recommendedModel)** is recommended: it handles corrections and formatting in about 0.2–1.5 s on Apple Silicon (about 5 GB of memory while loaded). qwen2.5:3b is faster and lighter but only removes fillers reliably. Install with: ollama pull \(CleanupSettings.recommendedModel)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                TextField("Endpoint", text: model.binding(\.cleanup.endpoint))
                Picker("Keep model in memory", selection: model.binding(\.cleanup.keepLoadedMinutes)) {
                    ForEach(CleanupSettings.keepLoadedChoices, id: \.self) { minutes in
                        Text(Self.keepLoadedLabel(minutes)).tag(minutes)
                    }
                }
                Text("The model (about 5 GB of memory for 7B) loads while you speak and is freed after this long without use, and right away when your Mac sleeps or LocalFlow quits. Longer avoids reload waits between dictations; shorter frees memory sooner.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Timeout") {
                    Stepper(value: model.binding(\.cleanup.timeoutSeconds), in: 1...10, step: 0.5) {
                        Text(String(format: "%.1f s", model.settings.cleanup.timeoutSeconds))
                    }
                }
                HStack {
                    Button("Check Connection") { Task { await model.refreshOllamaStatus() } }
                    statusView
                }
            }

            Section("Try it") {
                TextField("Sample", text: $sample, axis: .vertical).lineLimit(2...4)
                Picker("Pretend it's going into", selection: $category) {
                    ForEach(AppCategory.allCases) { Text($0.displayName).tag($0) }
                }
                HStack {
                    Button(isTesting ? "Cleaning…" : "Run Cleanup") {
                        isTesting = true
                        Task {
                            let output = await model.previewRefinement(of: sample, useCleanup: true, category: category)
                            result = output.text
                            note = output.note
                            isTesting = false
                        }
                    }
                    .disabled(isTesting)
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if !result.isEmpty {
                    Text(result).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshOllamaStatus() }
    }

    private static func keepLoadedLabel(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Unload right after each use"
        case 1: "1 minute"
        case 5: "5 minutes (recommended)"
        default: "\(minutes) minutes"
        }
    }

    private var needsSetup: Bool {
        guard OllamaSetup.isLocal(model.settings.cleanup.endpoint) else { return false }
        switch model.ollamaStatus {
        case .unavailable: return true
        case let .connected(models): return !models.contains(model.settings.cleanup.model)
        case .unknown, .checking: return false
        }
    }

    private var setupTitle: String {
        if case .connected = model.ollamaStatus {
            "Download \(model.settings.cleanup.model) to finish setting up AI Cleanup"
        } else {
            "Set up AI Cleanup in one click"
        }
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
            LatencySummary(model: model)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            if model.history.records.isEmpty {
                ContentUnavailableView("No dictations yet", systemImage: "waveform",
                                       description: Text("Your recent dictations appear here with the original and final text and how long each took."))
            } else {
                List(model.history.records) { record in
                    HistoryRow(model: model, record: record)
                }
            }
            Divider()
            HStack {
                Text("Last \(TranscriptHistory.defaultLimit) shown. Everything stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Keep audio", isOn: model.binding(\.keepRecordings))
                    .toggleStyle(.switch).controlSize(.mini)
                    .help("Save the audio of these recent dictations so you can play back what you actually said.")
                Button("Clear Recent", role: .destructive) { model.clearHistory() }
                    .disabled(model.history.records.isEmpty)
            }
            .padding(10)
        }
    }
}

private struct LatencySummary: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Dictation log").font(.headline)
                Text("\(model.log.count) logged").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Keep log", isOn: model.binding(\.keepDictationLog))
                    .toggleStyle(.switch).controlSize(.mini)
            }
            if let stats = model.latencyStats {
                HStack(spacing: 14) {
                    metric("Median", ms(stats.medianTotalMs))
                    metric("p90", ms(stats.p90TotalMs))
                    metric("Slowest", ms(stats.maxTotalMs))
                    Divider().frame(height: 26)
                    metric("Whisper", ms(stats.medianTranscribeMs))
                    if let cleanup = stats.medianCleanupMs { metric("Cleanup", ms(cleanup)) }
                    metric("Paste", ms(stats.medianPasteMs))
                    if let rate = stats.cleanupFailureRate { metric("Cleanup fails", "\(Int(rate * 100))%") }
                }
                Text("Time from releasing the key to the text being pasted. Whisper, Cleanup and Paste are medians per stage.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Latency stats appear after your first dictation.").font(.caption).foregroundStyle(.secondary)
            }
            if let usage = model.usageStats {
                HStack(spacing: 14) {
                    metric("Today", "\(usage.wordsToday) words")
                    metric("7 days", "\(usage.wordsThisWeek) words")
                    metric("All time", "\(usage.totalWords) words")
                    Divider().frame(height: 26)
                    metric("You speak", "\(usage.speakingWPM) wpm")
                    metric("Time saved", usage.minutesSaved >= 120 ? "\(usage.minutesSaved / 60) h" : "\(usage.minutesSaved) min")
                }
                .help("Time saved compares typing the same words at \(Int(UsageStats.defaultTypingWPM)) wpm with the time you spent speaking and waiting.")
            }
            HStack {
                Button("Export Log…") { model.exportLog() }.disabled(model.log.isEmpty)
                Button("Show in Finder") { model.revealLog() }.disabled(model.log.isEmpty)
                Spacer()
                Button("Clear Log", role: .destructive) { model.clearLog() }.disabled(model.log.isEmpty)
            }
            .controlSize(.small)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct HistoryRow: View {
    let model: AppModel
    let record: TranscriptRecord
    @State private var showCompare = false
    @State private var showAddWord = false

    private var changed: Bool { record.rawText != record.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if record.mode == "edit" {
                Label("Edit: “\(record.rawText)”", systemImage: "pencil")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text(record.text).textSelection(.enabled)

            if let problem = record.pasteError ?? record.cleanupFailure {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }

            if showCompare {
                CompareView(record: record)
            }

            HStack(spacing: 10) {
                Text(record.date, format: .dateTime.day().month().hour().minute())
                if let timing = record.timing {
                    Label(ms(timing.totalMs), systemImage: "stopwatch")
                        .foregroundStyle(timing.totalMs > 1500 ? .orange : .secondary)
                        .help(breakdown(timing))
                }
                if let app = model.appName(for: record.targetApp) { Text(app) }
                if record.cleanedByLLM { Label("AI", systemImage: "sparkles") }
                Spacer()
                if model.savedRecordings.contains(record.id) {
                    PlaybackControls(model: model, record: record)
                }
                if changed || record.timing != nil {
                    Button(showCompare ? "Hide Details" : "Compare") { showCompare.toggle() }
                }
                Button("Add Word…") { showAddWord = true }
                    .help("Teach LocalFlow the right spelling of a word in this dictation")
                Button("Copy") { model.copy(record) }
                Button(role: .destructive) { model.deleteHistoryRecord(record) } label: { Image(systemName: "trash") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showAddWord) {
            AddWordSheet(model: model, record: record, isPresented: $showAddWord)
        }
    }

    private func breakdown(_ timing: DictationTiming) -> String {
        var parts = ["Whisper \(ms(timing.transcribeMs))", "filters \(ms(timing.refineMs))"]
        if let cleanup = timing.cleanupMs { parts.append("AI cleanup \(ms(cleanup))") }
        parts.append("paste \(ms(timing.pasteMs))")
        return parts.joined(separator: " · ") + String(format: " · audio %.1f s", timing.audioSeconds)
    }
}

/// ▶︎/⏸ toggle, ⏹ and elapsed/total time for one saved recording.
private struct PlaybackControls: View {
    let model: AppModel
    let record: TranscriptRecord

    var body: some View {
        let state = model.playback?.id == record.id ? model.playback : nil
        HStack(spacing: 6) {
            Button { model.togglePlayback(record) } label: {
                Image(systemName: state.map { $0.paused ? "play.fill" : "pause.fill" } ?? "play.fill")
                    .frame(width: 12)
            }
            .help(state == nil ? "Play what you said" : (state!.paused ? "Resume" : "Pause"))
            .contextMenu { Button("Show in Finder") { model.revealRecording(record) } }

            if state != nil {
                Button { model.stopPlayback() } label: { Image(systemName: "stop.fill") }
                    .help("Stop")
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if let position = model.playbackPosition(of: record.id) {
                        Text("\(clock(position.current)) / \(clock(position.duration))")
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Original vs final with removed words struck through in red and added words in green.
private struct CompareView: View {
    let record: TranscriptRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if record.mode == "edit", let source = record.sourceText {
                labeled("Instruction (Whisper)") { Text(record.rawText).textSelection(.enabled) }
                labeled("Selected text") { Text(source).textSelection(.enabled) }
                labeled("Changes") { Text(diff(from: source, to: record.text)) }
            } else {
                labeled("Original (Whisper)") { Text(record.rawText).textSelection(.enabled) }
                if let pre = record.preCleanupText, pre != record.rawText {
                    labeled("Before AI cleanup or translation") { Text(pre).textSelection(.enabled) }
                }
                labeled("Changes") { Text(diff(from: record.rawText, to: record.text)) }
            }
            if let timing = record.timing {
                labeled("Timing") {
                    HStack(spacing: 10) {
                        chip("Total", timing.totalMs)
                        chip("Whisper", timing.transcribeMs)
                        chip("Filters", timing.refineMs)
                        if let cleanup = timing.cleanupMs { chip("AI cleanup", cleanup) }
                        chip("Paste", timing.pasteMs)
                        Text(String(format: "audio %.1f s", timing.audioSeconds)).foregroundStyle(.secondary)
                    }
                }
            }
            if let model = record.modelVariant {
                Text([model, record.languageMode, record.cleanupModel].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func chip(_ title: String, _ value: Int) -> some View {
        Text("\(title) \(ms(value))").monospacedDigit()
    }

    private func diff(from original: String, to revised: String) -> AttributedString {
        var result = AttributedString()
        for (index, token) in TextDiff.words(from: original, to: revised).enumerated() {
            if index > 0 { result += AttributedString(" ") }
            switch token {
            case let .same(word):
                result += AttributedString(word)
            case let .removed(word):
                var part = AttributedString(word)
                part.foregroundColor = .red
                part.strikethroughStyle = .single
                result += part
            case let .added(word):
                var part = AttributedString(word)
                part.foregroundColor = .green
                result += part
            }
        }
        return result
    }
}

private func ms(_ value: Int) -> String {
    value >= 1000 ? String(format: "%.1f s", Double(value) / 1000) : "\(value) ms"
}
