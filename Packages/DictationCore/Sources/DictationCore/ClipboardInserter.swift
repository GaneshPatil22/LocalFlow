import Foundation

public struct PasteboardEntry: Equatable, Sendable {
    public var type: String
    public var data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }
}

/// One pasteboard item with all of its representations, in the original (preference) order.
public struct PasteboardItemSnapshot: Equatable, Sendable {
    public var entries: [PasteboardEntry]

    public init(entries: [PasteboardEntry]) {
        self.entries = entries
    }
}

/// Minimal pasteboard surface so clipboard save/restore logic is testable without AppKit.
@MainActor
public protocol PasteboardProtocol: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> [PasteboardItemSnapshot]
    func restore(_ items: [PasteboardItemSnapshot])
    /// Writes `text`, marked transient so clipboard managers ignore it.
    func writeTransientString(_ text: String)
}

public enum InsertionError: Error, Equatable, LocalizedError {
    case accessibilityNotGranted
    case secureInputActive
    case eventCreationFailed

    public var errorDescription: String? {
        switch self {
        case .accessibilityNotGranted:
            "Accessibility permission is missing, so the text couldn't be pasted. It's on your clipboard."
        case .secureInputActive:
            "The focused field is a password field, so the text wasn't pasted. It's on your clipboard."
        case .eventCreationFailed:
            "Couldn't simulate ⌘V. The text is on your clipboard."
        }
    }
}

/// Inserts text by: snapshot clipboard → write text → ⌘V → restore clipboard (if nobody else touched it).
@MainActor
public final class ClipboardInserter: TextInserting {
    private let pasteboard: any PasteboardProtocol
    private let restoreDelay: Duration
    private let sendPaste: @MainActor () throws -> Void

    /// - Parameters:
    ///   - restoreDelay: Target apps read the pasteboard asynchronously after receiving ⌘V; restoring too early pastes the old content.
    ///   - sendPaste: Posts the ⌘V keystroke. Throws `InsertionError` when it can't.
    public init(
        pasteboard: any PasteboardProtocol,
        restoreDelay: Duration = .milliseconds(250),
        sendPaste: @escaping @MainActor () throws -> Void
    ) {
        self.pasteboard = pasteboard
        self.restoreDelay = restoreDelay
        self.sendPaste = sendPaste
    }

    public func insert(_ text: String) async throws {
        let saved = pasteboard.snapshot()
        pasteboard.writeTransientString(text)
        let ourChangeCount = pasteboard.changeCount

        // On failure, leave the transcript on the clipboard so the user can paste it manually.
        try sendPaste()

        try? await Task.sleep(for: restoreDelay)

        // If the user (or another app) copied something meanwhile, don't clobber it.
        guard pasteboard.changeCount == ourChangeCount else { return }
        pasteboard.restore(saved)
    }
}
