import Foundation

/// Pure rolling-window 3-axis wrist user-acceleration RMS calculator (in units of `G`).
///
/// Computes:
/// `RMS = sqrt((1 / N) * sum(ax^2 + ay^2 + az^2))`
/// over the trailing `windowDurationSeconds` (default `1.5 s`).
///
/// Gravity MUST be excluded so a stationary wrist resting at any orientation outputs `~0.0 G`
/// rather than `1.0 G`, preserving `HybridFusionEngine`'s stationary-HR spoof protection.
/// Supports both pre-separated `CMDeviceMotion.userAcceleration` and a high-pass gravity-removal
/// fallback for raw `CMAccelerometerData`.
public struct WristMotionRMSCalculator: Sendable, Equatable {
    private struct EnergySample: Sendable, Equatable {
        let timestamp: TimeInterval
        let magnitudeSquared: Double
    }

    /// Rolling window duration in seconds over which wrist RMS is computed.
    public let windowDurationSeconds: TimeInterval

    /// Low-pass coefficient (`0 < alpha < 1`) used by the raw-accelerometer gravity estimator.
    public let gravityFilterAlpha: Double

    /// Upper bound on buffered samples to keep memory strictly bounded even at high sample rates.
    public let maxBufferedSamples: Int

    private var samples: [EnergySample] = []
    private var estimatedGravity: (x: Double, y: Double, z: Double)?

    public init(
        windowDurationSeconds: TimeInterval = 1.5,
        gravityFilterAlpha: Double = 0.85,
        maxBufferedSamples: Int = 256
    ) {
        self.windowDurationSeconds = windowDurationSeconds.isFinite
            ? max(0.2, windowDurationSeconds)
            : 1.5
        self.gravityFilterAlpha = gravityFilterAlpha.isFinite
            ? min(0.99, max(0.5, gravityFilterAlpha))
            : 0.85
        self.maxBufferedSamples = max(8, maxBufferedSamples)
    }

    /// Number of active samples currently retained in the rolling window.
    public var bufferedSampleCount: Int {
        samples.count
    }

    /// Ingests a gravity-free user-acceleration vector (e.g., `CMDeviceMotion.userAcceleration`)
    /// and returns the updated rolling wrist RMS in `G`.
    @discardableResult
    public mutating func ingestUserAcceleration(_ vector: AccelerationVector) -> Double {
        guard vector.isFinite else {
            return computeRMS()
        }

        // Ignore strictly out-of-order samples older than our rolling horizon.
        if let latest = samples.last?.timestamp, vector.timestamp < latest - windowDurationSeconds {
            return computeRMS()
        }

        let magSq = (vector.x * vector.x) + (vector.y * vector.y) + (vector.z * vector.z)
        samples.append(EnergySample(timestamp: vector.timestamp, magnitudeSquared: magSq))
        pruneSamples(referenceTimestamp: vector.timestamp)
        return computeRMS()
    }

    /// Convenience overload taking explicit user-acceleration components in `G`.
    @discardableResult
    public mutating func ingestUserAcceleration(
        x: Double,
        y: Double,
        z: Double,
        at timestamp: TimeInterval
    ) -> Double {
        ingestUserAcceleration(AccelerationVector(x: x, y: y, z: z, timestamp: timestamp))
    }

    /// Isolates gravity-free 3-axis user acceleration from a raw accelerometer vector (which includes
    /// `1.0 G` gravity) using a first-order low-pass gravity estimator without mutating the RMS window.
    public mutating func isolateUserAcceleration(from raw: AccelerationVector) -> AccelerationVector {
        guard raw.isFinite else {
            return AccelerationVector(x: 0, y: 0, z: 0, timestamp: raw.timestamp)
        }

        let gravity: (x: Double, y: Double, z: Double)
        if let previous = estimatedGravity {
            let a = gravityFilterAlpha
            let oneMinusA = 1.0 - a
            gravity = (
                x: a * previous.x + oneMinusA * raw.x,
                y: a * previous.y + oneMinusA * raw.y,
                z: a * previous.z + oneMinusA * raw.z
            )
        } else {
            // Seed gravity to the first reading so stationary startup produces 0.0 G (no transient spike).
            gravity = (x: raw.x, y: raw.y, z: raw.z)
        }
        estimatedGravity = gravity

        return AccelerationVector(
            x: raw.x - gravity.x,
            y: raw.y - gravity.y,
            z: raw.z - gravity.z,
            timestamp: raw.timestamp
        )
    }

    /// Ingests a raw accelerometer vector (including `1.0 G` gravity), isolates dynamic user
    /// acceleration via a first-order low-pass gravity estimator, and returns the rolling RMS in `G`.
    @discardableResult
    public mutating func ingestRawAccelerometer(_ raw: AccelerationVector) -> Double {
        guard raw.isFinite else {
            return computeRMS()
        }
        let userVector = isolateUserAcceleration(from: raw)
        return ingestUserAcceleration(userVector)
    }

    /// Returns the current rolling wrist RMS at `timestamp`, pruning stale samples so stopping
    /// wrist movement decays cleanly to `0.0 G`.
    public mutating func currentRMS(at timestamp: TimeInterval) -> Double {
        guard timestamp.isFinite else {
            return computeRMS()
        }
        pruneSamples(referenceTimestamp: timestamp)
        return computeRMS()
    }

    /// Non-mutating snapshot of RMS across currently retained samples (without time-pruning).
    public var latestRMS: Double {
        computeRMS()
    }

    /// Clears all buffered samples and gravity filter state.
    public mutating func reset() {
        samples.removeAll(keepingCapacity: false)
        estimatedGravity = nil
    }

    // MARK: - Helpers

    private mutating func pruneSamples(referenceTimestamp: TimeInterval) {
        let cutoff = referenceTimestamp - windowDurationSeconds
        if let firstValidIndex = samples.firstIndex(where: { $0.timestamp >= cutoff }) {
            if firstValidIndex > 0 {
                samples.removeFirst(firstValidIndex)
            }
        } else {
            samples.removeAll(keepingCapacity: true)
        }

        if samples.count > maxBufferedSamples {
            samples.removeFirst(samples.count - maxBufferedSamples)
        }
    }

    private func computeRMS() -> Double {
        guard !samples.isEmpty else { return 0.0 }
        let sumSquares = samples.reduce(0.0) { $0 + $1.magnitudeSquared }
        let meanSquare = sumSquares / Double(samples.count)
        guard meanSquare.isFinite, meanSquare > 0 else { return 0.0 }
        return meanSquare.squareRoot()
    }

    public static func == (lhs: WristMotionRMSCalculator, rhs: WristMotionRMSCalculator) -> Bool {
        lhs.windowDurationSeconds == rhs.windowDurationSeconds &&
        lhs.gravityFilterAlpha == rhs.gravityFilterAlpha &&
        lhs.maxBufferedSamples == rhs.maxBufferedSamples &&
        lhs.samples == rhs.samples &&
        lhs.estimatedGravity?.x == rhs.estimatedGravity?.x &&
        lhs.estimatedGravity?.y == rhs.estimatedGravity?.y &&
        lhs.estimatedGravity?.z == rhs.estimatedGravity?.z
    }
}
