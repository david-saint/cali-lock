import CaliLockCore
import CaliLockStudio
import SwiftUI

/// The live skeleton: full anatomical bone chains, joint rings, measured angle arc, and a dashed
/// depth line once the rep reaches depth.
///
/// Supports both `fullFrame` (1:1 over a live camera preview) and `fitted(CGRect)` (over CALI in demo/still mode).
struct PoseSkeletonView: View {
    enum MappingMode: Equatable {
        /// Maps Vision normalized `(0...1, y up)` coordinates directly across the view bounds (Live Mirror & PiP).
        case fullFrame
        /// Fits the pose bounding box into a fractional rect inside the view (demo / still mode).
        case fitted(CGRect)
    }

    let overlay: PoseOverlayFrame
    var depthThresholdDeg: Double?
    var mapping: MappingMode = .fullFrame
    var isCompact: Bool = false

    private static let minConfidence: Double = 0.35

    private static let bones: [(BodyJointKey, BodyJointKey)] = [
        (.leftShoulder, .rightShoulder),
        (.leftHip, .rightHip),
        (.leftShoulder, .leftHip),
        (.rightShoulder, .rightHip),
        (.neck, .nose),
        (.neck, .root),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]

    private var hasFault: Bool {
        !overlay.result.activeFaults.isEmpty
    }

    private var reachedDepth: Bool {
        guard let angle = overlay.result.primaryAngleDeg, let depthThresholdDeg else { return false }
        return angle <= depthThresholdDeg
    }

    private var accentColor: Color {
        if hasFault { return StudioPalette.coral }
        if reachedDepth { return StudioPalette.volt }
        return StudioPalette.volt.opacity(0.9)
    }

    var body: some View {
        Canvas { context, size in
            let map = mapper(in: size)
            let joints = overlay.poseFrame.joints
            let boneWidth: CGFloat = isCompact ? 1.4 : 2.2

            // 1. Anatomical bone segments
            var bonePath = Path()
            for (a, b) in Self.bones {
                guard let pa = joints[a], let pb = joints[b],
                      pa.confidence >= Self.minConfidence, pb.confidence >= Self.minConfidence
                else { continue }
                bonePath.move(to: map(pa))
                bonePath.addLine(to: map(pb))
            }
            context.stroke(
                bonePath,
                with: .color(StudioPalette.bone.opacity(isCompact ? 0.68 : 0.78)),
                style: StrokeStyle(lineWidth: boneWidth, lineCap: .round, lineJoin: .round)
            )

            // 2. Joint dots
            let dotR: CGFloat = isCompact ? 2.0 : 3.5
            for (_, point) in joints where point.confidence >= Self.minConfidence {
                let pt = map(point)
                let rect = CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2)
                context.fill(Path(ellipseIn: rect), with: .color(StudioPalette.ground))
                context.stroke(Path(ellipseIn: rect), with: .color(StudioPalette.bone), lineWidth: isCompact ? 1 : 1.4)
            }

            // 3. Highlighted primary joint triplet + angle arc
            guard overlay.tripletPoints.count == 3 else { return }
            let a = map(overlay.tripletPoints[0])
            let vertex = map(overlay.tripletPoints[1])
            let c = map(overlay.tripletPoints[2])

            var rays = Path()
            rays.move(to: a)
            rays.addLine(to: vertex)
            rays.addLine(to: c)
            context.stroke(
                rays,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: isCompact ? 1.8 : 2.8, lineCap: .round, lineJoin: .round)
            )

            let arcRadius: CGFloat = isCompact ? 12 : 28
            let arc = AngleArc(a: a, vertex: vertex, c: c, radius: arcRadius).path(in: CGRect(origin: .zero, size: size))
            context.stroke(arc, with: .color(accentColor), style: StrokeStyle(lineWidth: isCompact ? 1.4 : 2.0, lineCap: .round))

            let vertexR: CGFloat = isCompact ? 3.2 : 6.0
            let vRect = CGRect(x: vertex.x - vertexR, y: vertex.y - vertexR, width: vertexR * 2, height: vertexR * 2)
            context.fill(Path(ellipseIn: vRect), with: .color(accentColor))
            context.stroke(Path(ellipseIn: vRect), with: .color(StudioPalette.ground), lineWidth: isCompact ? 1 : 1.8)

            if !isCompact, reachedDepth {
                var dashLine = Path()
                dashLine.move(to: CGPoint(x: max(12, vertex.x - 58), y: vertex.y))
                dashLine.addLine(to: CGPoint(x: min(size.width - 12, vertex.x + 70), y: vertex.y))
                context.stroke(
                    dashLine,
                    with: .color(StudioPalette.volt),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func mapper(in size: CGSize) -> (JointPoint) -> CGPoint {
        switch mapping {
        case .fullFrame:
            return { point in
                let x = min(1, max(0, point.x))
                let y = min(1, max(0, point.y))
                return CGPoint(x: x * size.width, y: (1 - y) * size.height)
            }
        case let .fitted(fitRect):
            let points = overlay.poseFrame.joints.values
            let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 1
            let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 1
            let target = CGRect(
                x: fitRect.minX * size.width,
                y: fitRect.minY * size.height,
                width: fitRect.width * size.width,
                height: fitRect.height * size.height
            )
            let spanX = max(0.01, maxX - minX), spanY = max(0.01, maxY - minY)
            let scale = min(target.width / spanX, target.height / spanY)
            let offsetX = target.midX - (minX + spanX / 2) * scale
            let baseY = target.maxY
            return { point in
                CGPoint(x: offsetX + point.x * scale, y: baseY - (point.y - minY) * scale)
            }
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
