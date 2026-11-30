import AppKit
import DictationCore
import Observation
import SwiftUI

/// Composition root: owns the system services, applies settings, and wires everything into `DictationController`.
@MainActor
@Observable
final class AppModel {
    enum OllamaStatus: Equatable {
        case unknown
        case checking
        case connected(models: [String])
        case unavailable(String)
    }

    private(set) var settings: AppSettings
    private(set) var history: TranscriptHistory
    /// Long-term dictation log (oldest first) for tuning and latency tracking.
    private(set) var log: [TranscriptRecord]
    private(set) var isHotkeyActive = false
    private(set) var ollamaStatus: OllamaStatus = .unknown
    private(set) var launchAtLoginError: String?
    /// Bumped to make views re-read system state that isn't observable (login item status).
    private(set) var systemStateRevision = 0

    let permissions = PermissionsMonitor()
    let updates = UpdateController()
    let ollamaInstaller = OllamaInstaller()
    let modelManager: ModelManager
    let dictation: DictationController

    /// Loads the AI model at key press and unloads it on quit/sleep (see `OllamaModelLoader`).
    @ObservationIgnored private var ollamaLoader: OllamaModelLoader?
    @ObservationIgnored private let store = SettingsStore()
    @ObservationIgnored private let historyStore = HistoryStore(
        fileURL: URL.applicationSupportDirectory.appending(path: "LocalFlow/history.json")
    )
    @ObservationIgnored private let logStore = DictationLogStore(
        fileURL: URL.applicationSupportDirectory.appending(path: "LocalFlow/dictation-log.jsonl")
    )
    @ObservationIgnored private let recordingStore = RecordingStore(
        directory: URL.applicationSupportDirectory.appending(path: "LocalFlow/Recordings", directoryHint: .isDirectory)
    )
    /// Ids of history records whose audio is saved (drives the Play button).
    private(set) var savedRecordings: Set<UUID> = []
    @ObservationIgnored private var pendingAudio: (id: UUID, samples: [Float])?
    @ObservationIgnored private var playingSound: NSSound?
    /// The recording currently loaded for playback, and whether it's paused.
    private(set) var playback: (id: UUID, paused: Bool)?
    @ObservationIgnored private let transcriber = WhisperKitTranscriber()
    @ObservationIgnored private let correctionWatcher = CorrectionWatcher()
    @ObservationIgnored private let selectionReader = SelectionReader()
    @ObservationIgnored private let screenContext = ScreenContextReader()
    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let inserter = ClipboardInserter(pasteboard: SystemPasteboard(), sendPaste: KeyboardPaster.sendCommandV)
    @ObservationIgnored private let hotkeyMonitor: HotkeyMonitor
    @ObservationIgnored private let indicator: RecordingIndicatorController
    @ObservationIgnored private let windows = WindowManager()

    init() {
        let settings = store.load()
        self.settings = settings
        history = historyStore.load()
        log = logStore.load()
        hotkeyMonitor = HotkeyMonitor(trigger: settings.hotkey)
        indicator = RecordingIndicatorController(levelMeter: recorder.levelMeter)
        modelManager = ModelManager(transcriber: transcriber)
        dictation = DictationController(recorder: recorder, transcriber: transcriber, inserter: inserter)
    }

    // MARK: - Lifecycle

