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
        previewLayer.backgroundColor = DirectionCTheme.groundNSColor.cgColor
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

// MARK: - Studio Black Hero Stage: CALI 3D Demo + Live Mirror + Vector Protractor

/// The lock screen's centre stage. CALI's alpha clip stands directly in the studio light (no background of its own),
/// with a breathing ring and cue while resting, a small live camera view when a capture session runs, and a
/// `CALI Coach` / `Live Mirror` toggle for the full-stage webcam view. `showSkeletonOverlay` draws the user's real
/// skeleton and protractor (Live Mirror and the PiP), never guides on CALI: they cannot follow the looping clip's joints.
///
/// CALI is only ever resized by layout and dimmed by its own brightness input: no scale, rotation, blur, mask,
/// non-rect clip, drawing group or compositing group is applied to it or its ancestors.
public struct CameraSkeletonPreviewView: View {
    public let captureSession: AVCaptureSession?
    public let overlayFrame: VisionOverlayFrame?
    public let showLivePreview: Bool
    public let showSkeletonOverlay: Bool
    public let activeCameraName: String?
    public let thermalMode: CameraThermalMode
    public let errorMessage: String?
    public let isCameraDisabled: Bool
    public let exerciseId: String?
    public let exerciseSpec: ExerciseSpec?
    /// Rest phase: CALI dims under the Ember light and the breathing ring paces 4 s in / 6 s out.
    public let isResting: Bool
    /// The latched fault the cue and edge glow show (`presentedFormFault`); nil falls back to the frame's raw faults.
    public let isFormFaultPresented: Bool?
    /// False parks CALI on its poster and releases the player (the hidden stage during the celebration).
    public let isMascotPlaybackEnabled: Bool
    /// Optional per-session camera toggle wired from the lock overlay.
    public let onToggleCamera: (() -> Void)?

