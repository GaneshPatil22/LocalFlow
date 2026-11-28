import DictationCore
import SwiftUI

/// First-run guide: permissions with live status and clear error states, model download, and a test area.
struct OnboardingView: View {
    let model: AppModel
    @State private var testText = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content.padding(24)
            }
            Divider()
            footer.padding(.horizontal, 24).padding(.vertical, 12)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            VStack(spacing: 10) {
                StepRow(
                    number: 1,
                    title: "Microphone",
                    detail: micDetail,
                    status: model.permissions.microphone ? .done : (model.permissions.microphoneDenied ? .error : .todo),
                    actionTitle: model.permissions.microphoneDenied ? "Open Settings" : "Allow"
                ) { model.requestPermission(.microphone) }

                StepRow(
                    number: 2,
                    title: "Accessibility",
                    detail: model.permissions.accessibility
                        ? "Granted. LocalFlow can paste into the focused app."
                        : "Needed to paste with a simulated ⌘V. System Settings opens; switch LocalFlow on.",
                    status: model.permissions.accessibility ? .done : .todo,
                    actionTitle: "Open Settings"
                ) { model.requestPermission(.accessibility) }

                StepRow(
                    number: 3,
                    title: "Hotkey listening",
                    detail: hotkeyDetail,
                    status: model.isHotkeyActive ? .done : (model.permissions.accessibility || model.permissions.inputMonitoring ? .error : .todo),
                    actionTitle: hotkeyActionTitle
                ) {
                    if model.permissions.accessibility || model.permissions.inputMonitoring {
                        model.relaunch()
                    } else {
                        model.requestPermission(.inputMonitoring)
                    }
                }

                StepRow(
                    number: 4,
                    title: "Speech model",
                    detail: modelDetail,
                    status: modelStatus,
                    actionTitle: modelActionTitle
                ) { model.retryModelLoad() }

                if case let .downloading(fraction) = model.modelManager.state {
                    ProgressView(value: fraction).padding(.leading, 40)
                } else if model.modelManager.state == .loading {
                    ProgressView().progressViewStyle(.linear).padding(.leading, 40)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("5. Try it").font(.headline)
                Text("Click in the box, hold **\(model.settings.hotkey.displayName)**, say something, then release.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextEditor(text: $testText)
                    .font(.body)
                    .frame(height: 70)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            }

        }
    }

    private var footer: some View {
        HStack {
            Text("Missing an entry in a System Settings list? Use **+** and pick LocalFlow.app.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Show App in Finder") { model.revealAppInFinder() }
                .controlSize(.small)
            Spacer()
            Button("Done") { model.completeOnboarding() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("Welcome to LocalFlow").font(.title2.bold())
                Text("Hold a key, speak, release: your words are typed wherever the cursor is. Everything runs on this Mac.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var micDetail: String {
        if model.permissions.microphone { return "Granted." }
        if model.permissions.microphoneDenied {
            return "Denied earlier. Open System Settings › Privacy & Security › Microphone and switch LocalFlow on."
        }
        return "Needed to hear you while the hotkey is held. Audio never leaves your Mac."
    }

    private var hotkeyDetail: String {
        if model.isHotkeyActive { return "Active. Holding \(model.settings.hotkey.displayName) starts dictation." }
        if model.permissions.accessibility || model.permissions.inputMonitoring {
            return "Permission is granted, but macOS needs LocalFlow to restart before it can listen."
        }
        return "Comes with Accessibility (step 2). If it still isn't active, grant Input Monitoring."
    }

    private var hotkeyActionTitle: String {
        model.permissions.accessibility || model.permissions.inputMonitoring ? "Relaunch" : "Input Monitoring"
    }

    private var modelDetail: String {
        let name = WhisperModelOption.catalog.first { $0.variant == model.settings.modelVariant }?.title ?? model.settings.modelVariant
        switch model.modelManager.state {
        case .ready: return "\(name) is loaded and ready."
        case .downloading: return "Downloading \(name) (one time only)…"
        case .loading: return "Loading \(name). The first time, macOS compiles it for your chip, which can take a few minutes."
        case let .failed(message): return "Couldn't load \(name): \(message)"
        case .idle: return "\(name) will download once, then works offline."
        }
    }

    private var modelStatus: StepRow.Status {
        switch model.modelManager.state {
        case .ready: .done
        case .failed: .error
        case .downloading, .loading: .working
        case .idle: .todo
        }
    }

    private var modelActionTitle: String? {
        if case .failed = model.modelManager.state { return "Retry" }
        return nil
    }
}

private struct StepRow: View {
    enum Status { case todo, working, done, error }

    let number: Int
    let title: String
    let detail: String
    let status: Status
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(title)").font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(status == .error ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if status != .done, let actionTitle {
                Button(actionTitle, action: action)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
        case .error: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.title2)
        case .working: ProgressView().controlSize(.small)
        case .todo: Image(systemName: "circle").foregroundStyle(.secondary).font(.title2)
        }
    }
}
