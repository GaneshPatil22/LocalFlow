import AppKit
import DictationCore
import Observation
import SwiftUI

/// Floating pill near the bottom of the screen. It's a non-activating panel that ignores the mouse,
/// so it never steals focus from the app we're about to paste into.
@MainActor
final class RecordingIndicatorController {
    private let state = IndicatorState()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func update(_ phase: DictationPhase) {
        hideTask?.cancel()
        switch phase {
        case .idle:
            panel?.orderOut(nil)
        case .recording, .transcribing:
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
        panel.contentView = NSHostingView(rootView: IndicatorView(state: state))
        return panel
    }
}

@MainActor
@Observable
private final class IndicatorState {
    var phase: DictationPhase = .idle
}

private struct IndicatorView: View {
    let state: IndicatorState
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 8) {
            switch state.phase {
            case .recording:
                Circle()
                    .fill(.red)
                    .frame(width: 10, height: 10)
                    .scaleEffect(pulse ? 1.25 : 0.85)
                    .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: pulse)
                    .onAppear { pulse = true }
                    .onDisappear { pulse = false }
                Text("Listening")
            case .transcribing:
                ProgressView().controlSize(.small)
                Text("Transcribing")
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
