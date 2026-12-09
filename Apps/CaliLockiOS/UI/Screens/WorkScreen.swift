import CaliLockCore
import CaliLockStudio
import SwiftUI
#if os(iOS) && canImport(UIKit)
import UIKit
#endif

/// The Mirror: live camera + real-time skeleton, animated CALI coaching loop, form feedback, and tactile controls.
struct WorkScreen: View {
    enum StageMode: String, CaseIterable {
        case caliCoach = "CALI"
        case liveMirror = "Mirror"
    }

    let session: ActiveSession
    let pose: PoseSessionDriver
    let exercise: ExerciseSpec?
    let preferences: IOSUserPreferences
    let isMuted: Bool
    let now: Date
    var onToggleMute: () -> Void
    var onTogglePause: () -> Void
    var onManualRep: () -> Void
    var onSkipStation: () -> Void
    var onSwap: () -> Void
    var onEndVoluntary: () -> Void

    @State private var stageMode: StageMode = .caliCoach
    @State private var showingGuide = false
    @State private var showingEndConfirm = false
    @Environment(\.openURL) private var openURL

    private var station: WorkoutStation { session.station }
    private var elapsed: Double { session.workElapsedSeconds(at: now) }
    private var remaining: Int { session.workRemainingSeconds(at: now) }
    private var workTimerLabel: String {
        if session.isPaused {
            return "Paused · \(clockString(remaining)) left"
        }
        if session.isHoldingForEffortThreshold {
            return "Keep moving · reach 72% effort"
        }
        if session.isTimerPausedForSensorVerification {
            return "Timer paused · \(clockString(remaining)) left"
        }
        return "\(clockString(remaining)) work left"
    }
    private var isTimerWarningState: Bool {
        session.isPaused || session.isHoldingForEffortThreshold || session.isTimerPausedForSensorVerification
    }
    private var targetReps: Int { max(1, station.workSeconds / 3) }
    private var tint: Color { session.path.isGentle ? StudioPalette.ember : StudioPalette.volt }
    private var overlay: PoseOverlayFrame? { pose.overlay }
    private var activeFaultCue: String? { overlay?.result.activeFaults.first?.faultCue }
    private var isPoseVisible: Bool { overlay?.result.isPoseVisible ?? false }

    private var hasLiveCamera: Bool {
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        preferences.showLiveCameraPreview && pose.captureSession != nil && pose.cameraStatus == .running
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            StudioBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                topBar
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 8)

