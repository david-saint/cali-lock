import AppKit
import AVFoundation
import CaliLockCore
import SwiftUI

// MARK: - Stage Presentation Mode

/// User-selectable center Mirror Hero Stage display mode.
public enum MirrorStageMode: String, CaseIterable, Sendable, Equatable, Hashable {
    case caliCoach
    case liveMirror

    public var displayName: String {
        switch self {
        case .caliCoach: "CALI Coach"
        case .liveMirror: "Live Mirror"
        }
    }
}

// MARK: - Live AVCaptureVideoPreviewLayer Host

/// AppKit host view backing `CameraVideoPreviewRepresentable` so the video preview layer
/// tracks layout bounds cleanly without Core Animation lag.
@MainActor
final class CameraPreviewHostView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer

    override init(frame frameRect: NSRect) {
        self.previewLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frameRect)
        wantsLayer = true
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.backgroundColor = DirectionCTheme.backgroundNSColor.cgColor
        layer = previewLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }
}

/// `NSViewRepresentable` embedding a live `AVCaptureVideoPreviewLayer` for webcam / Continuity Camera output.
public struct CameraVideoPreviewRepresentable: NSViewRepresentable {
    public let captureSession: AVCaptureSession?

    public init(captureSession: AVCaptureSession?) {
        self.captureSession = captureSession
    }

    public func makeNSView(context: Context) -> NSView {
        let hostView = CameraPreviewHostView(frame: .zero)
        hostView.previewLayer.session = captureSession
        return hostView
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let hostView = nsView as? CameraPreviewHostView else { return }
        if hostView.previewLayer.session !== captureSession {
            hostView.previewLayer.session = captureSession
        }
    }
}

// MARK: - Direction C Hero Stage: CALI 3D Demo + Live Mirror + Vector Protractor

/// Direction C — Mirror center hero stage.
/// Displays CALI's looping Blender 3D exercise demonstration seamlessly on `#0B0B0A` overlaid with
/// crisp vector biomechanical guides (dashed volt-lime depth plane, plumb alignment guide, and live
/// translucent geometric joint-angle protractor arc turning Signal Coral on form faults), with a
/// minimal `CALI Coach` / `Live Mirror` toggle for switching to full-stage webcam + skeleton view.
public struct CameraSkeletonPreviewView: View {
    public let captureSession: AVCaptureSession?
    public let overlayFrame: VisionOverlayFrame?
    public let showLivePreview: Bool
    public let showSkeletonOverlay: Bool
    public let activeCameraName: String?
    public let thermalMode: CameraThermalMode
    public let errorMessage: String?
    public let exerciseId: String?
    public let exerciseSpec: ExerciseSpec?
    public let isVictoryCelebration: Bool

    @State private var stageMode: MirrorStageMode = .caliCoach

    private static let boneConnections: [(BodyJointKey, BodyJointKey)] = [
        (.leftShoulder, .rightShoulder),
        (.leftHip, .rightHip),
        (.leftShoulder, .leftHip),
        (.rightShoulder, .rightHip),
        (.neck, .nose),
        (.neck, .root),
        (.leftShoulder, .leftElbow),
        (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow),
        (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee),
        (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee),
        (.rightKnee, .rightAnkle)
    ]

    public init(
        captureSession: AVCaptureSession?,
        overlayFrame: VisionOverlayFrame?,
        showLivePreview: Bool = true,
        showSkeletonOverlay: Bool = true,
        activeCameraName: String? = nil,
        thermalMode: CameraThermalMode = .nominal12FPS,
        errorMessage: String? = nil,
        exerciseId: String? = nil,
        exerciseSpec: ExerciseSpec? = nil,
        isVictoryCelebration: Bool = false
    ) {
        self.captureSession = captureSession
        self.overlayFrame = overlayFrame
        self.showLivePreview = showLivePreview
        self.showSkeletonOverlay = showSkeletonOverlay
        self.activeCameraName = activeCameraName
        self.thermalMode = thermalMode
        self.errorMessage = errorMessage
        self.exerciseId = exerciseId
        self.exerciseSpec = exerciseSpec
        self.isVictoryCelebration = isVictoryCelebration
    }

