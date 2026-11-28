import AppKit
import AVFoundation
import ApplicationServices
import Observation

enum PermissionKind: CaseIterable, Identifiable {
    case microphone, accessibility, inputMonitoring

    var id: Self { self }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var purpose: String {
        switch self {
        case .microphone: "record while you hold the hotkey"
        case .accessibility: "paste with a simulated ⌘V"
        case .inputMonitoring: "detect the hold-to-talk key globally"
        }
    }

    fileprivate var settingsURL: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

@MainActor
@Observable
final class PermissionsMonitor {
    private(set) var microphone = false
    private(set) var accessibility = false
    private(set) var inputMonitoring = false

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let firstLaunchKey = "didRequestPermissionsOnFirstLaunch"

    init() { refresh() }

    var missing: [PermissionKind] { PermissionKind.allCases.filter { !isGranted($0) } }

    func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .microphone: microphone
        case .accessibility: accessibility
        case .inputMonitoring: inputMonitoring
        }
    }

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
        inputMonitoring = CGPreflightListenEventAccess()
    }

    /// Shows the system prompts once, on first launch. After that, the menu offers explicit buttons.
    func requestMissingOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: firstLaunchKey) else { return }
        UserDefaults.standard.set(true, forKey: firstLaunchKey)
        for kind in missing { request(kind, openSettingsIfDenied: false) }
    }

    func request(_ kind: PermissionKind, openSettingsIfDenied: Bool = true) {
        switch kind {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
                return
            }
        case .accessibility:
            // String literal instead of kAXTrustedCheckOptionPrompt (a mutable C global, rejected by Swift 6).
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if AXIsProcessTrustedWithOptions(options) { refresh(); return }
        case .inputMonitoring:
            if CGPreflightListenEventAccess() || CGRequestListenEventAccess() { refresh(); return }
        }
        if openSettingsIfDenied { NSWorkspace.shared.open(kind.settingsURL) }
    }

    /// TCC has no change notification, so poll. Cheap: three syscalls every 1.5 s.
    func startPolling(onChange: @escaping @MainActor () -> Void) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let before = (microphone, accessibility, inputMonitoring)
                refresh()
                if before != (microphone, accessibility, inputMonitoring) { onChange() }
            }
        }
    }
}
