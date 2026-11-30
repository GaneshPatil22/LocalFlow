import DictationCore
import SwiftUI

/// "Set Up AI Cleanup": one button that installs Ollama, starts it and downloads the model.
struct OllamaSetupView: View {
    let model: AppModel
    @State private var chosenModel: String

    init(model: AppModel) {
        self.model = model
        _chosenModel = State(initialValue: model.suggestedCleanupModel)
    }

    private var installer: OllamaInstaller { model.ollamaInstaller }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set Up AI Cleanup").font(.title2.bold())
                    Text("Needed for cleanup, voice editing and translation.").foregroundStyle(.secondary)
                }
            }

            Text("LocalFlow installs **Ollama** (free, runs the AI on this Mac) and downloads the AI model. Everything is automatic. After this, nothing leaves your Mac.")
                .fixedSize(horizontal: false, vertical: true)

            Picker("AI model", selection: $chosenModel) {
                ForEach(Self.models, id: \.self) { name in
                    Text(label(for: name)).tag(name)
                }
            }
            .disabled(installer.isRunning)

            Text(modelDescription)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Downloads: Ollama \(OllamaSetup.approximateAppSize) (skipped if already installed) and the model \(OllamaSetup.approximateDownloadSize(of: chosenModel)). Usually 5–15 minutes.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            progress

            Spacer(minLength: 0)

            HStack {
                Spacer()
                switch installer.step {
                case .done:
                    Button("Done") { model.closeOllamaSetup() }.keyboardShortcut(.defaultAction)
                case _ where installer.isRunning:
                    Button("Cancel") { installer.cancel() }
                default:
                    Button(isRetry ? "Try Again" : "Set Up Automatically") { model.setUpOllama(model: chosenModel) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
    }

    private var isRetry: Bool {
        if case .failed = installer.step { true } else { false }
    }

    private static let models = [CleanupSettings.recommendedModel, "qwen2.5:3b"]

    private func label(for name: String) -> String {
        let kind = name == CleanupSettings.recommendedModel ? "Best" : "Lighter"
        let recommended = name == model.suggestedCleanupModel ? " (recommended for this Mac)" : ""
        return "\(kind): \(name)\(recommended)"
    }

    private var modelDescription: String {
        chosenModel == CleanupSettings.recommendedModel
            ? "Removes fillers, applies spoken corrections (“Friday, no wait, Monday”) and formats emails and lists. Needs about 5 GB of memory while in use."
            : "Fast and light: removes fillers and fixes punctuation, but can't handle corrections or formatting. Good for Macs with 8 GB of memory."
    }

    @ViewBuilder private var progress: some View {
        switch installer.step {
        case .idle:
            Label("Ready when you are.", systemImage: "arrow.down.circle").foregroundStyle(.secondary)
        case .checking:
            row("Checking what's already installed…", fraction: nil)
        case let .downloadingApp(fraction):
            row("Step 1 of 3: Downloading Ollama…", fraction: fraction)
        case .installingApp:
            row("Step 1 of 3: Installing Ollama into Applications…", fraction: nil)
        case .startingServer:
            row("Step 2 of 3: Starting Ollama…", fraction: nil, detail: "The first start can take up to a minute.")
        case let .downloadingModel(fraction, detail):
            row("Step 3 of 3: Downloading \(chosenModel)…", fraction: fraction, detail: detail)
        case let .done(name):
            VStack(alignment: .leading, spacing: 6) {
                Label("All set. AI Cleanup is on, using \(name).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.headline)
                Text("Ollama starts with your Mac from now on (it shows a llama icon in the menu bar). Voice editing and translation work too.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case let .failed(message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, fraction: Double?, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            if let fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