    public var body: some View {
        ZStack {
            DirectionCTheme.background

            if isVictoryCelebration {
                CaliMascotDemoView(exerciseId: CaliMascotAssetLocator.victoryAssetId)
                    .padding(.vertical, 8)
            } else {
                switch stageMode {
                case .caliCoach:
                    caliCoachStage
                case .liveMirror:
                    liveMirrorStage
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !isVictoryCelebration {
                StageModeTogglePill(selectedMode: $stageMode)
                    .padding(.top, 4)
                    .padding(.trailing, 4)
            }
        }
    }

    // MARK: - CALI Coach Stage (Default)

    private var caliCoachStage: some View {
        ZStack {
            CaliMascotDemoView(exerciseId: resolvedMascotId)
                .padding(.vertical, 6)

            if showSkeletonOverlay {
                DirectionCBiomechanicalOverlay(
                    exerciseSpec: exerciseSpec,
                    liveAngleDeg: overlayFrame?.primaryAngleDeg,
                    hasActiveFault: hasActiveFault
                )
                .allowsHitTesting(false)
            }

            // Subtle live webcam PiP corner whenever a real capture session is streaming.
            if showLivePreview, let captureSession {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        LiveCameraPiPView(
                            captureSession: captureSession,
                            overlayFrame: overlayFrame,
                            showSkeletonOverlay: showSkeletonOverlay,
                            connections: Self.boneConnections,
                            onTapExpand: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    stageMode = .liveMirror
                                }
                            }
                        )
                        Spacer(minLength: 0)
                    }
                }
                .padding(.leading, 8)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - Live Mirror Stage (Full Webcam + Skeleton Protractor)

    private var liveMirrorStage: some View {
        ZStack(alignment: .bottomLeading) {
            if showLivePreview, let captureSession {
                CameraVideoPreviewRepresentable(captureSession: captureSession)
                    .overlay {
                        LinearGradient(
                            colors: [
                                DirectionCTheme.background.opacity(0.45),
                                Color.clear,
                                Color.clear,
                                DirectionCTheme.background.opacity(0.65)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    }
            } else {
                LiveMirrorStandbyBackdrop(
                    showLivePreview: showLivePreview,
                    errorMessage: errorMessage,
                    hasPoseOverlay: overlayFrame != nil
                )
            }

            if showSkeletonOverlay, let overlayFrame {
                SkeletonProtractorCanvas(
                    overlayFrame: overlayFrame,
                    connections: Self.boneConnections
                )
                .allowsHitTesting(false)
            }

            HStack(alignment: .bottom) {
                LiveMirrorCameraChip(
                    cameraName: overlayFrame?.activeCameraName ?? activeCameraName,
                    currentFPS: overlayFrame?.currentFPS ?? thermalMode.targetFPS,
                    thermalMode: overlayFrame?.thermalMode ?? thermalMode,
                    isCameraActive: captureSession != nil && errorMessage == nil
                )

                Spacer(minLength: 8)

                // Compact CALI form reference corner when in Live Mirror mode.
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        stageMode = .caliCoach
                    }
                } label: {
                    CaliMascotDemoView(exerciseId: resolvedMascotId, isPlaybackEnabled: true)
                        .frame(width: 96, height: 96)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .help("Switch back to CALI Coach full stage")
            }
            .padding(12)
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
        .padding(.vertical, 10)
    }

    private var resolvedMascotId: String {
        if let exerciseId, !exerciseId.isEmpty {
            return exerciseId
        }
        return exerciseSpec?.id ?? "squat_box_t1"
    }

    private var hasActiveFault: Bool {
        !(overlayFrame?.activeFaults.isEmpty ?? true)
    }
}

// MARK: - Minimal Stage Mode Switch

private struct StageModeTogglePill: View {
    @Binding var selectedMode: MirrorStageMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MirrorStageMode.allCases, id: \.self) { mode in
                let isSelected = (mode == selectedMode)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isSelected {
                            Circle()
                                .fill(DirectionCTheme.accent)
                                .frame(width: 5, height: 5)
                        }
                        Text(mode.displayName)
                            .font(DirectionCTheme.body(11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? DirectionCTheme.bone : DirectionCTheme.tertiaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isSelected ? DirectionCTheme.controlWell : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(DirectionCTheme.background.opacity(0.84), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}

// MARK: - Direction C Vector Biomechanical Guides + Protractor Arc Overlay

/// Draws Direction C's crisp editorial biomechanical guides seamlessly over CALI:
/// floor baseline, dashed volt-lime depth/target plane (`DEPTH ✓`), dashed vertical
/// alignment plumb line (`KNEE ≤ TOE`), and live translucent geometric joint-angle
/// protractor wedge + ticked arc (turning `#FF5A36` coral on active form faults).
private struct DirectionCBiomechanicalOverlay: View {
    let exerciseSpec: ExerciseSpec?
    let liveAngleDeg: Double?
    let hasActiveFault: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 80, size.height > 80 else { return }

            let accent = hasActiveFault ? DirectionCTheme.caution : DirectionCTheme.accent
            let anchor = resolvedJointAnchor(in: size)
            let floorY = size.height * 0.785
            let guideY = anchor.y
            let plumbX = anchor.plumbX
            let leftMargin = size.width * 0.04
            let rightMargin = size.width * 0.96

            // 1. Crisp floor rule beneath CALI's feet.
            var floorPath = Path()
            floorPath.move(to: CGPoint(x: leftMargin, y: floorY))
            floorPath.addLine(to: CGPoint(x: rightMargin, y: floorY))
            context.stroke(floorPath, with: .color(DirectionCTheme.tertiaryText.opacity(0.75)), lineWidth: 1.0)

            // 2. Dashed horizontal depth / plane reference line + right-aligned mono callout.
            var depthPath = Path()
            depthPath.move(to: CGPoint(x: leftMargin, y: guideY))
            depthPath.addLine(to: CGPoint(x: rightMargin, y: guideY))
            context.stroke(
                depthPath,
                with: .color(accent.opacity(0.72)),
                style: StrokeStyle(lineWidth: 1.0, dash: [4, 5])
            )

            let depthText = Text(depthCalloutLabel)
                .font(DirectionCTheme.mono(9.5, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(accent)
            let resolvedDepth = context.resolve(depthText)
            let depthSize = resolvedDepth.measure(in: size)
            let depthAnchorPoint = CGPoint(x: rightMargin - 4, y: guideY - 10)
            let depthPillRect = CGRect(
                x: depthAnchorPoint.x - depthSize.width - 4,
                y: depthAnchorPoint.y - depthSize.height * 0.5 - 1.5,
                width: depthSize.width + 8,
                height: depthSize.height + 3
            )
            context.fill(
                Path(roundedRect: depthPillRect, cornerRadius: 3),
                with: .color(DirectionCTheme.background.opacity(0.82))
            )
            context.draw(resolvedDepth, at: depthAnchorPoint, anchor: .trailing)

            // 3. Dashed vertical plumb alignment line + mono label.
            let plumbTopY = max(size.height * 0.24, guideY - size.height * anchor.plumbTopOffsetFraction)
            var plumbPath = Path()
            plumbPath.move(to: CGPoint(x: plumbX, y: plumbTopY))
            plumbPath.addLine(to: CGPoint(x: plumbX, y: floorY))
            context.stroke(
                plumbPath,
                with: .color(DirectionCTheme.secondaryText.opacity(0.65)),
                style: StrokeStyle(lineWidth: 0.9, dash: [3, 4])
            )

            let plumbText = Text(plumbCalloutLabel)
                .font(DirectionCTheme.mono(9.0, weight: .medium))
                .tracking(1.0)
                .foregroundStyle(DirectionCTheme.secondaryText)
            let resolvedPlumb = context.resolve(plumbText)
            let plumbSize = resolvedPlumb.measure(in: size)
            let plumbAnchorPoint = CGPoint(x: plumbX + 6, y: plumbTopY + 3)
            let plumbPillRect = CGRect(
                x: plumbAnchorPoint.x - 3.5,
                y: plumbAnchorPoint.y - plumbSize.height * 0.5 - 1.5,
                width: plumbSize.width + 7,
                height: plumbSize.height + 3
            )
            context.fill(
                Path(roundedRect: plumbPillRect, cornerRadius: 3),
                with: .color(DirectionCTheme.background.opacity(0.82))
            )
            context.draw(resolvedPlumb, at: plumbAnchorPoint, anchor: .leading)

            // 4. Translucent geometric joint-angle protractor arc + precision ticks.
            let vertex = CGPoint(x: anchor.x, y: guideY)
            let radius = min(size.width, size.height) * 0.12
            let sweepDeg = resolvedSweepDegrees
            let startAngle = anchor.startAngleRad
            let sweepRad = CGFloat(sweepDeg) * (.pi / 180.0) * anchor.sweepDirection
            let endAngle = startAngle + sweepRad

            let steps = 28
            var wedgePath = Path()
            var arcPath = Path()
            wedgePath.move(to: vertex)

            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let theta = startAngle + (endAngle - startAngle) * t
                let pt = CGPoint(
                    x: vertex.x + cos(theta) * radius,
                    y: vertex.y + sin(theta) * radius
                )
                if step == 0 {
                    arcPath.move(to: pt)
                } else {
                    arcPath.addLine(to: pt)
                }
                wedgePath.addLine(to: pt)
            }
            wedgePath.closeSubpath()

            context.fill(wedgePath, with: .color(accent.opacity(0.20)))
            context.stroke(
                arcPath,
                with: .color(accent.opacity(0.95)),
                style: StrokeStyle(lineWidth: 1.7, lineCap: .round)
            )

            // Protractor graduation ticks along the outer arc.
            let tickCount = 15
            for idx in 0...tickCount {
                let t = CGFloat(idx) / CGFloat(tickCount)
                let theta = startAngle + (endAngle - startAngle) * t
                let isMajor = (idx % 3 == 0)
                let innerR = radius
                let outerR = radius + (isMajor ? 10.0 : 5.5)
                var tick = Path()
                tick.move(to: CGPoint(x: vertex.x + cos(theta) * innerR, y: vertex.y + sin(theta) * innerR))
                tick.addLine(to: CGPoint(x: vertex.x + cos(theta) * outerR, y: vertex.y + sin(theta) * outerR))
                context.stroke(tick, with: .color(accent.opacity(0.88)), lineWidth: isMajor ? 1.1 : 0.8)
            }

            // Subtle anatomical reference rays from vertex.
            let rayLength = radius * 1.48
            let rayEndA = CGPoint(x: vertex.x + cos(startAngle) * rayLength, y: vertex.y + sin(startAngle) * rayLength)
            let rayEndB = CGPoint(x: vertex.x + cos(endAngle) * rayLength, y: vertex.y + sin(endAngle) * rayLength)

            var rayPath = Path()
            rayPath.move(to: rayEndA)
            rayPath.addLine(to: vertex)
            rayPath.addLine(to: rayEndB)
            context.stroke(
                rayPath,
                with: .color(DirectionCTheme.bone.opacity(0.42)),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            )

            // Hollow secondary endpoint nodes.
            for pt in [rayEndA, rayEndB] {
                let dotRect = CGRect(x: pt.x - 3.0, y: pt.y - 3.0, width: 6.0, height: 6.0)
                context.fill(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.background))
                context.stroke(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.bone.opacity(0.75)), lineWidth: 1.1)
            }

            // Key active joint vertex dot.
            let keyRect = CGRect(x: vertex.x - 4.8, y: vertex.y - 4.8, width: 9.6, height: 9.6)
            context.fill(Path(ellipseIn: keyRect), with: .color(accent))
            context.stroke(Path(ellipseIn: keyRect), with: .color(DirectionCTheme.background), lineWidth: 1.8)
        }
    }

    private struct JointGuideAnchor {
        let x: CGFloat
        let y: CGFloat
        let plumbX: CGFloat
        let plumbTopOffsetFraction: CGFloat
        let startAngleRad: CGFloat
        let sweepDirection: CGFloat
    }

    private func resolvedJointAnchor(in size: CGSize) -> JointGuideAnchor {
        let triplet = exerciseSpec?.visionSpec.primaryTriplet ?? []
        let vertexJoint = triplet.count >= 2 ? triplet[1] : .knee
        switch vertexJoint {
        case .shoulder:
            return JointGuideAnchor(
                x: size.width * 0.565,
                y: size.height * 0.455,
                plumbX: size.width * 0.69,
                plumbTopOffsetFraction: 0.115,
                startAngleRad: CGFloat.pi * 0.5,
                sweepDirection: -1.0
            )
        case .elbow:
            return JointGuideAnchor(
                x: size.width * 0.555,
                y: size.height * 0.505,
                plumbX: size.width * 0.68,
                plumbTopOffsetFraction: 0.115,
                startAngleRad: CGFloat.pi * 0.5,
                sweepDirection: 1.0
            )
        case .hip:
            return JointGuideAnchor(
                x: size.width * 0.525,
                y: size.height * 0.575,
                plumbX: size.width * 0.67,
                plumbTopOffsetFraction: 0.11,
                startAngleRad: CGFloat.pi * 0.5,
                sweepDirection: 1.0
            )
        default: // .knee and fallback
            return JointGuideAnchor(
                x: size.width * 0.565,
                y: size.height * 0.625,
                plumbX: size.width * 0.67,
                plumbTopOffsetFraction: 0.085,
                startAngleRad: CGFloat.pi * 0.5,
                sweepDirection: 1.0
            )
        }
    }

    private var resolvedSweepDegrees: Double {
        if let liveAngleDeg, liveAngleDeg.isFinite {
            return min(155.0, max(40.0, liveAngleDeg))
        }
        if let spec = exerciseSpec?.visionSpec {
            switch spec.trackingMode {
            case .isotonicRep:
                return min(145.0, max(55.0, spec.downThresholdDeg ?? 92.0))
            case .isometricHold:
                let mid = ((spec.holdMinValidDeg ?? 160.0) + (spec.holdMaxValidDeg ?? 180.0)) * 0.5
                return min(150.0, max(60.0, mid))
            case .rhythmicCadence:
                return 95.0
            }
        }
        return 92.0
    }

    private var depthCalloutLabel: String {
        if hasActiveFault {
            return "FORM CHECK"
        }
        guard let spec = exerciseSpec else { return "DEPTH ✓" }
        switch spec.visionSpec.trackingMode {
        case .isometricHold:
            return "ALIGNED ✓"
        case .rhythmicCadence:
            return "CADENCE ✓"
        case .isotonicRep:
            switch spec.pattern {
            case .squat, .hinge: return "DEPTH ✓"
            case .push: return "90° LOCK ✓"
            case .pull: return "RANGE ✓"
            case .core: return "CONTROL ✓"
            case .cardioMobility: return "RHYTHM ✓"
            }
        }
    }

    private var plumbCalloutLabel: String {
        guard let pattern = exerciseSpec?.pattern else { return "KNEE ≤ TOE" }
        switch pattern {
        case .squat: return "KNEE ≤ TOE"
        case .push: return "ELBOWS 45°"
        case .pull: return "SHOULDERS DOWN"
        case .hinge: return "FLAT BACK"
        case .core: return "NEUTRAL SPINE"
        case .cardioMobility: return "QUIET FEET"
        }
    }
}

// MARK: - Live Camera PiP Corner (When Webcam Active in CALI Coach Mode)

private struct LiveCameraPiPView: View {
    let captureSession: AVCaptureSession
    let overlayFrame: VisionOverlayFrame?
    let showSkeletonOverlay: Bool
    let connections: [(BodyJointKey, BodyJointKey)]
    let onTapExpand: () -> Void

    var body: some View {
        Button(action: onTapExpand) {
            ZStack(alignment: .topLeading) {
                CameraVideoPreviewRepresentable(captureSession: captureSession)

                if showSkeletonOverlay, let overlayFrame {
                    SkeletonProtractorCanvas(
                        overlayFrame: overlayFrame,
                        connections: connections,
                        isCompactPiP: true
                    )
                    .allowsHitTesting(false)
                }

                HStack(spacing: 4) {
                    Circle()
                        .fill(DirectionCTheme.accent)
                        .frame(width: 5, height: 5)
                    Text("LIVE")
                        .font(DirectionCTheme.mono(8.5, weight: .bold))
                        .foregroundStyle(DirectionCTheme.bone)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(DirectionCTheme.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                .padding(6)
            }
            .frame(width: 136, height: 86)
            .clipShape(.rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(DirectionCTheme.controlBorder, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .help("Expand Live Mirror camera view")
    }
}

// MARK: - Live Mirror Standby & Full Skeleton Protractor Canvas

private struct LiveMirrorStandbyBackdrop: View {
    let showLivePreview: Bool
    let errorMessage: String?
    let hasPoseOverlay: Bool

    var body: some View {
        ZStack {
            DirectionCTheme.elevatedSurface

            Canvas { context, size in
                let guideColor = DirectionCTheme.bone.opacity(0.06)
                var vertical = Path()
                vertical.move(to: CGPoint(x: size.width * 0.5, y: 24))
                vertical.addLine(to: CGPoint(x: size.width * 0.5, y: size.height - 24))
                context.stroke(vertical, with: .color(guideColor), lineWidth: 1)

                var horizontal = Path()
                horizontal.move(to: CGPoint(x: 24, y: size.height * 0.5))
                horizontal.addLine(to: CGPoint(x: size.width - 24, y: size.height * 0.5))
                context.stroke(horizontal, with: .color(guideColor), lineWidth: 1)
            }

            if !hasPoseOverlay {
                VStack(spacing: 10) {
                    Image(systemName: iconName)
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(errorMessage == nil ? DirectionCTheme.secondaryText : DirectionCTheme.caution)

                    Text(headlineText.uppercased())
                        .font(DirectionCTheme.displayBold(20))
                        .tracking(1.0)
                        .foregroundStyle(DirectionCTheme.bone)

                    Text(detailText)
                        .font(DirectionCTheme.body(12.5))
                        .foregroundStyle(DirectionCTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
                .padding(24)
            }
        }
    }

    private var iconName: String {
        if errorMessage != nil { return "video.slash" }
        return showLivePreview ? "figure.stand" : "eye.slash"
    }

    private var headlineText: String {
        if errorMessage != nil { return "Camera Unavailable" }
        return showLivePreview ? "Preparing On-Device Vision" : "Live Video Hidden"
    }

    private var detailText: String {
        if let errorMessage { return errorMessage }
        return showLivePreview
            ? "Position yourself in frame. Processing runs locally at 12 FPS."
            : "Skeleton tracking and Apple Watch verification continue privately."
    }
}

private struct SkeletonProtractorCanvas: View {
    let overlayFrame: VisionOverlayFrame
    let connections: [(BodyJointKey, BodyJointKey)]
    var isCompactPiP: Bool = false

    private static let minVisibleConfidence: Double = 0.35

    var body: some View {
        Canvas { context, size in
            let joints = overlayFrame.poseFrame.joints

            // 1. Crisp Direction C anatomical bone segments (`#F2F0EA`).
            for (startKey, endKey) in connections {
                guard let start = joints[startKey],
                      let end = joints[endKey],
                      start.confidence >= Self.minVisibleConfidence,
                      end.confidence >= Self.minVisibleConfidence
                else {
                    continue
                }

                let p1 = canvasPoint(for: start, in: size)
                let p2 = canvasPoint(for: end, in: size)

                var segment = Path()
                segment.move(to: p1)
                segment.addLine(to: p2)
                context.stroke(
                    segment,
                    with: .color(DirectionCTheme.bone.opacity(isCompactPiP ? 0.65 : 0.78)),
                    style: StrokeStyle(lineWidth: isCompactPiP ? 1.1 : 1.5, lineCap: .round)
                )
            }

            // 2. Hollow joint anchor rings (`#0B0B0A` fill + `#F2F0EA` stroke).
            let dotRadius: CGFloat = isCompactPiP ? 1.8 : 2.8
            for (_, point) in joints where point.confidence >= Self.minVisibleConfidence {
                let pt = canvasPoint(for: point, in: size)
                let dotRect = CGRect(
                    x: pt.x - dotRadius,
                    y: pt.y - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                )
                context.fill(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.background))
                context.stroke(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.bone), lineWidth: 1.1)
            }

            // 3. Geometric joint-angle arc protractor for the primary triplet.
            let triplet = overlayFrame.primaryTripletPoints
            guard triplet.count == 3 else { return }

            let ptA = canvasPoint(for: triplet[0], in: size)
            let ptB = canvasPoint(for: triplet[1], in: size)
            let ptC = canvasPoint(for: triplet[2], in: size)

            let accentColor = overlayFrame.activeFaults.isEmpty
                ? DirectionCTheme.accent
                : DirectionCTheme.caution

            var rays = Path()
            rays.move(to: ptA)
            rays.addLine(to: ptB)
            rays.addLine(to: ptC)
            context.stroke(
                rays,
                with: .color(accentColor.opacity(0.9)),
                style: StrokeStyle(lineWidth: isCompactPiP ? 1.5 : 2.0, lineCap: .round, lineJoin: .round)
            )

            let angleA = atan2(ptA.y - ptB.y, ptA.x - ptB.x)
            let angleC = atan2(ptC.y - ptB.y, ptC.x - ptB.x)
            var delta = angleC - angleA
            while delta <= -.pi { delta += 2 * .pi }
            while delta > .pi { delta -= 2 * .pi }

            let arcRadius: CGFloat = isCompactPiP ? 14.0 : 38.0
            let steps = 24

            var arcPath = Path()
            var wedgePath = Path()
            wedgePath.move(to: ptB)

            for step in 0...steps {
                let fraction = CGFloat(step) / CGFloat(steps)
                let theta = angleA + delta * fraction
                let point = CGPoint(
                    x: ptB.x + cos(theta) * arcRadius,
                    y: ptB.y + sin(theta) * arcRadius
                )
                if step == 0 {
                    arcPath.move(to: point)
                } else {
                    arcPath.addLine(to: point)
                }
                wedgePath.addLine(to: point)
            }
            wedgePath.closeSubpath()

            context.fill(wedgePath, with: .color(accentColor.opacity(0.22)))
            context.stroke(
                arcPath,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: isCompactPiP ? 1.2 : 1.7, lineCap: .round)
            )

            if !isCompactPiP {
                let ticks = 12
                for idx in 0...ticks {
                    let frac = CGFloat(idx) / CGFloat(ticks)
                    let theta = angleA + delta * frac
                    let outer = arcRadius + (idx % 3 == 0 ? 8.0 : 4.5)
                    var tick = Path()
                    tick.move(to: CGPoint(x: ptB.x + cos(theta) * arcRadius, y: ptB.y + sin(theta) * arcRadius))
                    tick.addLine(to: CGPoint(x: ptB.x + cos(theta) * outer, y: ptB.y + sin(theta) * outer))
                    context.stroke(tick, with: .color(accentColor.opacity(0.85)), lineWidth: 0.9)
                }
            }

            let vertexR: CGFloat = isCompactPiP ? 3.0 : 4.5
            let vertexRing = CGRect(x: ptB.x - vertexR, y: ptB.y - vertexR, width: vertexR * 2, height: vertexR * 2)
            context.fill(Path(ellipseIn: vertexRing), with: .color(accentColor))
            context.stroke(Path(ellipseIn: vertexRing), with: .color(DirectionCTheme.background), lineWidth: 1.6)

            guard !isCompactPiP else { return }

            let displayDegrees: Double
            if let measured = overlayFrame.primaryAngleDeg, measured.isFinite {
                displayDegrees = measured
            } else {
                displayDegrees = abs(Double(delta)) * (180.0 / .pi)
            }

            let bisector = angleA + delta * 0.5
            let labelDistance: CGFloat = arcRadius + 24.0
            let rawLabelCenter = CGPoint(
                x: ptB.x + cos(bisector) * labelDistance,
                y: ptB.y + sin(bisector) * labelDistance
            )
            let clampedCenter = CGPoint(
                x: min(max(rawLabelCenter.x, 30), max(30, size.width - 30)),
                y: min(max(rawLabelCenter.y, 18), max(18, size.height - 18))
            )

            let degreeText = Text("\(Int(displayDegrees.rounded()))°")
                .font(DirectionCTheme.mono(12, weight: .semibold))
                .foregroundStyle(accentColor)

            let resolved = context.resolve(degreeText)
            let textSize = resolved.measure(in: size)
            let pillRect = CGRect(
                x: clampedCenter.x - textSize.width * 0.5 - 6,
                y: clampedCenter.y - textSize.height * 0.5 - 3,
                width: textSize.width + 12,
                height: textSize.height + 6
            )
            let backdrop = Path(roundedRect: pillRect, cornerRadius: 4)
            context.fill(backdrop, with: .color(DirectionCTheme.background.opacity(0.86)))
            context.stroke(backdrop, with: .color(accentColor.opacity(0.5)), lineWidth: 0.8)
            context.draw(resolved, at: clampedCenter, anchor: .center)
        }
    }

    private func canvasPoint(for joint: JointPoint, in size: CGSize) -> CGPoint {
        let clampedX = min(1.0, max(0.0, joint.x))
        let clampedY = min(1.0, max(0.0, joint.y))
        return CGPoint(
            x: CGFloat(clampedX) * size.width,
            y: CGFloat(1.0 - clampedY) * size.height
        )
    }
}

private struct LiveMirrorCameraChip: View {
    let cameraName: String?
    let currentFPS: Double
    let thermalMode: CameraThermalMode
    let isCameraActive: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isCameraActive ? DirectionCTheme.accent : DirectionCTheme.tertiaryText)
                .frame(width: 6, height: 6)

            Text(cameraName ?? (isCameraActive ? "On-Device Camera" : "Camera Standby"))
                .font(DirectionCTheme.body(11.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.bone.opacity(0.9))
                .lineLimit(1)

            Text("·")
                .foregroundStyle(DirectionCTheme.tertiaryText)

            Text("\(Int(currentFPS.rounded())) FPS")
                .font(DirectionCTheme.mono(11, weight: .medium))
                .foregroundStyle(
                    thermalMode == .throttled8FPS
                        ? DirectionCTheme.caution
                        : DirectionCTheme.secondaryText
                )

            if thermalMode == .throttled8FPS {
                Text("THERMAL")
                    .font(DirectionCTheme.mono(9.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.caution)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DirectionCTheme.background.opacity(0.82), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}
