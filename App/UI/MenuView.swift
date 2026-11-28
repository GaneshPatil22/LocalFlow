import AppKit
import DictationCore
import SwiftUI

struct MenuView: View {
    let model: AppModel

    var body: some View {
        Text(model.statusLine)

        if case let .failed(message) = model.dictation.phase {
            Text("Last error: \(message)")
        }

        let missing = model.missingPermissions
        if !missing.isEmpty {
            Divider()
            Section("Permissions needed") {
                ForEach(missing) { kind in
                    Button("Grant \(kind.title) (to \(kind.purpose))…") {
                        model.requestPermission(kind)
                    }
                }
                Button("Show LocalFlow.app in Finder (drag into the list if it's missing)") {
                    model.revealAppInFinder()
                }
            }
        }
        if !model.isHotkeyActive && (model.permissions.inputMonitoring || model.permissions.accessibility) {
            Button("Relaunch LocalFlow") { model.relaunch() }
        }

        Divider()

        Picker("Hotkey", selection: Binding(get: { model.settings.hotkey }, set: { model.setHotkey($0) })) {
            ForEach(HotkeyTrigger.allCases) { trigger in
                Text(trigger.displayName).tag(trigger)
            }
        }
        if model.settings.hotkey == .fn {
            Text("Tip: set Keyboard › “Press 🌐 key to” › Do Nothing")
        }

        Button("Copy Last Transcript") { model.copyLastTranscript() }
            .disabled(model.dictation.lastTranscript == nil)

        if case .failed = model.modelManager.state {
            Button("Retry Loading Model") { model.retryModelLoad() }
        }

        Divider()

        Button("Quit LocalFlow") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
