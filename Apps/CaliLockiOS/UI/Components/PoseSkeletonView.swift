import CaliLockCore
import CaliLockStudio
import SwiftUI

/// The live skeleton: Volt bones, bone joint dots, the measured joint ringed with its angle arc, and a dashed
/// depth line once the rep reaches depth.
///
/// Pose coordinates are Vision's (normalised, y up). The skeleton is fitted into `fitRect` (a fraction of the
/// view) so it sits over CALI in demo mode and over the user in camera mode.
struct PoseSkeletonView: View {
    let overlay: PoseOverlayFrame
    var depthThresholdDeg: Double?
    /// Target area for the pose's bounding box, as fractions of the view.
    var fitRect = CGRect(x: 0.30, y: 0.20, width: 0.42, height: 0.66)

    private static let bones: [(BodyJointKey, BodyJointKey)] = [
        (.neck, .rightShoulder), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.rightShoulder, .rightHip), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
        (.neck, .nose)
    ]

    var body: some View {
        GeometryReader { proxy in
            let map = mapper(in: proxy.size)
            let joints = overlay.poseFrame.joints
            ZStack {
                Path { path in
                    for (a, b) in Self.bones {
                        guard let pa = joints[a], let pb = joints[b] else { continue }
                        path.move(to: map(pa))
                        path.addLine(to: map(pb))
                    }
                }
                .stroke(StudioPalette.volt, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                ForEach(Array(joints.keys.filter { $0.rawValue.hasPrefix("right") || $0 == .nose }), id: \.self) { key in
                    if let point = joints[key] {
                        Circle()
                            .fill(StudioPalette.bone)
                            .frame(width: 10, height: 10)
                            .position(map(point))
                    }
                }

                if overlay.tripletPoints.count == 3 {
                    let a = map(overlay.tripletPoints[0])
                    let vertex = map(overlay.tripletPoints[1])
                    let c = map(overlay.tripletPoints[2])
                    AngleArc(a: a, vertex: vertex, c: c, radius: 26)
                        .stroke(StudioPalette.volt.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    Circle()
                        .fill(StudioPalette.volt)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(StudioPalette.ground, lineWidth: 2))
                        .position(vertex)

                    if reachedDepth {
                        Path { path in
                            path.move(to: CGPoint(x: vertex.x - 70, y: vertex.y))
                            path.addLine(to: CGPoint(x: vertex.x + 90, y: vertex.y))
                        }
                        .stroke(StudioPalette.volt, style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                        Text("Depth ✓")
                            .studioLabel(10, color: StudioPalette.volt)
                            .position(x: vertex.x + 124, y: vertex.y)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var reachedDepth: Bool {
        guard let angle = overlay.result.primaryAngleDeg, let depthThresholdDeg else { return false }
        return angle <= depthThresholdDeg
    }

    /// Fits the pose's bounding box into `fitRect`, preserving aspect ratio.
    private func mapper(in size: CGSize) -> (JointPoint) -> CGPoint {
        let points = overlay.poseFrame.joints.values
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 1
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 1
        let target = CGRect(x: fitRect.minX * size.width, y: fitRect.minY * size.height,
                            width: fitRect.width * size.width, height: fitRect.height * size.height)
        let spanX = max(0.01, maxX - minX), spanY = max(0.01, maxY - minY)
        let scale = min(target.width / spanX, target.height / spanY)
        let offsetX = target.midX - (minX + spanX / 2) * scale
        let baseY = target.maxY
        return { point in
            CGPoint(x: offsetX + point.x * scale, y: baseY - (point.y - minY) * scale)
        }
    }
}

/// The arc between two bones at a joint.
struct AngleArc: Shape {
    var a: CGPoint
    var vertex: CGPoint
    var c: CGPoint
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let start = atan2(a.y - vertex.y, a.x - vertex.x)
        let end = atan2(c.y - vertex.y, c.x - vertex.x)
        var delta = end - start
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        var path = Path()
        path.addArc(center: vertex, radius: radius, startAngle: .radians(start), endAngle: .radians(start + delta), clockwise: delta < 0)
        return path
    }
}
