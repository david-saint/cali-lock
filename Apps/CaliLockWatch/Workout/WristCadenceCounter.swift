import Foundation

// MARK: - Wrist Cadence Counter

/// Counts rhythmic wrist movements (march steps, arm swings, slow reps) from gravity-free user acceleration
/// so the watch can run a short circuit on its own when the Mac is out of reach.
///
/// The magnitude of each sample is smoothed with a fast exponential moving average and compared with a slow
/// one (the midline). A beat registers when the fast signal rises `riseMarginG` above the midline and clears
/// `minimumPeakG`, after having dipped below the midline since the previous beat, and no sooner than
/// `refractorySeconds` after it. A midline adapts to how hard the person swings, so gentle and vigorous
/// marching both count; the refractory gap caps the rate near 3.5 beats a second, rejecting buzzing.
public struct WristCadenceCounter: Sendable, Equatable {
    public struct Configuration: Sendable, Equatable {
        public var smoothing: Double
        public var midlineSmoothing: Double
        public var minimumPeakG: Double
        public var riseMarginG: Double
        public var refractorySeconds: TimeInterval

        public init(
            smoothing: Double = 0.35,
            midlineSmoothing: Double = 0.06,
            minimumPeakG: Double = 0.25,
            riseMarginG: Double = 0.06,
            refractorySeconds: TimeInterval = 0.28
        ) {
            self.smoothing = min(max(smoothing, 0.01), 1.0)
            self.midlineSmoothing = min(max(midlineSmoothing, 0.001), self.smoothing)
            self.minimumPeakG = max(0.01, minimumPeakG)
            self.riseMarginG = max(0.0, riseMarginG)
            self.refractorySeconds = max(0.05, refractorySeconds)
        }

        public static let `default` = Configuration()
    }

    public let configuration: Configuration
    public private(set) var count: Int = 0
    public private(set) var smoothedMagnitudeG: Double = 0.0
    public private(set) var midlineG: Double = 0.0

    private var isArmed: Bool = true
    private var lastBeatAt: TimeInterval?
    private var lastSampleAt: TimeInterval?

    public init(configuration: Configuration = .default) {
        self.configuration = configuration
    }

    /// Ingests one user-acceleration sample. Returns `true` when it completes a new beat.
    @discardableResult
    public mutating func ingest(_ vector: AccelerationVector) -> Bool {
        guard vector.x.isFinite, vector.y.isFinite, vector.z.isFinite, vector.timestamp.isFinite else {
            return false
        }
        // Out-of-order samples would let the refractory gap be bypassed; drop them.
        if let lastSampleAt, vector.timestamp < lastSampleAt { return false }
        lastSampleAt = vector.timestamp

        let magnitude = (vector.x * vector.x + vector.y * vector.y + vector.z * vector.z).squareRoot()
        let fast = configuration.smoothing
        smoothedMagnitudeG = fast * magnitude + (1.0 - fast) * smoothedMagnitudeG
        let slow = configuration.midlineSmoothing
        midlineG = slow * smoothedMagnitudeG + (1.0 - slow) * midlineG

        if smoothedMagnitudeG < midlineG {
            isArmed = true
            return false
        }
        guard isArmed,
              smoothedMagnitudeG >= configuration.minimumPeakG,
              smoothedMagnitudeG >= midlineG + configuration.riseMarginG else {
            return false
        }
        if let lastBeatAt, vector.timestamp - lastBeatAt < configuration.refractorySeconds {
            return false
        }
        isArmed = false
        lastBeatAt = vector.timestamp
        count += 1
        return true
    }

    public mutating func reset() {
        count = 0
        smoothedMagnitudeG = 0.0
        midlineG = 0.0
        isArmed = true
        lastBeatAt = nil
        lastSampleAt = nil
    }
}
