import Foundation

/// Semantic keyboard events produced by the system hotkey monitor.
public enum HotkeyEvent: Equatable, Sendable {
    case triggerDown
    case triggerUp
    /// Any other key or modifier pressed while the trigger is held (e.g. ⌥E for é).
    case otherKey
    case escape
}

public enum HotkeyAction: Equatable, Sendable {
    case none
    case startRecording
    case stopAndTranscribe
    case cancelRecording
    /// Esc while transcribing: abandon the in-flight transcription, paste nothing.
    case cancelProcessing
}

/// Pure hold-to-talk state machine. Time is injected so it is deterministic in tests.
public struct HotkeyStateMachine: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case recording(startedAt: TimeInterval)
        /// Transcribing/inserting. New presses are ignored until `finishProcessing()`.
        case busy
    }

    public private(set) var state: State = .idle
    /// Holds shorter than this are treated as accidental taps and discarded.
    public var minimumHold: TimeInterval

    public init(minimumHold: TimeInterval = 0.25) {
        self.minimumHold = minimumHold
    }

    public mutating func handle(_ event: HotkeyEvent, at time: TimeInterval) -> HotkeyAction {
        switch (state, event) {
        case (.idle, .triggerDown):
            state = .recording(startedAt: time)
            return .startRecording

        case let (.recording(startedAt), .triggerUp):
            if time - startedAt < minimumHold {
                state = .idle
                return .cancelRecording
            }
            state = .busy
            return .stopAndTranscribe

        case (.recording, .otherKey), (.recording, .escape):
            // The user is typing a chord with the trigger modifier, or explicitly cancelled.
            state = .idle
            return .cancelRecording

        case (.busy, .escape):
            state = .idle
            return .cancelProcessing

        default:
            return .none
        }
    }

    public mutating func finishProcessing() {
        if state == .busy { state = .idle }
    }

    public mutating func reset() {
        state = .idle
    }
}

/// Turns raw CGEvent data (key code + modifier flag bits) into `HotkeyEvent`s.
/// Kept free of CoreGraphics so it can be unit-tested.
public struct HotkeyDecoder: Sendable {
    // Virtual key codes (Carbon kVK_*) and device-dependent flag masks (IOKit NX_*).
    static let rightOptionKeyCode: Int64 = 61   // kVK_RightOption
    static let fnKeyCode: Int64 = 63            // kVK_Function
    static let escapeKeyCode: Int64 = 53        // kVK_Escape
    static let rightOptionMask: UInt64 = 0x0000_0040  // NX_DEVICERALTKEYMASK
    static let fnMask: UInt64 = 0x0080_0000           // NX_SECONDARYFNMASK / CGEventFlags.maskSecondaryFn
    static let rightCommandKeyCode: Int64 = 54  // kVK_RightCommand
    static let rightControlKeyCode: Int64 = 62  // kVK_RightControl
    static let rightCommandMask: UInt64 = 0x0000_0010  // NX_DEVICERCMDKEYMASK
    static let rightControlMask: UInt64 = 0x0000_2000  // NX_DEVICERCTLKEYMASK

    public var trigger: HotkeyTrigger {
        didSet { if trigger != oldValue { isHeld = false } }
    }
    public private(set) var isHeld = false

    public init(trigger: HotkeyTrigger) {
        self.trigger = trigger
    }

    public mutating func flagsChanged(keyCode: Int64, flags: UInt64) -> HotkeyEvent? {
        let (triggerKeyCode, mask) = switch trigger {
        case .rightOption: (Self.rightOptionKeyCode, Self.rightOptionMask)
        case .fn: (Self.fnKeyCode, Self.fnMask)
        case .rightCommand: (Self.rightCommandKeyCode, Self.rightCommandMask)
        case .rightControl: (Self.rightControlKeyCode, Self.rightControlMask)
        }

        guard keyCode == triggerKeyCode else {
            // Another modifier changed while holding the trigger → it's a chord, not dictation.
            return isHeld ? .otherKey : nil
        }
        let down = flags & mask != 0
        guard down != isHeld else { return nil }
        isHeld = down
        return down ? .triggerDown : .triggerUp
    }

    /// Esc is always reported (it cancels an in-flight transcription); other keys only while the trigger is held.
    public mutating func keyDown(keyCode: Int64) -> HotkeyEvent? {
        if keyCode == Self.escapeKeyCode { return .escape }
        return isHeld ? .otherKey : nil
    }
}
