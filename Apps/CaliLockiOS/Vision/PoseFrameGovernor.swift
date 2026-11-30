import CaliLockCore
import Foundation

/// Pose inference rate: 12 FPS, stepping down to 8 FPS when the phone runs hot.
///
/// iOS-local twin of the Mac's `CameraThermalMode` (that one lives in the Mac app target, not Core).
public enum CameraThermalMode: String, Codable, Sendable, Equatable, CaseIterable {
    case nominal12FPS
    case throttled8FPS

    public var targetFPS: Double {
        switch self {
        case .nominal12FPS: 12
        case .throttled8FPS: 8
        }
    }

    public var minFrameIntervalSeconds: TimeInterval { 1 / targetFPS }

    public static func mode(for state: ProcessInfo.ThermalState) -> CameraThermalMode {
        switch state {
        case .nominal, .fair: .nominal12FPS
        case .serious, .critical: .throttled8FPS
        @unknown default: .throttled8FPS
        }
    }
}

/// Admits camera frames at the thermal mode's rate and reports the achieved rate over a rolling window.
public struct PoseFrameGovernor: Sendable, Equatable {
    private static let epsilon: TimeInterval = 1e-6

    public private(set) var thermalMode: CameraThermalMode
    public let rollingWindowSeconds: TimeInterval
    private var nextDue: TimeInterval?
    private var accepted: [TimeInterval] = []

    public init(thermalMode: CameraThermalMode = .nominal12FPS, rollingWindowSeconds: TimeInterval = 2) {
        self.thermalMode = thermalMode
        self.rollingWindowSeconds = max(0.25, rollingWindowSeconds)
    }

    public init(thermalState: ProcessInfo.ThermalState) {
        self.init(thermalMode: CameraThermalMode.mode(for: thermalState))
    }

    /// Frames per second actually admitted over the rolling window.
    public var currentFPS: Double {
        guard accepted.count >= 2, let first = accepted.first, let last = accepted.last, last > first else { return 0 }
        return Double(accepted.count - 1) / (last - first)
    }

    @discardableResult
    public mutating func updateThermalState(_ state: ProcessInfo.ThermalState) -> CameraThermalMode {
        thermalMode = CameraThermalMode.mode(for: state)
        return thermalMode
    }

    public mutating func shouldProcessFrame(at timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite else { return false }
        let interval = thermalMode.minFrameIntervalSeconds
        if let nextDue, timestamp + Self.epsilon < nextDue {
            return false
        }
        // Advance the due time by whole intervals so a 30 FPS camera yields 12 FPS on average, not 10
        // (every third frame); after a stall, restart from this frame instead of bursting to catch up.
        if let due = nextDue, timestamp - due < interval {
            nextDue = due + interval
        } else {
            nextDue = timestamp + interval
        }
        accepted.append(timestamp)
        let cutoff = timestamp - rollingWindowSeconds
        while accepted.count > 2, let oldest = accepted.first, oldest < cutoff {
            accepted.removeFirst()
        }
        return true
    }

    public mutating func reset() {
        nextDue = nil
        accepted.removeAll()
    }
}

/// One evaluated frame for the Work screen's skeleton overlay.
public struct PoseOverlayFrame: Equatable, Sendable {
    public let poseFrame: PoseFrame
    public let result: PoseFrameResult
    /// The spec's primary triplet (e.g. hip–knee–ankle), resolved to the better-seen side.
    public let tripletPoints: [JointPoint]
    public let fps: Double
    public let thermalMode: CameraThermalMode

    public init(
        poseFrame: PoseFrame,
        result: PoseFrameResult,
        tripletPoints: [JointPoint],
        fps: Double,
        thermalMode: CameraThermalMode
    ) {
        self.poseFrame = poseFrame
        self.result = result
        self.tripletPoints = tripletPoints
        self.fps = fps
        self.thermalMode = thermalMode
    }

    /// Resolves the spec's primary triplet in `frame`, preferring the side seen with more confidence.
    public static func tripletPoints(for spec: VisionPoseSpec, in frame: PoseFrame) -> [JointPoint] {
        guard spec.primaryTriplet.count == 3 else { return [] }
        func side(_ side: BodySide) -> (points: [JointPoint], confidence: Double)? {
            let points = spec.primaryTriplet.compactMap { frame.joint($0, side: side) }
            guard points.count == 3,
                  points.allSatisfy({ $0.confidence >= spec.minJointConfidence && $0.x.isFinite && $0.y.isFinite }) else {
                return nil
            }
            return (points, points.map(\.confidence).reduce(0, +) / 3)
        }
        switch spec.sideSelection {
        case .left: return side(.left)?.points ?? []
        case .right: return side(.right)?.points ?? []
        case .higherConfidence, .both, .bilateralAverage:
            switch (side(.left), side(.right)) {
            case let (l?, r?): return l.confidence >= r.confidence ? l.points : r.points
            case let (l?, nil): return l.points
            case let (nil, r?): return r.points
            case (nil, nil): return []
            }
        }
    }
}
