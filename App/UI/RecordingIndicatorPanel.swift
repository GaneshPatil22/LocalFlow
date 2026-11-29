import AppKit
import DictationCore
import Observation
import SwiftUI

/// Floating pill near the bottom of the screen. It's a non-activating panel that ignores the mouse,
/// so it never steals focus from the app we're about to paste into.
@MainActor
final class RecordingIndicatorController {
    private let state = IndicatorState()
    private let levelMeter: AudioLevelMeter
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    init(levelMeter: AudioLevelMeter) {
        self.levelMeter = levelMeter
    }

    func update(_ phase: DictationPhase, mode: DictationMode = .dictate) {
        hideTask?.cancel()
        state.mode = mode
        switch phase {
        case .idle:
            panel?.orderOut(nil)
        case .recording, .transcribing, .editing:
            state.phase = phase
            show()
        case .failed:
            state.phase = phase
            show()
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.panel?.orderOut(nil)
            }
        }
    }

    private func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        guard let hosting = panel.contentView else { return }

        let size = hosting.fittingSize
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrame(
                NSRect(x: frame.midX - size.width / 2, y: frame.minY + 28, width: size.width, height: size.height),
                display: true
            )
        }
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: IndicatorView(state: state, levelMeter: levelMeter))
        return panel
    }
}

@MainActor
@Observable
private final class IndicatorState {
    var phase: DictationPhase = .idle
    var mode: DictationMode = .dictate
}

private struct IndicatorView: View {
    let state: IndicatorState
    let levelMeter: AudioLevelMeter

    var body: some View {
        HStack(spacing: 8) {
            switch state.phase {
            case .recording:
                if state.mode == .edit {
                    Image(systemName: "pencil").foregroundStyle(.orange)
                }
                LevelBars(levelMeter: levelMeter)
                Text(state.mode == .edit ? "Say the edit" : "Listening")
            case .transcribing:
                ProgressView().controlSize(.small)
                Text("Transcribing")
            case .editing:
                ProgressView().controlSize(.small)
                Text("Editing")
            case let .failed(message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(message)
                    .lineLimit(3)
                    .frame(maxWidth: 380, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            case .idle:
                EmptyView()
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.black.opacity(0.82), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(6)
        .fixedSize()
    }
}

/// Five bars driven by the live mic level, so you can see the app is hearing you.
private struct LevelBars: View {
    let levelMeter: AudioLevelMeter
    private let weights: [Float] = [0.55, 0.8, 1.0, 0.8, 0.55]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let level = levelMeter.level
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(weights.indices, id: \.self) { index in
                    Capsule()
                        .fill(.red)
                        .frame(width: 3, height: CGFloat(4 + 12 * min(1, level * weights[index] * 1.3)))
                }
            }
            .frame(width: 24, height: 16)
            .animation(.linear(duration: 0.05), value: level)
        }
    }
}