    private func setUpOllamaAndExit(model: String) {
        ollamaInstaller.start(model: model, endpoint: settings.cleanup.endpoint) { model in
            print("DONE \(model)")
            exit(0)
        }
        Task {
            var last = ""
            while true {
                let line = "\(ollamaInstaller.step)"
                if line != last { print(line); fflush(stdout); last = line }
                if case let .failed(message) = ollamaInstaller.step { print("FAILED \(message)"); exit(1) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func transcribeFileAndExit(_ path: String) {
        Task {
            // Like a key press: start loading the AI model while Whisper works.
            ollamaLoader = try? OllamaModelLoader(settings: settings.cleanup)
            if settings.cleanup.enabled || settings.translateTo != nil, let loader = ollamaLoader { await loader.preload() }
            dictation.refiner = makeRefiner()
            let vocabulary = CustomVocabulary(entries: settings.vocabulary)
            let prompt = settings.biasWhisperWithVocabulary ? vocabulary.whisperPrompt() : nil
            await transcriber.configure(languageMode: settings.languageMode, prompt: prompt)
            await modelManager.load(variant: settings.modelVariant)
            guard modelManager.state == .ready else {
                print("Model failed: \(modelManager.state.shortDescription)")
                exit(1)
            }
            do {
                let samples = try await transcriber.loadAudio(path: path)
                let started = Date()
                // Optional: --hints "Shayaan,CoreLearnly" simulates names read from the screen.
                let hints = CommandLine.arguments.firstIndex(of: "--hints").flatMap { index in
                    CommandLine.arguments.indices.contains(index + 1) ? CommandLine.arguments[index + 1] : nil
                }?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
                let raw = try await transcriber.transcribe(samples, hints: hints)
                let seconds = Date().timeIntervalSince(started)
                let refined = await dictation.refiner.refine(raw)
                print("AUDIO: \(String(format: "%.1f", Double(samples.count) / 16_000)) s, transcribed in \(String(format: "%.2f", seconds)) s")
                print("RAW: \(raw)")
                print("TEXT: \(refined?.text ?? "<filtered>")")
                if let refined, refined.preCleanupText != nil {
                    print("CLEANUP: \(refined.cleanedByLLM ? "applied" : "skipped: \(refined.cleanupFailure ?? "?")") in \(String(format: "%.2f", refined.cleanupSeconds ?? 0)) s")
                }
                exit(0)
            } catch {
                print("Error: \(error.localizedDescription)")
                exit(1)
            }
        }
    }

    func start() {
        // Diagnostic: `LocalFlow --transcribe-file <path>` runs the exact dictation transcription path
        // (same model, options and refiner) on an audio file, prints the result and quits.
        if let index = CommandLine.arguments.firstIndex(of: "--transcribe-file"),
           CommandLine.arguments.indices.contains(index + 1) {
            transcribeFileAndExit(CommandLine.arguments[index + 1])
            return
        }
        // Diagnostic: `LocalFlow --setup-ollama <model>` runs the one-click setup headlessly, printing each
        // step, and quits. It doesn't change settings.
        if let index = CommandLine.arguments.firstIndex(of: "--setup-ollama"),
           CommandLine.arguments.indices.contains(index + 1) {
            setUpOllamaAndExit(model: CommandLine.arguments[index + 1])
            return
        }
        dictation.onPhaseChange = { [weak self] phase in self?.phaseChanged(phase) }
        dictation.onTranscript = { [weak self] record in self?.record(record) }
        dictation.onTranscriptAudio = { [weak self] id, samples in self?.pendingAudio = (id, samples) }
        dictation.contextProvider = { [weak self] in
            let app = NSWorkspace.shared.frontmostApplication
            guard let self else { return DictationContext() }
            var context = self.settings.styles.context(bundleID: app?.bundleIdentifier, appName: app?.localizedName)
            if self.settings.useScreenContext { context.screenTerms = self.screenContext.terms }
            return context
        }
        correctionWatcher.onCorrections = { [weak self] corrections in self?.learn(corrections) }
        savedRecordings = Set(history.records.map(\.id).filter(recordingStore.exists))
        dictation.readinessCheck = { [modelManager] in
            modelManager.state == .ready ? nil : "Whisper model isn't ready yet (\(modelManager.state.shortDescription))."
        }
        hotkeyMonitor.onEvent = { [dictation] event, mode in dictation.handle(event, mode: mode) }
        dictation.selectionReader = selectionReader

        updates.start()
        permissions.startPolling { [weak self] in self?.startHotkeyIfPossible() }
        startHotkeyIfPossible()
        apply(previous: nil)

        if !settings.hasCompletedOnboarding || !permissions.microphone || !permissions.accessibility {
            showOnboarding()
        }
        // Command-line conveniences: `open /Applications/LocalFlow.app --args --show-settings`
        // and `--enable-launch-at-login` (same as the Settings toggle, scriptable).
        if CommandLine.arguments.contains("--show-settings") { showSettings() }
        if CommandLine.arguments.contains("--show-how-to") { showHowTo() }
        if CommandLine.arguments.contains("--show-ollama-setup") { showOllamaSetup() }
        if CommandLine.arguments.contains("--enable-launch-at-login"), !LaunchAtLogin.isEnabled {
            setLaunchAtLogin(true)
        }
    }

    // MARK: - Settings

    func update(_ change: (inout AppSettings) -> Void) {
        let previous = settings
        change(&settings)
        guard settings != previous else { return }
        store.save(settings)
        apply(previous: previous)
    }

    /// Two-way binding into a settings field, for SwiftUI controls.
    func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in self.update { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func apply(previous: AppSettings?) {
        hotkeyMonitor.trigger = settings.hotkey
        hotkeyMonitor.editTrigger = settings.effectiveEditHotkey
        if previous?.cleanup != settings.cleanup || ollamaLoader == nil {
            // A different model or endpoint: free the old one now instead of after its keep-alive.
            if let old = ollamaLoader, previous.map(Self.usesOllama) == true { Task { await old.unload() } }
            ollamaLoader = try? OllamaModelLoader(settings: settings.cleanup)
        } else if previous.map(Self.usesOllama) == true, !Self.usesOllama(settings), let loader = ollamaLoader {
            Task { await loader.unload() } // AI features turned off
        }
        dictation.editor = makeOllama()
        recorder.preferredDeviceUID = settings.inputDeviceUID
        recorder.noiseSuppression = settings.noiseSuppression
        if !settings.learnFromCorrections { correctionWatcher.cancel() }
        dictation.refiner = makeRefiner()
        if previous?.keepRecordings == true, !settings.keepRecordings {
            recordingStore.clear()
            savedRecordings.removeAll()
        }

        let vocabulary = CustomVocabulary(entries: settings.vocabulary)
        let prompt = settings.biasWhisperWithVocabulary ? vocabulary.whisperPrompt() : nil
        let languageMode = settings.languageMode
        let variant = settings.modelVariant
        let modelChanged = previous?.modelVariant != variant
        Task {
            await transcriber.configure(languageMode: languageMode, prompt: prompt)
            if modelChanged { await modelManager.load(variant: variant) }
        }

        let usesOllama = settings.cleanup.enabled || settings.translateTo != nil
        let usedOllama = previous.map { $0.cleanup.enabled || $0.translateTo != nil } ?? false
        if usesOllama, previous?.cleanup != settings.cleanup || !usedOllama {
            // Status only: the model itself is loaded when the hotkey is pressed, not here.
            Task { await refreshOllamaStatus() }
        }
    }

    /// Whether any feature talks to Ollama (cleanup, translation or voice editing).
    private static func usesOllama(_ settings: AppSettings) -> Bool {
        settings.cleanup.enabled || settings.translateTo != nil || settings.voiceEditingEnabled
    }

    private func makeOllama() -> OllamaCleaner? {
        try? OllamaCleaner(settings: settings.cleanup, modelLoader: ollamaLoader)
    }

    /// Starts loading the model while the user speaks, if this dictation will use it.
    private func preloadOllamaIfNeeded(for mode: DictationMode) {
        let needed = switch mode {
        case .dictate: settings.cleanup.enabled || settings.translateTo != nil
        case .edit: true
        }
        guard needed, let loader = ollamaLoader else { return }
        Task { await loader.preload() }
    }

    /// Frees the model's memory (sleep). Ollama itself keeps running; it uses ~30 MB idle.
    func unloadOllamaModel() {
        guard Self.usesOllama(settings), let loader = ollamaLoader else { return }
        Task { await loader.unload() }
    }

    /// On quit: async work won't finish, so send the unload synchronously, waiting at most 0.5 s.
    func unloadOllamaModelBeforeQuit() {
        guard Self.usesOllama(settings), let request = ollamaLoader?.unloadRequest else { return }
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 0.5)
    }

    private func makeRefiner() -> TranscriptRefiner {
        let cleanup = settings.cleanup
        return TranscriptRefiner(
            options: RefinementOptions(
                appendTrailingSpace: settings.appendTrailingSpace,
                vocabulary: CustomVocabulary(entries: settings.vocabulary),
                transliterateToLatin: settings.languageMode.transliteratesToLatin,
                cleanupEnabled: cleanup.enabled,
                removeRepeatedWords: settings.removeRepeatedWords,
                applyStyles: true,
                snippets: settings.snippets,
                translateTo: settings.translateTo
            ),
            cleaner: cleanup.enabled ? makeOllama() : nil,
            translator: settings.translateTo == nil ? nil : makeOllama()
        )
    }

    // MARK: - Model

    func retryModelLoad() {
        Task { await modelManager.load(variant: settings.modelVariant) }
    }

    // MARK: - Ollama

    func refreshOllamaStatus() async {
        ollamaStatus = .checking
        do {
            let cleaner = try OllamaCleaner(settings: settings.cleanup)
            let models = try await cleaner.installedModels()
            ollamaStatus = .connected(models: models)
        } catch {
            ollamaStatus = .unavailable(
                "Ollama isn't running at \(settings.cleanup.endpoint). Click Set Up Automatically to install or start it."
            )
        }
    }

    /// Model for one-click setup, by this Mac's memory (7B needs about 5 GB while loaded).
    var suggestedCleanupModel: String {
        OllamaSetup.recommendedModel(physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }

    /// Installs and starts Ollama if needed, downloads `model`, then turns AI Cleanup on with it.
    func setUpOllama(model: String) {
        ollamaInstaller.start(model: model, endpoint: settings.cleanup.endpoint) { [weak self] model in
            guard let self else { return }
            update {
                $0.cleanup.model = model
                $0.cleanup.enabled = true
            }
            Task { await self.refreshOllamaStatus() }
        }
    }

    /// Runs the full refinement pipeline on sample text, for the Settings "try it" box.
    func previewRefinement(of text: String, useCleanup: Bool, category: AppCategory = .other) async -> (text: String, note: String) {
        var refiner = makeRefiner()
        refiner.options.cleanupEnabled = useCleanup
        refiner.options.appendTrailingSpace = false
        if useCleanup, refiner.cleaner == nil { refiner.cleaner = makeOllama() }
        if useCleanup, let loader = ollamaLoader { await loader.preload() }

        let start = ContinuousClock.now
        let context = DictationContext(category: category, style: settings.styles.style(for: category))
        guard let refined = await refiner.refine(text, context: context) else { return ("", "Nothing to insert (empty or filtered).") }
        let elapsed = ContinuousClock.now - start
        let millis = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        let note: String
        if let failure = refined.cleanupFailure {
            note = "Cleanup skipped: \(failure)"
        } else if refined.cleanedByLLM {
            note = "Cleaned by \(settings.cleanup.model) in \(millis) ms"
        } else {
            note = "Vocabulary only (\(millis) ms)"
        }
        return (refined.text, note)
    }

    // MARK: - History

    private func record(_ record: TranscriptRecord) {
        var record = record
        if record.targetApp == nil { record.targetApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        record.modelVariant = modelManager.loadedVariant ?? settings.modelVariant
        record.languageMode = settings.languageMode.rawValue
        record.cleanupModel = settings.cleanup.enabled ? settings.cleanup.model : nil

        history.add(record)
        try? historyStore.save(history)
        saveRecording(for: record.id)
        if settings.learnFromCorrections, record.pasteError == nil, record.mode == nil {
            correctionWatcher.watch(pasted: record.text)
        }

        guard settings.keepDictationLog else { return }
        log.append(record)
        try? logStore.append(record, all: log)
        if log.count > logStore.maxEntries { log.removeFirst(log.count - logStore.maxEntries) }
    }

    /// Writes the dictation's audio and drops recordings that fell out of history, off the main thread.
    private func saveRecording(for id: UUID) {
        let audio = pendingAudio?.id == id ? pendingAudio?.samples : nil
        pendingAudio = nil
        guard settings.keepRecordings, let audio else { return }
        let keep = Set(history.records.map(\.id))
        let store = recordingStore
        Task {
            let saved = await Task.detached(priority: .utility) { () -> Bool in
                let ok = (try? store.save(audio, id: id)) != nil
                store.prune(keeping: keep)
                return ok
            }.value
            savedRecordings = savedRecordings.intersection(keep).union(saved ? [id] : [])
        }
    }

    /// Play ▸ pause ▸ resume for one recording; starting another recording stops the current one.
    func togglePlayback(_ record: TranscriptRecord) {
        if let current = playback, current.id == record.id, let sound = playingSound {
            if current.paused {
                sound.resume()
            } else {
                sound.pause()
            }
            playback = (record.id, !current.paused)
            return
        }
        stopPlayback()
        guard let sound = NSSound(contentsOf: recordingStore.url(for: record.id), byReference: true) else { return }
        sound.delegate = soundDelegate
        playingSound = sound
        playback = (record.id, false)
        sound.play()
    }

    func stopPlayback() {
        guard let sound = playingSound else { return }
        sound.delegate = nil // stop() reports "finished" synchronously; don't let it touch the new state
        sound.stop()
        playingSound = nil
        playback = nil
    }

    /// Elapsed and total seconds of the recording being played, if it's `id`.
    func playbackPosition(of id: UUID) -> (current: TimeInterval, duration: TimeInterval)? {
        guard playback?.id == id, let sound = playingSound else { return nil }
        return (sound.currentTime, sound.duration)
    }

    @ObservationIgnored private lazy var soundDelegate = SoundFinishDelegate { [weak self] sound in
        guard let self, sound === self.playingSound else { return }
        self.playingSound = nil
        self.playback = nil
    }

    func revealRecording(_ record: TranscriptRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([recordingStore.url(for: record.id)])
    }

    var latencyStats: LatencyStats? { LatencyStats(log) }
    var usageStats: UsageStats? { UsageStats(log.isEmpty ? history.records : log) }

    // MARK: - Vocabulary learning

    private func learn(_ corrections: [Correction]) {
        update { settings in
            settings.vocabularySuggestions = CorrectionLearner.merge(
                corrections,
                into: settings.vocabularySuggestions,
                vocabulary: settings.vocabulary,
                dismissed: Set(settings.dismissedSuggestions)
            )
        }
    }

    /// Adds `term` to the vocabulary, with `heardAs` as an alias (merged into an existing entry if there is one).
    func addVocabulary(term: String, heardAs: String?) {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let alias = heardAs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !term.isEmpty else { return }
        update { settings in
            if let index = settings.vocabulary.firstIndex(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
                if !alias.isEmpty, !settings.vocabulary[index].aliases.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame }) {
                    settings.vocabulary[index].aliases.append(alias)
                }
            } else {
                settings.vocabulary.append(VocabularyEntry(term: term, aliases: alias.isEmpty || alias.caseInsensitiveCompare(term) == .orderedSame ? [] : [alias]))
            }
            settings.vocabularySuggestions.removeAll { $0.term.caseInsensitiveCompare(term) == .orderedSame }
        }
    }

    func accept(_ suggestion: VocabularySuggestion) {
        addVocabulary(term: suggestion.term, heardAs: suggestion.heardAs)
    }

    func dismiss(_ suggestion: VocabularySuggestion) {
        update { settings in
            settings.vocabularySuggestions.removeAll { $0.id == suggestion.id }
            settings.dismissedSuggestions = Array((settings.dismissedSuggestions + [suggestion.id]).suffix(500))
        }
    }

    /// Recently used apps (from history and the log) for the Styles tab's per-app list.
    var recentApps: [String] {
        var seen: [String] = []
        for record in (history.records + log.reversed()) {
            if let app = record.targetApp, !seen.contains(app) { seen.append(app) }
            if seen.count >= 25 { break }
        }
        return seen
    }

    func exportLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "localflow-dictation-log-\(Date().formatted(.iso8601.year().month().day())).json"
        panel.allowedContentTypes = [.json]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DictationLogStore.exportJSON(log).write(to: url, options: [.atomic])
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    func revealLog() {
        NSWorkspace.shared.activateFileViewerSelecting([logStore.fileURL])
    }

    func clearLog() {
        log.removeAll()
        try? logStore.clear()
    }

    /// Human-readable app name for a bundle ID ("Slack" for com.tinyspeck.slackmacgap).
    func appName(for bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if let cached = appNameCache[bundleID] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path(percentEncoded: false)).replacingOccurrences(of: ".app", with: "") }
            ?? bundleID
        appNameCache[bundleID] = name
        return name
    }
    @ObservationIgnored private var appNameCache: [String: String] = [:]

    func copy(_ record: TranscriptRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
    }

    /// Pastes a past transcript into the frontmost app (used from the menu, which doesn't steal focus).
    func pasteAgain(_ record: TranscriptRecord) {
        let text = record.text + (settings.appendTrailingSpace ? " " : "")
        Task {
            try? await Task.sleep(for: .milliseconds(150)) // let the menu close first
            do {
                try await inserter.insert(text)
            } catch {
                indicator.update(.failed(error.localizedDescription))
            }
        }
    }

    func deleteHistoryRecord(_ record: TranscriptRecord) {
        history.remove(id: record.id)
        try? historyStore.save(history)
        if playback?.id == record.id { stopPlayback() }
        recordingStore.delete(record.id)
        savedRecordings.remove(record.id)
    }

    func clearHistory() {
        history.clear()
        try? historyStore.save(history)
        stopPlayback()
        recordingStore.clear()
        savedRecordings.removeAll()
    }

    // MARK: - Launch at login

    var launchAtLogin: Bool {
        _ = systemStateRevision
        return LaunchAtLogin.isEnabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLoginError = LaunchAtLogin.needsApproval
                ? "Approve LocalFlow in System Settings › General › Login Items."
                : nil
        } catch {
            launchAtLoginError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        systemStateRevision += 1
    }

    // MARK: - Permissions & hotkey

    func requestPermission(_ kind: PermissionKind) {
        if kind == .inputMonitoring {
            // Attempting the tap is what makes macOS list the app under Input Monitoring.
            startHotkeyIfPossible()
        }
        permissions.request(kind)
    }

    /// Always attempt the tap, even before Input Monitoring is granted: the attempt itself registers
    /// LocalFlow in System Settings › Privacy & Security › Input Monitoring. It succeeds once granted
    /// (or once Accessibility is granted, which also allows a listen-only tap).
    private func startHotkeyIfPossible() {
        guard !isHotkeyActive else { return }
        isHotkeyActive = hotkeyMonitor.start()
    }

    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    // MARK: - Windows

    func showSettings() {
        windows.show(id: "settings", title: "LocalFlow Settings", size: CGSize(width: 780, height: 600)) {
            SettingsView(model: self)
        }
    }

    func showHowTo() {
        windows.show(id: "howto", title: "How to Use LocalFlow", size: CGSize(width: 760, height: 680)) {
            HowToView(model: self)
        }
    }

    func showOllamaSetup() {
        windows.show(id: "ollama-setup", title: "Set Up AI Cleanup", size: CGSize(width: 560, height: 470)) {
            OllamaSetupView(model: self)
        }
    }

    func closeOllamaSetup() {
        windows.close(id: "ollama-setup")
    }

    func showOnboarding() {
        windows.show(id: "onboarding", title: "Set Up LocalFlow", size: CGSize(width: 640, height: 720)) {
            OnboardingView(model: self)
        }
    }

    func showUninstall() {
        windows.show(id: "uninstall", title: "Uninstall LocalFlow", size: CGSize(width: 560, height: 640)) {
            UninstallView(model: self)
        }
    }

    func closeUninstall() {
        windows.close(id: "uninstall")
    }

    func completeOnboarding() {
        update { $0.hasCompletedOnboarding = true }
        windows.close(id: "onboarding")
    }

    // MARK: - Uninstall

    struct UninstallInfo {
        var modelsBytes: Int64
        var historyCount: Int
        var settingsSummary: String
        /// The configured cleanup model, if Ollama is running and has it pulled.
        var ollamaModel: (name: String, bytes: Int64)?
    }

    func uninstallInfo() async -> UninstallInfo {
        let modelsFolder = ModelManager.baseDirectory
        let modelsBytes = await Task.detached { Uninstaller.allocatedSize(of: modelsFolder) }.value
        var ollamaModel: (String, Int64)?
        if let cleaner = try? OllamaCleaner(settings: settings.cleanup),
           let details = try? await cleaner.installedModelDetails(),
           let match = details.first(where: { $0.name == settings.cleanup.model }) {
            ollamaModel = (match.name, match.size)
        }
        return UninstallInfo(
            modelsBytes: modelsBytes,
            historyCount: max(history.records.count, log.count),
            settingsSummary: "\(settings.vocabulary.count) vocabulary terms, hotkey, language and other preferences",
            ollamaModel: ollamaModel
        )
    }

    /// Removes LocalFlow per `options`, moves the app to the Trash, then quits.
    func performUninstall(_ options: UninstallOptions) async {
        let plan = UninstallPlan.make(
            options: options,
            home: FileManager.default.homeDirectoryForCurrentUser,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.ganeshpatil.LocalFlow",
            ollamaModel: settings.cleanup.model
        )
        await transcriber.unload() // release the model files before deleting them
        let cleanupSettings = settings.cleanup
        var report = await Uninstaller.run(plan, cleanupSettings: cleanupSettings)

        if LaunchAtLogin.isEnabled { try? LaunchAtLogin.setEnabled(false) }
        Uninstaller.resetPermissions(bundleIdentifier: Bundle.main.bundleIdentifier)
        if let appProblem = Uninstaller.moveAppToTrash() { report.failures.append(appProblem) }

        let alert = NSAlert()
        alert.alertStyle = report.failures.isEmpty ? .informational : .warning
        alert.messageText = report.failures.isEmpty ? "LocalFlow has been uninstalled" : "LocalFlow was uninstalled, with some issues"
        var lines = ["Freed about \(ByteCountFormatter.string(fromByteCount: report.freedBytes, countStyle: .file))."]
        if !options.removeHistory || !options.removeSettings {
            lines.append("Kept: " + [options.removeHistory ? nil : "transcript history", options.removeSettings ? nil : "settings and vocabulary"]
                .compactMap { $0 }.joined(separator: " and ") + ". Reinstalling LocalFlow picks them up again.")
        }
        lines += report.failures.map { "• \($0)" }
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.addButton(withTitle: "Quit")
        NSApp.activate()
        alert.runModal()

        if plan.removesSettingsDomain, let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        // exit() rather than terminate(): avoids termination-time writes recreating the deleted preferences.
        exit(0)
    }

    // MARK: - Feedback

    private func phaseChanged(_ phase: DictationPhase) {
        indicator.update(phase, mode: dictation.activeMode)
        if phase == .recording {
            preloadOllamaIfNeeded(for: dictation.activeMode)
            if settings.useScreenContext, dictation.activeMode == .dictate {
                screenContext.capture(excluding: settings.vocabulary.map(\.term))
            } else {
                screenContext.clear()
            }
        }
        guard settings.soundEffects else { return }
        switch phase {
        case .recording: SoundEffects.play(.start)
        case .transcribing: SoundEffects.play(.stop)
        default: break
        }
    }

    // MARK: - Presentation

    /// Input Monitoring only matters if the hotkey tap couldn't be created.
    var missingPermissions: [PermissionKind] {
        permissions.missing.filter { $0 != .inputMonitoring || !isHotkeyActive }
    }

    var menuBarSymbol: String {
        switch dictation.phase {
        case .recording: dictation.activeMode == .edit ? "pencil" : "mic.fill"
        case .transcribing: "ellipsis.bubble"
        case .editing: "pencil.and.outline"
        case .failed: "exclamationmark.triangle"
        case .idle: modelManager.state == .ready && isHotkeyActive ? "waveform" : "waveform.slash"
        }
    }

    var statusLine: String {
        switch dictation.phase {
        case .recording:
            return dictation.activeMode == .edit
                ? "Say what to change… (release to apply, Esc to cancel)"
                : "Listening… (release to insert, Esc to cancel)"
        case .transcribing: return "Transcribing… (Esc to cancel)"
        case .editing: return "Editing the selection… (Esc to cancel)"
        case .failed, .idle: break
        }
        // A working tap is the ground truth: with Accessibility granted, macOS allows a listen-only
        // keyboard tap without Input Monitoring, and the app may never appear in that list.
        if !isHotkeyActive {
            return permissions.inputMonitoring
                ? "Hotkey not active yet. Relaunch LocalFlow"
                : "Hotkey disabled: grant Accessibility or Input Monitoring"
        }
        switch modelManager.state {
        case .ready:
            if let edit = settings.effectiveEditHotkey {
                return "Ready. Hold \(settings.hotkey.shortName) to dictate, \(edit.shortName) to edit a selection"
            }
            return "Ready. Hold \(settings.hotkey.displayName) to dictate"
        default: return "Model: \(modelManager.state.shortDescription)"
        }
    }
}

enum SoundEffects {
    enum Cue {
        case start, stop

        var soundName: NSSound.Name {
            switch self {
            case .start: "Tink"
            case .stop: "Pop"
            }
        }
    }

    @MainActor
    static func play(_ cue: Cue) {
        guard let sound = NSSound(named: cue.soundName)?.copy() as? NSSound else { return }
        sound.volume = 0.35
        sound.play()
    }
}

/// NSSound delegate that reports when playback ends (NSSound holds its delegate weakly).
private final class SoundFinishDelegate: NSObject, NSSoundDelegate {
    private let onFinish: @MainActor (NSSound) -> Void
    init(onFinish: @escaping @MainActor (NSSound) -> Void) { self.onFinish = onFinish }
    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        nonisolated(unsafe) let sound = sound
        MainActor.assumeIsolated { onFinish(sound) }
    }
}
