import ApplicationServices
import DictationCore
import Foundation

/// After a paste, remembers the focused text field and its value, then reads the same field again
/// a little later to see whether the user corrected any words (handed to `CorrectionLearner`).
/// Reads only that one field via Accessibility, keeps nothing but the suggested words, and skips
/// secure fields. Apps that don't expose their text (some Electron apps) are simply ignored.
@MainActor
final class CorrectionWatcher {
    /// How long to wait for the user to fix things before comparing.
    var checkDelay: Duration = .seconds(20)
    var onCorrections: (([Correction]) -> Void)?

    private var pending: Task<Void, Never>?

    func watch(pasted: String) {
        pending?.cancel()
        let delay = checkDelay
        pending = Task { [weak self] in
            // Let the target app process ⌘V before taking the "before" snapshot.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let element = Self.focusedTextElement(), let before = Self.value(of: element),
                  before.contains(pasted.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let after = Self.value(of: element) else { return }
            let corrections = CorrectionLearner.corrections(pasted: pasted, before: before, after: after)
            if !corrections.isEmpty { self?.onCorrections?(corrections) }
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private static func focusedTextElement() -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == kAXSecureTextFieldSubrole { return nil }
        return element
    }

    /// The element's text, capped so huge documents aren't diffed.
    private static func value(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String, text.count <= 50_000
        else { return nil }
        return text
    }
}
