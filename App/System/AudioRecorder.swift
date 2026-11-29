import Accelerate
@preconcurrency import AVFoundation
import DictationCore

enum AudioRecorderError: LocalizedError {
    case microphoneNotAuthorized
    case noInputDevice
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .microphoneNotAuthorized: "Microphone access is not granted. Open LocalFlow › Setup Guide."
        case .noInputDevice: "No audio input device is available."
        case .converterUnavailable: "Couldn't set up audio conversion to 16 kHz."
        }
    }
}

/// AVAudioEngine capture → AVAudioConverter → 16 kHz mono Float32 into a `SampleBuffer`.
/// The engine only runs while the hotkey is held, so the orange mic indicator only shows while dictating.
@MainActor
final class AudioRecorder: AudioRecording {
    let levelMeter = AudioLevelMeter()

    /// Core Audio device UID; nil = system default input.
    var preferredDeviceUID: String? {
        didSet {
            guard preferredDeviceUID != oldValue else { return }
            rebuildEngine()
        }
    }

    /// Apple's voice processing (noise suppression + automatic gain). Turning it on costs ~1.2 s, so it's
    /// done once here (setting change, launch, device change), not on key press; later starts take ~80 ms.
    var noiseSuppression = false {
        didSet {
            guard noiseSuppression != oldValue else { return }
            rebuildEngine()
        }
    }

    private var engine = AVAudioEngine()
    /// Voice processing is enabled on the current engine's input node.
    private var voiceProcessingActive = false
    private let buffer = SampleBuffer()
    private var isRunning = false
    private var configurationObserver: (any NSObjectProtocol)?

    init() {
        // Device changes (AirPods connecting, default input switched) invalidate the engine graph.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildEngine() }
        }
    }

    func start() throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioRecorderError.microphoneNotAuthorized
        }
        if isRunning { teardown() }
        _ = buffer.drain()
        levelMeter.reset()
        try startEngine()
    }

    func stop() -> [Float] {
        teardown()
        return buffer.drain()
    }

    func cancel() {
        teardown()
        _ = buffer.drain()
    }

    private func startEngine() throws {
        let input = engine.inputNode
        if noiseSuppression, !voiceProcessingActive { prepareVoiceProcessing() }
        let voiceProcessing = voiceProcessingActive
        if !voiceProcessing { applyPreferredDevice() }

        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioRecorderError.noInputDevice
        }
        guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw AudioRecorderError.converterUnavailable }
        if voiceProcessing, inputFormat.channelCount > 1 {
            // Voice processing reports several channels; the processed voice is channel 0.
            converter.downmix = false
            converter.channelMap = [0]
        } else {
            converter.downmix = true
        }

        let processor = TapProcessor(converter: converter, outputFormat: outputFormat, sink: buffer, meter: levelMeter)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat, block: processor.makeTapBlock())

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
    }

    private func applyPreferredDevice() {
        if let uid = preferredDeviceUID, let deviceID = AudioDevices.deviceID(forUID: uid), let unit = engine.inputNode.audioUnit {
            // If the chosen device is unplugged we silently fall back to the system default.
            AudioDevices.setInputDevice(deviceID, on: unit)
        }
    }

    private func prepareVoiceProcessing() {
        let input = engine.inputNode
        applyPreferredDevice()
        do {
            try input.setVoiceProcessingEnabled(true)
            // Don't turn down music or calls while dictating.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            voiceProcessingActive = true
        } catch {
            // Some devices don't support it; record unprocessed rather than fail.
            voiceProcessingActive = false
        }
    }

    private func teardown() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        levelMeter.reset()
    }

    private func rebuildEngine() {
        let wasRunning = isRunning
        teardown()
        engine = AVAudioEngine()
        voiceProcessingActive = false
        if noiseSuppression { prepareVoiceProcessing() }
        if wasRunning {
            // Keep the samples captured so far and continue on the new device.
            try? startEngine()
        }
    }
}

/// Runs on the realtime audio thread. Deliberately not main-actor isolated: a closure created in a
/// @MainActor context would trip Swift 6's runtime isolation check when invoked from the audio thread.
private final class TapProcessor: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let sink: SampleBuffer
    private let meter: AudioLevelMeter
    private let ratio: Double

    init(converter: AVAudioConverter, outputFormat: AVAudioFormat, sink: SampleBuffer, meter: AudioLevelMeter) {
        self.converter = converter
        self.outputFormat = outputFormat
        self.sink = sink
        self.meter = meter
        self.ratio = outputFormat.sampleRate / converter.inputFormat.sampleRate
    }

    nonisolated func makeTapBlock() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in process(buffer) }
    }

    private func process(_ input: AVAudioPCMBuffer) {
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }

        let feed = InputFeed(buffer: input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            feed.next(outStatus)
        }
        guard status != .error, let channel = output.floatChannelData?[0], output.frameLength > 0 else { return }
        let samples = UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
        sink.append(samples)
        meter.update(rms: vDSP.rootMeanSquare(samples))
    }
}

/// Hands the converter one buffer, then reports "no data now" so the converter keeps its resampler state.
private final class InputFeed: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private var consumed = false

    init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if consumed {
            status.pointee = .noDataNow
            return nil
        }
        consumed = true
        status.pointee = .haveData
        return buffer
    }
}
