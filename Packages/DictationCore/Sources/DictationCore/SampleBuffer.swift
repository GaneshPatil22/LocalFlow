import Accelerate
import Synchronization

/// Thread-safe accumulator for 16 kHz mono samples.
/// Written from the realtime audio tap thread, drained on the main actor.
public final class SampleBuffer: Sendable {
    private let storage: Mutex<[Float]>

    public init(reservingCapacity capacity: Int = 16_000 * 60) {
        var initial: [Float] = []
        initial.reserveCapacity(capacity)
        storage = Mutex(initial)
    }

    public func append(_ samples: UnsafeBufferPointer<Float>) {
        storage.withLock { $0.append(contentsOf: samples) }
    }

    public func append(_ samples: [Float]) {
        storage.withLock { $0.append(contentsOf: samples) }
    }

    /// Returns everything captured so far and empties the buffer (capacity is kept).
    public func drain() -> [Float] {
        storage.withLock { buffer in
            let samples = buffer
            buffer.removeAll(keepingCapacity: true)
            return samples
        }
    }

    public var count: Int {
        storage.withLock { $0.count }
    }
}

public enum AudioMath {
    /// Root-mean-square level of the signal (0 for empty input).
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return vDSP.rootMeanSquare(samples)
    }
}

/// Smoothed input level for the on-screen meter. Written from the audio thread, read by the UI.
public final class AudioLevelMeter: Sendable {
    private let state = Mutex<Float>(0)

    public init() {}

    /// 0…1, perceptually scaled.
    public var level: Float { state.withLock { $0 } }

    public func update(rms: Float) {
        let target = Self.normalizedLevel(rms: rms)
        state.withLock { current in
            // Fast attack, slower release, so the meter feels responsive but not jittery.
            let factor: Float = target > current ? 0.6 : 0.15
            current += (target - current) * factor
        }
    }

    public func reset() {
        state.withLock { $0 = 0 }
    }

    /// Maps RMS to 0…1 on a dB scale: -50 dBFS (silence) → 0, -10 dBFS (loud speech) → 1.
    public static func normalizedLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels + 50) / 40))
    }
}