    @State private var stageMode: MirrorStageMode = .caliCoach
    @Environment(\.studioMotionPolicy) private var motionPolicy
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.lockPhaseTint) private var tint
    @Environment(\.lockLayoutScale) private var layoutScale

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
        isCameraDisabled: Bool = false,
        exerciseId: String? = nil,
        exerciseSpec: ExerciseSpec? = nil,
        isResting: Bool = false,
        isFormFaultPresented: Bool? = nil,
        isMascotPlaybackEnabled: Bool = true,
        onToggleCamera: (() -> Void)? = nil
    ) {
        self.captureSession = captureSession
        self.overlayFrame = overlayFrame
        self.showLivePreview = showLivePreview
        self.showSkeletonOverlay = showSkeletonOverlay
        self.activeCameraName = activeCameraName
        self.thermalMode = thermalMode
        self.errorMessage = errorMessage
        self.isCameraDisabled = isCameraDisabled
        self.exerciseId = exerciseId
        self.exerciseSpec = exerciseSpec
        self.isResting = isResting
        self.isFormFaultPresented = isFormFaultPresented
        self.isMascotPlaybackEnabled = isMascotPlaybackEnabled
        self.onToggleCamera = onToggleCamera
    }

    public var body: some View {
        let motion = motionPolicy.resolved(systemReduceMotion: systemReduceMotion)
        ZStack {
            Color.clear

            switch stageMode {
            case .caliCoach:
                caliCoachStage(motion: motion)
            case .liveMirror:
                liveMirrorStage
            }
        }
        .overlay(alignment: .topTrailing) {
            // The 30 pt pill centres on the eyebrow row (8 pt below the content row, which sits the k-scaled
            // stageOverlapTop below the stage top), 24 pt clear of the form column the stage runs under.
            HStack(spacing: 8) {
                if let onToggleCamera, errorMessage == nil || isCameraDisabled {
                    StageCameraTogglePill(
                        isCameraDisabled: isCameraDisabled,
                        onToggle: onToggleCamera
                    )
                }
                StageModeTogglePill(selectedMode: $stageMode, motion: motion)
            }
            .padding(.top, pillTop)
            .padding(.trailing, LockStageLayout.stageOverlapTrailing * layoutScale + 24)
        }
        .onChange(of: isCameraDisabled) { _, disabled in
            if disabled && stageMode == .liveMirror {
                withAnimation(motion.animates ? .easeInOut(duration: 0.2) : nil) {
                    stageMode = .caliCoach
                }
            }
        }
    }

    private var pillTop: CGFloat { LockStageLayout.stageOverlapTop * layoutScale + 8 - 15 }

    // MARK: - CALI Coach Stage (Default)

    private func caliCoachStage(motion: ResolvedStudioMotion) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            // CALI's ink stays 8 pt under the 30 pt mode pill (a short stage, e.g. drawer open, would lift it behind).
            let figure = LockStageFigure.frame(in: size, ceiling: pillTop + 30 + 8, exerciseId: resolvedMascotId)
            // The ring centres on the clip's ink, which sits off its square's centre.
            let ringX = figure.minX + CaliMascotAssetLocator.inkCentreFraction(for: resolvedMascotId) * figure.width

            ZStack(alignment: .topLeading) {
                if isResting {
                    LockBreathingLayer(
                        ringCenter: CGPoint(x: ringX, y: figure.midY + size.height * 0.02),
                        cueCenterY: size.height - 22,
                        motion: motion,
                        tint: tint
                    )
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                ZStack {
                    CaliMascotDemoView(
                        exerciseId: resolvedMascotId,
                        isPlaybackEnabled: isMascotPlaybackEnabled,
                        figureBrightness: isResting ? DirectionCTheme.StudioLight.restFigureBrightness : 1
                    )
                    .id(resolvedMascotId)
                    .transition(mascotTransition(motion))
                }
                .animation(
                    motion.animates ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.9) : nil,
                    value: resolvedMascotId
                )
                .frame(width: figure.width, height: figure.height)
                .position(x: figure.midX, y: figure.midY)
                .animation(motion.animates ? DirectionCTheme.Motion.lightCrossfade : nil, value: isResting)
                .allowsHitTesting(false)

                // Small live camera view whenever a real capture session is streaming.
                if showLivePreview, let captureSession {
                    LiveCameraPiPView(
                        captureSession: captureSession,
                        overlayFrame: overlayFrame,
                        showSkeletonOverlay: showSkeletonOverlay,
                        connections: Self.boneConnections,
                        protractorAccent: protractorAccent(fault: hasRawFault),
                        tint: tint,
                        onTapExpand: {
                            withAnimation(motion.animates ? .easeInOut(duration: 0.2) : nil) {
                                stageMode = .liveMirror
                            }
                        }
                    )
                    .opacity(isResting ? 0.35 : 1)
                    .padding(.top, 44)
                    .padding(.trailing, 6)
                    .frame(width: size.width, height: size.height, alignment: .topTrailing)
                    .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .animation(motion.animates ? .easeInOut(duration: 0.8) : nil, value: isResting)
            .animation(motion.animates ? .easeInOut(duration: 0.4) : nil, value: captureSession != nil)
        }
    }

    /// The outgoing clip fades on its poster: it releases its player as it leaves, so a station change never runs two.
    private func mascotTransition(_ motion: ResolvedStudioMotion) -> AnyTransition {
        guard motion.animates else { return .identity }
        let leaving = AnyTransition.modifier(active: LockMascotLeaving(isLeaving: true), identity: LockMascotLeaving(isLeaving: false))
        guard motion.allowsMovement else { return .asymmetric(insertion: .opacity, removal: .opacity.combined(with: leaving)) }
        return .asymmetric(
            insertion: .opacity.combined(
                with: .modifier(active: LockLayoutScale(fraction: 0.97), identity: LockLayoutScale(fraction: 1))
            ),
            removal: .opacity.combined(with: leaving).combined(
                with: .modifier(active: LockLayoutScale(fraction: 0.965), identity: LockLayoutScale(fraction: 1))
            )
        )
    }

    // MARK: - Live Mirror Stage (Full Webcam + Skeleton Protractor)

    private var liveMirrorStage: some View {
        ZStack(alignment: .bottomLeading) {
            if showLivePreview, let captureSession {
                CameraVideoPreviewRepresentable(captureSession: captureSession)
                    .overlay {
                        LinearGradient(
                            colors: [
                                DirectionCTheme.ground.opacity(0.45),
                                Color.clear,
                                Color.clear,
                                DirectionCTheme.ground.opacity(0.65)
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
                    isCameraDisabled: isCameraDisabled,
                    hasPoseOverlay: overlayFrame != nil
                )
            }

            if showSkeletonOverlay, let overlayFrame {
                SkeletonProtractorCanvas(
                    overlayFrame: overlayFrame,
                    connections: Self.boneConnections,
                    accentColor: protractorAccent(fault: hasActiveFault)
                )
                .allowsHitTesting(false)
            }

            HStack(alignment: .bottom) {
                HStack(spacing: 8) {
                    LiveMirrorCameraChip(
                        cameraName: overlayFrame?.activeCameraName ?? activeCameraName,
                        currentFPS: overlayFrame?.currentFPS ?? thermalMode.targetFPS,
                        thermalMode: overlayFrame?.thermalMode ?? thermalMode,
                        isCameraActive: captureSession != nil && errorMessage == nil && !isCameraDisabled
                    )

                    if let onToggleCamera, errorMessage == nil || isCameraDisabled {
                        StageCameraTogglePill(
                            isCameraDisabled: isCameraDisabled,
                            onToggle: onToggleCamera
                        )
                    }
                }

                Spacer(minLength: 8)

                // Compact CALI form reference corner when in Live Mirror mode.
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        stageMode = .caliCoach
                    }
                } label: {
                    CaliMascotDemoView(exerciseId: resolvedMascotId, isPlaybackEnabled: isMascotPlaybackEnabled)
                        .frame(width: 96, height: 96)
                        .background(DirectionCTheme.ground)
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

    private var hasRawFault: Bool {
        !(overlayFrame?.activeFaults.isEmpty ?? true)
    }

    /// The stage follows the latched fault when given; the PiP keeps the camera's raw per-frame faults.
    private var hasActiveFault: Bool {
        isFormFaultPresented ?? hasRawFault
    }

    /// The real-skeleton protractor's colour: coral on a fault, volt only for a reading inside the target, bone
    /// otherwise, so the stage never shows a pass the form column does not.
    private func protractorAccent(fault: Bool) -> Color {
        if fault { return DirectionCTheme.coral }
        guard let angle = overlayFrame?.primaryAngleDeg.flatMap({ $0.isFinite ? $0 : nil }) else { return DirectionCTheme.bone }
        let spec = exerciseSpec?.visionSpec
        let inTarget = spec?.trackingMode == .rhythmicCadence
            ? PoseAngleEvaluator.isCadenceInTarget(overlayFrame?.poseResult.cadenceCyclesPerMinute, spec: spec)
            : JointAngleTargetRange.from(spec: spec).isAngleInTarget(angle)
        return inTarget ? DirectionCTheme.volt : DirectionCTheme.bone
    }
}

// MARK: - Stage figure geometry

/// Where CALI's square sits inside the stage: side `min(w, h − 12)` centred (the light rig's `stageSquare`), lifted
/// by `LockStageLayout.figureLiftFraction` so the posters' soles land on the floor line. If the clip's top ink
/// would rise above `ceiling`, the square shrinks about that sole line, so the floor light stays under the feet.
enum LockStageFigure {
    static func frame(in size: CGSize, ceiling: CGFloat, exerciseId: String) -> CGRect {
        let square = StudioLightGeometry.stageSquare(in: CGRect(origin: .zero, size: size))
        let lifted = square.offsetBy(dx: 0, dy: -square.height * LockStageLayout.figureLiftFraction)
        let ground = CaliMascotAssetLocator.groundLineFraction(for: exerciseId)
        let inkHeight = ground - CaliMascotAssetLocator.topInkFraction(for: exerciseId)
        guard inkHeight > 0 else { return lifted }
        let soles = lifted.minY + ground * lifted.height
        let side = max(0, (soles - ceiling) / inkHeight)
        guard side < lifted.height else { return lifted }
        return CGRect(x: lifted.midX - side / 2, y: soles - ground * side, width: side, height: side)
    }
}

/// Turns video playback off for the clip a transition is removing.
private struct LockMascotLeaving: ViewModifier {
    let isLeaving: Bool

    func body(content: Content) -> some View {
        content.transformEnvironment(\.caliMascotVideoPlaybackEnabled) { if isLeaving { $0 = false } }
    }
}

// MARK: - Breathing ring + cue (rest)

/// The rest breathing ring (4 s in, 6 s out) and its Seravek cue. A sibling of CALI, never an ancestor; the
/// drawing group and scale apply to the ring only. Reduced motion breathes by opacity; frozen shows "Breathe in".
private struct LockBreathingLayer: View {
    let ringCenter: CGPoint
    let cueCenterY: CGFloat
    let motion: ResolvedStudioMotion
    let tint: Color

    enum Breath: CaseIterable {
        case exhaled
        case inhaled
    }

    var body: some View {
        if motion.animates {
            PhaseAnimator(Breath.allCases) { phase in
                content(phase)
            } animation: { phase in
                phase == .inhaled
                    ? .easeInOut(duration: DirectionCTheme.Motion.breathInSeconds)
                    : .easeInOut(duration: DirectionCTheme.Motion.breathOutSeconds)
            }
        } else {
            content(.inhaled)
        }
    }

    private func content(_ phase: Breath) -> some View {
        let inhaled = phase == .inhaled
        return ZStack(alignment: .topLeading) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.16), lineWidth: 26)
                    .blur(radius: 16)
                    .frame(width: 420, height: 420)
                Circle()
                    .stroke(tint.opacity(0.55), lineWidth: 1.5)
                    .frame(width: 420, height: 420)
            }
            // Room for the blurred halo so the drawing group does not clip it.
            .frame(width: 500, height: 500)
            .drawingGroup()
            .scaleEffect(motion.allowsMovement || !motion.animates ? (inhaled ? 1.06 : 0.78) : 0.92)
            .opacity(motion.animates && !motion.allowsMovement ? (inhaled ? 1 : 0.35) : 1)
            .position(ringCenter)

            Text(inhaled ? "Breathe in" : "Breathe out")
                .font(DirectionCTheme.coach(24))
                .foregroundStyle(DirectionCTheme.bone.opacity(0.85))
                // Full motion crossfades the words; Reduce Motion swaps them as the phase starts.
                .contentTransition(motion.allowsMovement ? .opacity : .identity)
                .animation(motion.allowsMovement ? .easeInOut(duration: 0.8) : nil, value: inhaled)
                .fixedSize()
                .position(x: ringCenter.x, y: cueCenterY)
        }
    }
}

