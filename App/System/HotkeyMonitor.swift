import CoreGraphics
import DictationCore

/// Listen-only CGEventTap that detects the modifier-only hold-to-talk key.
/// Requires Input Monitoring. Listen-only means we never swallow or delay keystrokes.
@MainActor
final class HotkeyMonitor {
    var onEvent: ((HotkeyEvent) -> Void)?
    var trigger: HotkeyTrigger {
        get { decoder.trigger }
        set { decoder.trigger = newValue }
    }

    private var decoder: HotkeyDecoder
    private var tap: CFMachPort?

    init(trigger: HotkeyTrigger) {
        decoder = HotkeyDecoder(trigger: trigger)
    }

    /// Returns false if the tap couldn't be created (Input Monitoring missing).
    func start() -> Bool {
        if tap != nil { return true }

        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        return true
    }

    fileprivate func handle(type: CGEventType, keyCode: Int64, flags: UInt64) {
        let event: HotkeyEvent?
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            event = nil
        case .flagsChanged:
            event = decoder.flagsChanged(keyCode: keyCode, flags: flags)
        case .keyDown:
            event = decoder.keyDown(keyCode: keyCode)
        default:
            event = nil
        }
        if let event { onEvent?(event) }
    }
}

/// C callback. The tap's run loop source is on the main run loop, so this always runs on the main thread.
private func hotkeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let userInfo {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags.rawValue
        let monitorPointer = UInt(bitPattern: userInfo)
        MainActor.assumeIsolated {
            let monitor = Unmanaged<HotkeyMonitor>
                .fromOpaque(UnsafeRawPointer(bitPattern: monitorPointer)!)
                .takeUnretainedValue()
            monitor.handle(type: type, keyCode: keyCode, flags: flags)
        }
    }
    return Unmanaged.passUnretained(event)
}
