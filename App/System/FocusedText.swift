import AppKit
import ApplicationServices
import Carbon.HIToolbox
import DictationCore

/// Small Accessibility helpers for the focused text element. Every call uses a short messaging timeout
/// so an unresponsive app can't stall LocalFlow.
enum FocusedText {
    static let timeout: Float = 0.25

    static func focusedElement() -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if (subrole as? String) == kAXSecureTextFieldSubrole { return nil }
        return element
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    /// Text around the cursor in the focused field: up to `beforeCount` characters before it and
    /// `afterCount` after it. nil when the app doesn't expose its text.
    static func textAroundCursor(beforeCount: Int = 1500, afterCount: Int = 400) -> (before: String, after: String)? {
        guard let element = focusedElement(), let value = string(element, kAXValueAttribute), !value.isEmpty,
              value.count <= 200_000
        else { return nil }
        let utf16 = Array(value.utf16)
        let cursor = selectedRange(element).map { min(max(0, $0.location), utf16.count) } ?? utf16.count
        let start = max(0, cursor - beforeCount)
        let end = min(utf16.count, cursor + afterCount)
        let before = String(decoding: utf16[start..<cursor], as: UTF16.self)
        let after = String(decoding: utf16[cursor..<end], as: UTF16.self)
        return (before, after)
    }
}

/// Reads the selection for voice editing: Accessibility first, then a ⌘C fallback for apps that don't
/// expose it (browsers, Electron). The fallback restores the user's clipboard afterwards.
@MainActor
final class SelectionReader: SelectionReading {
    private let pasteboard = SystemPasteboard()

    func selectedText() async -> String? {
        if let element = FocusedText.focusedElement() {
            if let selected = FocusedText.string(element, kAXSelectedTextAttribute), !selected.isEmpty {
                return selected
            }
            // The app reports an empty selection: don't fall back to ⌘C, which in some editors copies the
            // whole line when nothing is selected (and the paste would then duplicate it).
            if let range = FocusedText.selectedRange(element), range.length == 0 {
                return nil
            }
        }
        return await copySelection()
    }

    private func copySelection() async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let saved = pasteboard.snapshot()
        let before = pasteboard.changeCount
        guard Self.sendCommandC() else { return nil }

        var copied: String?
        for _ in 0..<20 { // up to ~400 ms for the app to fill the clipboard
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before {
                copied = NSPasteboard.general.string(forType: .string)
                break
            }
        }
        if pasteboard.changeCount != before { pasteboard.restore(saved) }
        return copied
    }

    private static func sendCommandC() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

/// Captures names and terms near the cursor when recording starts (in the background, so the key press
/// never waits on a slow app), for `DictationContext.screenTerms`.
@MainActor
final class ScreenContextReader {
    private(set) var terms: [String] = []
    private var task: Task<Void, Never>?

    func capture(excluding vocabulary: [String]) {
        task?.cancel()
        terms = []
        task = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> [String] in
                guard let text = FocusedText.textAroundCursor() else { return [] }
                return ScreenContext.terms(before: text.before, after: text.after, exclude: vocabulary)
            }.value
            guard !Task.isCancelled else { return }
            self?.terms = found
        }
    }

    func clear() {
        task?.cancel()
        terms = []
    }
}