// MARK: - Minimal Stage Mode Switch

private struct StageCameraTogglePill: View {
    let isCameraDisabled: Bool
    let onToggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Image(systemName: isCameraDisabled ? "video.slash.fill" : "video.slash")
                    .font(.system(size: 11, weight: .semibold))
                Text(isCameraDisabled ? "Camera off · Turn on" : "Disable camera")
                    .font(DirectionCTheme.body(11.5, weight: .semibold))
            }
            .foregroundStyle(isCameraDisabled ? DirectionCTheme.ember : DirectionCTheme.bone)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                isCameraDisabled
                    ? DirectionCTheme.ember.opacity(isHovering ? 0.22 : 0.14)
                    : DirectionCTheme.controlFill.opacity(isHovering ? 1.0 : 0.9),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isCameraDisabled ? DirectionCTheme.ember.opacity(0.45) : DirectionCTheme.hairline,
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isCameraDisabled ? "Re-enable camera tracking for this session" : "Disable camera for this session and run on the timer")
    }
}

private struct StageModeTogglePill: View {
    @Binding var selectedMode: MirrorStageMode
    let motion: ResolvedStudioMotion
    @Environment(\.lockPhaseTint) private var tint

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MirrorStageMode.allCases, id: \.self) { mode in
                let isSelected = (mode == selectedMode)
                Button {
                    withAnimation(motion.animates ? .easeInOut(duration: 0.18) : nil) {
                        selectedMode = mode
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isSelected {
                            Circle()
                                .fill(tint)
                                .frame(width: 5, height: 5)
                        }
                        Text(mode.displayName)
                            .font(DirectionCTheme.body(11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? DirectionCTheme.bone : DirectionCTheme.boneTertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isSelected ? DirectionCTheme.bone.opacity(0.07) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(DirectionCTheme.controlFill.opacity(0.9), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Live Camera PiP Corner (When Webcam Active in CALI Coach Mode)

private struct LiveCameraPiPView: View {
    let captureSession: AVCaptureSession
    let overlayFrame: VisionOverlayFrame?
    let showSkeletonOverlay: Bool
    let connections: [(BodyJointKey, BodyJointKey)]
    let protractorAccent: Color
    let tint: Color
    let onTapExpand: () -> Void

    var body: some View {
        Button(action: onTapExpand) {
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(.sRGB, red: 26 / 255, green: 25 / 255, blue: 22 / 255), DirectionCTheme.raised],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                CameraVideoPreviewRepresentable(captureSession: captureSession)

                if showSkeletonOverlay, let overlayFrame {
                    SkeletonProtractorCanvas(
                        overlayFrame: overlayFrame,
                        connections: connections,
                        accentColor: protractorAccent,
                        isCompactPiP: true
                    )
                    .allowsHitTesting(false)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                    Text("You")
                        .font(DirectionCTheme.body(10.5, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.bone.opacity(0.75))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
            }
            .frame(width: 150, height: 100)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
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
    let isCameraDisabled: Bool
    let hasPoseOverlay: Bool

    var body: some View {
        ZStack {
            DirectionCTheme.raised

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
                        .foregroundStyle(isCameraDisabled || errorMessage == nil ? DirectionCTheme.boneSecondary : DirectionCTheme.coral)

                    Text(headlineText)
                        .font(DirectionCTheme.body(17, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.bone)

                    Text(detailText)
                        .font(DirectionCTheme.body(12.5))
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
                .padding(24)
            }
        }
    }

    private var iconName: String {
        if isCameraDisabled || errorMessage != nil { return "video.slash" }
        return showLivePreview ? "figure.stand" : "eye.slash"
    }

    private var headlineText: String {
        if isCameraDisabled { return "Camera off for this session" }
        if errorMessage != nil { return "Camera unavailable" }
        return showLivePreview ? "Preparing on-device vision" : "Live video hidden"
    }

    private var detailText: String {
        if isCameraDisabled { return "The timer runs this session. Turn the camera back on anytime below." }
        if let errorMessage { return errorMessage }
        return showLivePreview
            ? "Position yourself in frame. Processing runs locally at 12 fps."
            : "Skeleton tracking and Apple Watch verification continue privately."
    }
}

private struct SkeletonProtractorCanvas: View {
    let overlayFrame: VisionOverlayFrame
    let connections: [(BodyJointKey, BodyJointKey)]
    let accentColor: Color
    var isCompactPiP: Bool = false

    private static let minVisibleConfidence: Double = 0.35

    var body: some View {
        Canvas { context, size in
            let joints = overlayFrame.poseFrame.joints

            // 1. Crisp anatomical bone segments (`#F2F0EA`).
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
                context.fill(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.ground))
                context.stroke(Path(ellipseIn: dotRect), with: .color(DirectionCTheme.bone), lineWidth: 1.1)
            }

            // 3. Geometric joint-angle arc protractor for the primary triplet.
            let triplet = overlayFrame.primaryTripletPoints
            guard triplet.count == 3 else { return }

            let ptA = canvasPoint(for: triplet[0], in: size)
            let ptB = canvasPoint(for: triplet[1], in: size)
            let ptC = canvasPoint(for: triplet[2], in: size)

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
            context.stroke(Path(ellipseIn: vertexRing), with: .color(DirectionCTheme.ground), lineWidth: 1.6)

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
                .font(DirectionCTheme.body(12, weight: .semibold).monospacedDigit())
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
            context.fill(backdrop, with: .color(DirectionCTheme.ground.opacity(0.86)))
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
                .fill(isCameraActive ? DirectionCTheme.volt : DirectionCTheme.boneTertiary)
                .frame(width: 6, height: 6)

            Text(cameraName ?? (isCameraActive ? "On-device camera" : "Camera on standby"))
                .font(DirectionCTheme.body(11.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.bone.opacity(0.9))
                .lineLimit(1)

            Text("·")
                .foregroundStyle(DirectionCTheme.boneTertiary)

            Text("\(Int(currentFPS.rounded())) fps")
                .font(DirectionCTheme.body(11, weight: .medium).monospacedDigit())
                .foregroundStyle(
                    thermalMode == .throttled8FPS
                        ? DirectionCTheme.coral
                        : DirectionCTheme.boneSecondary
                )

            if thermalMode == .throttled8FPS {
                Text("thermal")
                    .font(DirectionCTheme.body(9.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.coral)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DirectionCTheme.ground.opacity(0.82), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}
