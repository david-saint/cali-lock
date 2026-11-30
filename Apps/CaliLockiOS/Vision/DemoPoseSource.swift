import CaliLockCore
import Foundation

/// Synthetic side-view poses for the simulator, previews and tests (the simulator has no camera).
///
/// Coordinates follow Vision: normalised, origin bottom-left, y up. The figure faces right.
public enum DemoPoseSource {
    /// Standing knee angle and the depth the demo squat reaches.
    public static let standingKneeDeg: Double = 172
    public static let depthKneeDeg: Double = 80
    public static let cycleSeconds: TimeInterval = 3.2

    /// Knee angle at time `t` of a smooth squat cycle (down, pause, up, pause).
    public static func kneeAngle(at t: TimeInterval, period: TimeInterval = cycleSeconds) -> Double {
        guard t.isFinite, period > 0 else { return standingKneeDeg }
        let phase = t.truncatingRemainder(dividingBy: period) / period
        let depth = (1 - cos(phase * 2 * .pi)) / 2
        return standingKneeDeg - (standingKneeDeg - depthKneeDeg) * depth
    }

    /// A squat frame at time `t` of the cycle.
    public static func frame(at t: TimeInterval, period: TimeInterval = cycleSeconds) -> PoseFrame {
        squatFrame(kneeAngleDeg: kneeAngle(at: t, period: period), timestamp: t)
    }

    /// A full side-view skeleton whose hip–knee–ankle angle is `kneeAngleDeg`.
    public static func squatFrame(kneeAngleDeg: Double, timestamp: TimeInterval, confidence: Double = 0.92) -> PoseFrame {
        let bend = max(0, min(110, 180 - kneeAngleDeg))
        let shinLean = bend * 0.28 * .pi / 180
        let thighBack = (bend - bend * 0.28) * .pi / 180
        let torsoLean = bend * 0.42 * .pi / 180
        let shin = 0.21, thigh = 0.21, torso = 0.27

        let ankle = (x: 0.50, y: 0.10)
        let knee = (x: ankle.x + shin * sin(shinLean), y: ankle.y + shin * cos(shinLean))
        let hip = (x: knee.x - thigh * sin(thighBack), y: knee.y + thigh * cos(thighBack))
        let shoulder = (x: hip.x + torso * sin(torsoLean), y: hip.y + torso * cos(torsoLean))
        let neck = (x: shoulder.x + 0.012, y: shoulder.y + 0.035)
        let nose = (x: neck.x + 0.04, y: neck.y + 0.06)
        // Arms reach forward for balance as the hips sink.
        let reach = bend / 110
        let elbow = (x: shoulder.x + 0.08 + 0.06 * reach, y: shoulder.y - 0.10 + 0.08 * reach)
        let wrist = (x: elbow.x + 0.07 + 0.07 * reach, y: elbow.y - 0.06 + 0.07 * reach)

        func point(_ p: (x: Double, y: Double), _ dx: Double = 0) -> JointPoint {
            JointPoint(x: p.x + dx, y: p.y, z: nil, confidence: confidence)
        }
        // The far side sits a hair behind and is seen slightly less well.
        func far(_ p: (x: Double, y: Double)) -> JointPoint {
            JointPoint(x: p.x - 0.01, y: p.y, z: nil, confidence: confidence - 0.08)
        }

        let joints: [BodyJointKey: JointPoint] = [
            .nose: point(nose),
            .neck: point(neck),
            .root: point(hip),
            .rightShoulder: point(shoulder), .leftShoulder: far(shoulder),
            .rightElbow: point(elbow), .leftElbow: far(elbow),
            .rightWrist: point(wrist), .leftWrist: far(wrist),
            .rightHip: point(hip), .leftHip: far(hip),
            .rightKnee: point(knee), .leftKnee: far(knee),
            .rightAnkle: point(ankle), .leftAnkle: far(ankle)
        ]
        return PoseFrame(timestamp: timestamp, joints: joints)
    }
}