                stationProgressStrip
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 10)

                titleRow
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 10)

                stageView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, stageMode == .liveMirror ? 14 : PhoneLayout.side)
                    .padding(.top, 10)

                feedbackStrip
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 8)

                footer
                    .padding(.horizontal, PhoneLayout.side)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
            }
        }
        .sheet(isPresented: $showingGuide) {
            if let exercise {
                ExerciseGuideSheet(exercise: exercise)
            }
        }
        .confirmationDialog("End this reset early?", isPresented: $showingEndConfirm, titleVisibility: .visible) {
            Button("End session", role: .destructive, action: onEndVoluntary)
            Button("Keep moving", role: .cancel) {}
        } message: {
            Text("This was a voluntary reset, so ending early won't lock your apps or add debt.")
        }
    }

    // MARK: - Top Bar & Header

    private var displayName: String {
        ExerciseCopy.shortName(for: station.exerciseId, fallback: station.exerciseName)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(session.path.isGentle ? "Gentle" : "Work").studioLabel(11, color: tint)
                Text("\(station.pattern.displayName) · \(session.stationIndex + 1)/\(session.plan.stations.count)")
                    .studioLabel(11)
            }

            Spacer(minLength: 6)

            stageModeToggle

            iconButton(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       label: isMuted ? "Unmute coach" : "Mute coach",
                       tint: isMuted ? StudioPalette.boneTertiary : StudioPalette.bone,
                       action: onToggleMute)

            if exercise != nil {
                iconButton(systemName: "questionmark.circle", label: "Form cues", action: { showingGuide = true })
            }

            if session.isVoluntary {
                iconButton(systemName: "xmark", label: "End session", action: { showingEndConfirm = true })
            }
        }
    }

    private var stageModeToggle: some View {
        HStack(spacing: 2) {
            ForEach(StageMode.allCases, id: \.self) { mode in
                let selected = stageMode == mode
                Button {
                    withAnimation(StudioMotion.base) { stageMode = mode }
                } label: {
                    Text(mode.rawValue)
                        .font(StudioType.ui(11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? StudioPalette.ground : StudioPalette.boneSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? tint : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(StudioPalette.wristWell, in: Capsule())
    }

    private func iconButton(
        systemName: String,
        label: String,
        tint: Color = StudioPalette.bone,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(StudioPalette.wristWell, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private var stationProgressStrip: some View {
        HStack(spacing: 4) {
            ForEach(Array(session.plan.stations.enumerated()), id: \.offset) { index, _ in
                Capsule()
                    .fill(
                        index < session.stationIndex
                            ? tint
                            : (index == session.stationIndex ? tint.opacity(0.65) : StudioPalette.bone.opacity(0.14))
                    )
                    .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }

    private var titleRow: some View {
        Button {
            if exercise != nil { showingGuide = true }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(displayName)
                    .posterStyle(44)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if exercise != nil {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(StudioPalette.boneTertiary)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Center Stage (CALI Coach vs Live Mirror)

    private var stageView: some View {
        ZStack {
            switch stageMode {
            case .caliCoach:
                caliCoachStage
            case .liveMirror:
                liveMirrorStage
            }

            if session.isPaused {
                pausedOverlay
            }
        }
        .clipShape(.rect(cornerRadius: 20))
    }

    private var caliCoachStage: some View {
        ZStack {
            CaliMascotVideoView(
                exerciseId: station.exerciseId,
                isPlaying: !session.isPaused,
                glow: nil,
                accessibilityLabel: Text("CALI demonstrating \(displayName)")
            )
            .opacity(session.isPaused ? 0.35 : 1)

            // Demo/still skeleton overlay over CALI when there's no live camera feed
            if !hasLiveCamera, preferences.showSkeletonOverlay, let overlay, pose.mode != .camera {
                PoseSkeletonView(
                    overlay: overlay,
                    depthThresholdDeg: exercise?.visionSpec.downThresholdDeg,
                    mapping: .fitted(CGRect(x: 0.28, y: 0.16, width: 0.46, height: 0.62))
                )
            }

            // Top-left live angle badge
            VStack {
                HStack(alignment: .top) {
                    angleReadout
                    Spacer()
                    cameraPiPOrStatus
                }
                Spacer()
            }
            .padding(6)
        }
    }

    private var liveMirrorStage: some View {
        ZStack {
            if hasLiveCamera {
                #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
                CameraPreviewView(session: pose.captureSession, isFrontCamera: pose.isUsingFrontCamera)
                    .overlay(
                        LinearGradient(
                            colors: [StudioPalette.ground.opacity(0.42), .clear, .clear, StudioPalette.ground.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    )
                #endif
            } else {
                cameraStandbyBackdrop
            }

            if preferences.showSkeletonOverlay, let overlay, isPoseVisible {
                PoseSkeletonView(
                    overlay: overlay,
                    depthThresholdDeg: exercise?.visionSpec.downThresholdDeg,
                    mapping: .fullFrame
                )
            }

            // Corner overlays: angle top-left, flip camera bottom-left, CALI PiP bottom-right
            VStack {
                HStack(alignment: .top) {
                    angleReadout
                    Spacer()
                    liveCameraBadge
                }
                Spacer()
                HStack(alignment: .bottom) {
                    if hasLiveCamera {
                        Button {
                            pose.flipCamera()
                        } label: {
                            Label("Flip", systemImage: "camera.rotate")
                                .font(StudioType.ui(12, weight: .semibold))
                                .foregroundStyle(StudioPalette.bone)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(StudioPalette.ground.opacity(0.75), in: Capsule())
                                .overlay(Capsule().strokeBorder(StudioPalette.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(pose.isSwitchingCamera)
                        .opacity(pose.isSwitchingCamera ? 0.55 : 1)
                    }
                    Spacer()
                    // Compact CALI form reference corner
                    Button {
                        withAnimation(StudioMotion.base) { stageMode = .caliCoach }
                    } label: {
                        CaliMascotVideoView(
                            exerciseId: station.exerciseId,
                            isPlaying: !session.isPaused,
                            accessibilityLabel: Text("Switch back to CALI coach")
                        )
                        .frame(width: 84, height: 84)
                        .background(StudioPalette.ground.opacity(0.88))
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(activeFaultCue != nil ? StudioPalette.coral.opacity(0.8) : StudioPalette.hairline, lineWidth: 1.2)
        )
    }

    @ViewBuilder
    private var cameraPiPOrStatus: some View {
        if hasLiveCamera {
            Button {
                withAnimation(StudioMotion.base) { stageMode = .liveMirror }
            } label: {
                ZStack(alignment: .topLeading) {
                    #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
                    CameraPreviewView(session: pose.captureSession, isFrontCamera: pose.isUsingFrontCamera)
                    #endif
                    if preferences.showSkeletonOverlay, let overlay, isPoseVisible {
                        PoseSkeletonView(
                            overlay: overlay,
                            depthThresholdDeg: exercise?.visionSpec.downThresholdDeg,
                            mapping: .fullFrame,
                            isCompact: true
                        )
                    }
                    HStack(spacing: 4) {
                        Circle()
                            .fill(activeFaultCue != nil ? StudioPalette.coral : (isPoseVisible ? tint : StudioPalette.boneTertiary))
                            .frame(width: 6, height: 6)
                        Text("You")
                            .font(StudioType.ui(10.5, weight: .semibold))
                            .foregroundStyle(StudioPalette.bone)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(StudioPalette.ground.opacity(0.6), in: Capsule())
                    .padding(6)
                }
                .frame(width: 96, height: 132)
                .clipShape(.rect(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isPoseVisible ? tint.opacity(0.65) : StudioPalette.hairline, lineWidth: 1.2)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Expand live camera mirror"))
        } else if pose.cameraStatus == .permissionDenied {
            Button {
                #if os(iOS) && canImport(UIKit)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
                #endif
            } label: {
                Label("Allow camera", systemImage: "video.slash")
                    .font(StudioType.ui(11.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.coral)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(StudioPalette.wristWell, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var liveCameraBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(hasLiveCamera ? (isPoseVisible ? tint : StudioPalette.ember) : StudioPalette.boneTertiary)
                .frame(width: 6, height: 6)
            Text(hasLiveCamera ? (isPoseVisible ? "Tracking" : "Step in frame") : "Camera standby")
                .font(StudioType.ui(11, weight: .semibold))
                .foregroundStyle(StudioPalette.bone)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(StudioPalette.ground.opacity(0.72), in: Capsule())
    }

    private var cameraStandbyBackdrop: some View {
        ZStack {
            StudioPalette.raised
            VStack(spacing: 10) {
                Image(systemName: pose.cameraStatus == .permissionDenied ? "video.slash" : "figure.stand")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(pose.cameraStatus == .permissionDenied ? StudioPalette.coral : StudioPalette.boneSecondary)
                Text(pose.cameraStatus == .permissionDenied ? "Camera access needed" : "Camera preview off")
                    .font(StudioType.ui(16, weight: .semibold))
                    .foregroundStyle(StudioPalette.bone)
                Text(
                    pose.cameraStatus == .permissionDenied
                        ? "Enable Camera in iOS Settings so CaliLock can count reps automatically — or tap +1 below."
                        : (preferences.showLiveCameraPreview
                            ? "Prop your iPhone to frame your full body, or tap +1 below to count manually."
                            : "Live camera preview is turned off in Settings.")
                )
                .font(StudioType.ui(13))
                .foregroundStyle(StudioPalette.boneSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

                if pose.cameraStatus == .permissionDenied {
                    Button("Open Settings") {
                        #if os(iOS) && canImport(UIKit)
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                        #endif
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 38))
                    .frame(width: 150)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var pausedOverlay: some View {
        ZStack {
            StudioPalette.ground.opacity(0.76)
            VStack(spacing: 14) {
                Text("Paused").posterStyle(48)
                Text("Adjust your phone or catch your breath.")
                    .coachStyle(16, color: StudioPalette.boneLabel)
                Button("Resume", action: onTogglePause)
                    .buttonStyle(StudioPrimaryButtonStyle(fill: tint, height: 48))
                    .frame(width: 170)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var angleReadout: some View {
        if let angle = overlay?.result.primaryAngleDeg, angle.isFinite, let exercise {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(angle.rounded()))°")
                    .posterStyle(44, color: activeFaultCue != nil ? StudioPalette.coral : tint)
                    .monospacedDigit()
                    .lineLimit(1)
                ForEach(jointLabel(for: exercise), id: \.self) { line in
                    Text(line)
                        .studioLabel(9.5, color: StudioPalette.boneSecondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(StudioPalette.ground.opacity(stageMode == .liveMirror ? 0.65 : 0), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }

    private func jointLabel(for exercise: ExerciseSpec) -> [String] {
        let joint = exercise.visionSpec.primaryTriplet.count == 3 ? exercise.visionSpec.primaryTriplet[1].rawValue.capitalized : "Joint"
        if let down = exercise.visionSpec.downThresholdDeg {
            return [joint, "Under \(Int(down))°"]
        }
        return [joint]
    }

    // MARK: - Live Form Fault / Framing Strip

    @ViewBuilder
    private var feedbackStrip: some View {
        if let fault = activeFaultCue {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(StudioPalette.coral)
                Text(fault)
                    .font(StudioType.ui(13.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.bone)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(StudioPalette.coral.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if session.latestFusion?.isStationaryHRSpoofSuspected == true {
            HStack(spacing: 8) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.system(size: 13))
                    .foregroundStyle(StudioPalette.coral)
                Text("Keep moving — elevated heart rate needs wrist motion or camera view")
                    .font(StudioType.ui(13, weight: .semibold))
                    .foregroundStyle(StudioPalette.bone)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(StudioPalette.coral.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if let fusion = session.latestFusion, let banner = fusion.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: fusion.sensorMode == .watchOnly ? "applewatch" : "camera.viewfinder")
                    .font(.system(size: 13))
                    .foregroundStyle(fusion.sensorMode == .degradedUnavailable ? StudioPalette.ember : tint)
                Text(banner)
                    .font(StudioType.ui(13, weight: .medium))
                    .foregroundStyle(StudioPalette.boneSecondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(StudioPalette.wristWell.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if hasLiveCamera && !isPoseVisible, let framing = exercise?.coaching.framingCue {
            HStack(spacing: 8) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 13))
                    .foregroundStyle(tint)
                Text(framing)
                    .font(StudioType.ui(13, weight: .medium))
                    .foregroundStyle(StudioPalette.boneSecondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(StudioPalette.wristWell.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: - Interactive Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%02d", session.currentReps))
                        .posterStyle(104, color: tint)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/\(targetReps) reps")
                        .posterStyle(26, color: StudioPalette.boneSecondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(session.currentReps) of \(targetReps) reps"))

                Spacer(minLength: 8)

                // Manual rep fallback button (super handy when camera angle misses a rep)
                Button(action: onManualRep) {
                    VStack(spacing: 2) {
                        Text("+1")
                            .font(StudioType.ui(17, weight: .bold))
                            .foregroundStyle(StudioPalette.bone)
                        Text("REP")
                            .studioLabel(8.5, color: StudioPalette.boneTertiary)
                    }
                    .frame(width: 56, height: 52)
                    .background(StudioPalette.wristWell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(session.isPaused)
                .opacity(session.isPaused ? 0.4 : 1)
                .padding(.bottom, 10)
                .accessibilityLabel(Text("Log one rep manually"))
            }

            Text(ExerciseCopy.cue(for: station.pattern))
                .coachStyle(15, color: StudioPalette.boneLabel)

            TimingStrip(
                model: TimingStripModel(
                    barCount: 40,
                    workSeconds: station.workSeconds,
                    restSeconds: station.restSeconds,
                    isResting: false,
                    phaseProgress: elapsed / Double(max(1, station.workSeconds))
                ),
                height: 22
            )
            .padding(.top, 12)

            HStack {
                Text(workTimerLabel)
                    .font(StudioType.ui(14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isTimerWarningState ? StudioPalette.ember : StudioPalette.bone)
                Spacer()
                HStack(spacing: 12) {
                    if let fusion = session.latestFusion, fusion.sensorMode != .degradedUnavailable {
                        let pct = Int((fusion.rollingAverageScore * 100).rounded())
                        Text("Effort \(pct)%")
                            .font(StudioType.ui(13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(pct >= 72 ? tint : StudioPalette.ember)
                    }
                    if let bpm = session.latestHeartRate {
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(StudioPalette.coral)
                            Text("\(bpm)").font(StudioType.ui(14, weight: .semibold)).monospacedDigit().foregroundStyle(StudioPalette.bone)
                            Text("Watch").studioLabel(9.5, color: StudioPalette.boneTertiary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.top, 10)

            // Action dock: Pause / Next (voluntary) / Gentle swap
            HStack(spacing: 10) {
                Button(action: onTogglePause) {
                    Label(session.isPaused ? "Resume" : "Pause", systemImage: session.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 44))

                if session.isVoluntary {
                    Button(action: onSkipStation) {
                        Label(session.nextStation != nil ? "Next" : "Finish", systemImage: "forward.end.fill")
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 44))
                }

                if !session.path.isGentle {
                    Button(action: onSwap) {
                        Label("Gentle", systemImage: "leaf")
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 44))
                }
            }
            .padding(.top, 12)
        }
    }
}
