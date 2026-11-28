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
