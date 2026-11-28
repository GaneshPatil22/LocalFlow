import AppKit
import SwiftUI

/// Hosts SwiftUI windows manually. SwiftUI `Window`/`Settings` scenes are unreliable to open
/// and bring forward from an LSUIElement (menu-bar only) app, so we own the NSWindows.
@MainActor
final class WindowManager {
    private var windows: [String: NSWindow] = [:]

    /// Windows have a fixed size. Letting NSHostingController size the window from SwiftUI content
    /// (`sizingOptions = .preferredContentSize`) caused an AppKit "Update Constraints in Window" loop
    /// crash with wrapping text, because height depends on width and vice versa.
    func show<Content: View>(id: String, title: String, size: CGSize, @ViewBuilder content: () -> Content) {
        if let window = windows[id] {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let hosting = NSHostingView(rootView: content().frame(width: size.width, height: size.height))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.title = title
        window.isReleasedWhenClosed = false
        window.center()
        windows[id] = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close(id: String) {
        windows[id]?.close()
    }
}
