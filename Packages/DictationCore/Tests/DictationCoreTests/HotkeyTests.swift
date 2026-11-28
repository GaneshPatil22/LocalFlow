import Testing
@testable import DictationCore

@Suite("HotkeyStateMachine")
struct HotkeyStateMachineTests {
    @Test func holdAndReleaseTranscribes() {
        var machine = HotkeyStateMachine(minimumHold: 0.25)
        #expect(machine.handle(.triggerDown, at: 10) == .startRecording)
        #expect(machine.handle(.triggerUp, at: 11) == .stopAndTranscribe)
        #expect(machine.state == .busy)
        machine.finishProcessing()
        #expect(machine.state == .idle)
    }

    @Test func tapShorterThanMinimumHoldCancels() {
        var machine = HotkeyStateMachine(minimumHold: 0.25)
        _ = machine.handle(.triggerDown, at: 10)
        #expect(machine.handle(.triggerUp, at: 10.1) == .cancelRecording)
        #expect(machine.state == .idle)
    }

    @Test(arguments: [HotkeyEvent.otherKey, .escape])
    func chordOrEscapeCancels(event: HotkeyEvent) {
        var machine = HotkeyStateMachine()
        _ = machine.handle(.triggerDown, at: 0)
        #expect(machine.handle(event, at: 1) == .cancelRecording)
        // Releasing the trigger afterwards must not start a transcription.
        #expect(machine.handle(.triggerUp, at: 2) == .none)
    }

    @Test func pressesWhileBusyAreIgnored() {
        var machine = HotkeyStateMachine()
        _ = machine.handle(.triggerDown, at: 0)
        _ = machine.handle(.triggerUp, at: 1)
        #expect(machine.handle(.triggerDown, at: 1.5) == .none)
        #expect(machine.handle(.triggerUp, at: 3) == .none)
        machine.finishProcessing()
        #expect(machine.handle(.triggerDown, at: 4) == .startRecording)
    }

    @Test func escapeWhileBusyCancelsProcessing() {
        var machine = HotkeyStateMachine()
        _ = machine.handle(.triggerDown, at: 0)
        _ = machine.handle(.triggerUp, at: 1)
        #expect(machine.handle(.escape, at: 1.5) == .cancelProcessing)
        #expect(machine.state == .idle)
        #expect(machine.handle(.escape, at: 2) == .none)
    }

    @Test func repeatedDownWhileRecordingIsIgnored() {
        var machine = HotkeyStateMachine()
        _ = machine.handle(.triggerDown, at: 0)
        #expect(machine.handle(.triggerDown, at: 0.5) == .none)
        #expect(machine.state == .recording(startedAt: 0))
    }

    @Test func otherKeysWhileIdleDoNothing() {
        var machine = HotkeyStateMachine()
        #expect(machine.handle(.otherKey, at: 0) == .none)
        #expect(machine.handle(.triggerUp, at: 0) == .none)
        #expect(machine.state == .idle)
    }
}

@Suite("HotkeyDecoder")
struct HotkeyDecoderTests {
    let rightOption: Int64 = 61
    let leftOption: Int64 = 58
    let fn: Int64 = 63
    let rightOptionDown: UInt64 = 0x0008_0040 // maskAlternate | NX_DEVICERALTKEYMASK
    let leftOptionDown: UInt64 = 0x0008_0020  // maskAlternate | NX_DEVICELALTKEYMASK
    let fnDown: UInt64 = 0x0080_0000

    @Test func rightOptionPressAndRelease() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        #expect(decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown) == .triggerDown)
        #expect(decoder.isHeld)
        #expect(decoder.flagsChanged(keyCode: rightOption, flags: 0) == .triggerUp)
        #expect(!decoder.isHeld)
    }

    @Test func leftOptionDoesNotTrigger() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        #expect(decoder.flagsChanged(keyCode: leftOption, flags: leftOptionDown) == nil)
    }

    @Test func rightOptionStillHeldWhenLeftOptionReleased() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        _ = decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown)
        // Another modifier changing while held is a chord.
        #expect(decoder.flagsChanged(keyCode: leftOption, flags: rightOptionDown | leftOptionDown) == .otherKey)
        #expect(decoder.isHeld)
    }

    @Test func fnTrigger() {
        var decoder = HotkeyDecoder(trigger: .fn)
        #expect(decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown) == nil)
        #expect(decoder.flagsChanged(keyCode: fn, flags: fnDown) == .triggerDown)
        #expect(decoder.flagsChanged(keyCode: fn, flags: 0) == .triggerUp)
    }

    @Test func duplicateFlagEventsAreDeduplicated() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        _ = decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown)
        #expect(decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown) == nil)
    }

    @Test func keyDownWhileHeld() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        #expect(decoder.keyDown(keyCode: 14) == nil)
        #expect(decoder.keyDown(keyCode: 53) == .escape) // Esc always reported (cancels transcription)
        _ = decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown)
        #expect(decoder.keyDown(keyCode: 14) == .otherKey)
        #expect(decoder.keyDown(keyCode: 53) == .escape)
    }

    @Test func changingTriggerResetsHeldState() {
        var decoder = HotkeyDecoder(trigger: .rightOption)
        _ = decoder.flagsChanged(keyCode: rightOption, flags: rightOptionDown)
        decoder.trigger = .fn
        #expect(!decoder.isHeld)
    }
}
