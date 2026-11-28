import AppKit
import DictationCore
import Observation

/// Composition root: owns the system services and wires them into `DictationController`.
@MainActor
@Observable
final class AppModel {
    private(set) var settings: AppSettings
    private(set) var isHotkeyActive = false

    let permissions = PermissionsMonitor()
    let modelManager: ModelManager
    let dictation: DictationController

    @ObservationIgnored private let store = SettingsStore()
    @ObservationIgnored private let transcriber = WhisperKitTranscriber()
    @ObservationIgnored private let hotkeyMonitor: HotkeyMonitor
    @ObservationIgnored private let indicator = RecordingIndicatorController()

    init() {
        let settings = store.load()
        self.settings = settings
        hotkeyMonitor = HotkeyMonitor(trigger: settings.hotkey)
        modelManager = ModelManager(transcriber: transcriber)
        dictation = DictationController(
            recorder: AudioRecorder(),
            transcriber: transcriber,
            inserter: ClipboardInserter(pasteboard: SystemPasteboard(), sendPaste: KeyboardPaster.sendCommandV),
            postProcessor: TranscriptPostProcessor(appendTrailingSpace: settings.appendTrailingSpace)
        )
    }

    func start() {
        dictation.onPhaseChange = { [indicator] phase in indicator.update(phase) }
        dictation.readinessCheck = { [modelManager] in
            modelManager.state == .ready ? nil : "Whisper model isn't ready yet (\(modelManager.state.shortDescription))."
        }
        hotkeyMonitor.onEvent = { [dictation] event in dictation.handle(event) }

        permissions.requestMissingOnFirstLaunch()
        permissions.startPolling { [weak self] in self?.startHotkeyIfPossible() }
        startHotkeyIfPossible()

        Task {
            await transcriber.setLanguage(settings.language)
            await modelManager.load(variant: settings.modelVariant)
        }
    }

    func setHotkey(_ trigger: HotkeyTrigger) {
        settings.hotkey = trigger
        store.save(settings)
        hotkeyMonitor.trigger = trigger
    }

    func retryModelLoad() {
        Task { await modelManager.load(variant: settings.modelVariant) }
    }

    func copyLastTranscript() {
        guard let text = dictation.lastTranscript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.trimmingCharacters(in: .whitespaces), forType: .string)
    }

    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    func requestPermission(_ kind: PermissionKind) {
        if kind == .inputMonitoring {
            // Attempting the tap is what makes macOS list the app under Input Monitoring.
            startHotkeyIfPossible()
        }
        permissions.request(kind)
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Always attempt the tap, even before Input Monitoring is granted: the attempt itself registers
    /// LocalFlow in System Settings › Privacy & Security › Input Monitoring. It succeeds once granted.
    private func startHotkeyIfPossible() {
        guard !isHotkeyActive else { return }
        isHotkeyActive = hotkeyMonitor.start()
    }

    // MARK: - Presentation

    /// Input Monitoring only matters if the hotkey tap couldn't be created.
    var missingPermissions: [PermissionKind] {
        permissions.missing.filter { $0 != .inputMonitoring || !isHotkeyActive }
    }

    var menuBarSymbol: String {
        switch dictation.phase {
        case .recording: "mic.fill"
        case .transcribing: "ellipsis.bubble"
        case .failed: "exclamationmark.triangle"
        case .idle: modelManager.state == .ready && isHotkeyActive ? "waveform" : "waveform.slash"
        }
    }

    var statusLine: String {
        switch dictation.phase {
        case .recording: return "Listening…"
        case .transcribing: return "Transcribing…"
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
        case .ready: return "Ready. Hold \(settings.hotkey.displayName) to dictate"
        default: return "Model: \(modelManager.state.shortDescription)"
        }
    }
}
