import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Studio Black lock overlay (primary display)

/// Full-screen Studio Black kiosk overlay on the primary display during a reset: CALI stands in a warm key light
/// with a phase-tinted floor light, a calm header (form + heart rate), a rail grouped by move, the work brief or the
/// rest card, the joint-angle gauge with the coach's cue, the 60-bar timeline and the agency + safety dock.
/// When the circuit completes the work chrome falls away for the celebration, which stays on screen through the
/// unlock fade.
///
/// The root reads only session-rate state (≤ 1 Hz). Children that need 12 Hz Vision / fusion data read the
/// coordinator themselves.
public struct LockOverlayView: View {
    private let coordinator: AppSessionCoordinator

    @Environment(\.studioMotionPolicy) private var motionPolicy
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @State private var entered = false
    @State private var stageFrame: CGRect?

    @State private var showRecoveryPhraseField = false
    @State private var recoveryPhraseInput = ""
    @State private var showStrictOverrideForm = false
    @State private var strictOverrideReason = ""
    @State private var strictHoldSecondsElapsed: Double = 0
    @State private var isHoldingStrictOverride = false
    @State private var strictHoldTask: Task<Void, Never>?
    /// True once the chrome has fallen away for the celebration: the stage clip stops so only one video decodes.
    @State private var stageParked = false

    /// `initialRecoveryDrawerOpen` seeds the recovery-phrase drawer (snapshot renders of the open dock).
    public init(coordinator: AppSessionCoordinator, initialRecoveryDrawerOpen: Bool = false) {
        self.coordinator = coordinator
        _showRecoveryPhraseField = State(initialValue: initialRecoveryDrawerOpen)
    }

    public var body: some View {
        let motion = motionPolicy.resolved(systemReduceMotion: systemReduceMotion)
        let victory = VictoryPresentation.celebration(
            current: coordinator.celebration,
            last: coordinator.lastCelebration,
            isLocked: coordinator.isLocked
        )
        let showsVictory = victory != nil
        let chromeHidden = showsVictory || !coordinator.isLocked
        let stationPhase = coordinator.stationPhase
        let lightPhase = LockLightPhase.resolve(stationPhase: stationPhase, isCelebrating: showsVictory)
        let tint = DirectionCTheme.tint(for: lightPhase)
        let isResting = stationPhase == .rest && !showsVictory
        let rail = StationRailModel(
            stations: coordinator.activePlan?.stations ?? [],
            currentIndex: coordinator.currentStationIndex,
            isComplete: showsVictory,
            title: AppSessionCoordinator.sessionKindDisplayName(coordinator.activePlan?.kind ?? .anchor)
        )
        let faultActive = coordinator.presentedFormFault != nil
            && coordinator.isLocked
            && !showsVictory
            && stationPhase == .work

        GeometryReader { proxy in
            let canvas = proxy.size
            let light = StudioLightGeometry.make(
                canvas: canvas,
                stageFrame: stageFrame,
                celebrating: showsVictory,
                groundFraction: CaliMascotAssetLocator.groundLineFraction(for: coordinator.currentStation?.exerciseId ?? "")
            )

            ZStack(alignment: .topLeading) {
                StudioLightView(phase: lightPhase, geometry: light, isLit: entered, motion: motion)

                FaultEdgeGlow(isActive: faultActive, motion: motion)
                    .task(id: chromeHidden) {
                        guard chromeHidden else { stageParked = false; return }
                        try? await Task.sleep(for: .seconds(0.5))
                        if !Task.isCancelled { stageParked = true }
                    }

                content(
                    rail: rail,
                    isResting: isResting,
                    chromeHidden: chromeHidden,
                    motion: motion,
                    k: LockStageLayout.scale(for: canvas)
                )

                if let victory {
                    let frame = StudioLightGeometry.celebrationStageFrame(canvas: canvas, stageFrame: stageFrame)
                    CaliMascotDemoView(exerciseId: CaliMascotAssetLocator.victoryAssetId)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY - frame.height * LockStageLayout.figureLiftFraction)
                        .allowsHitTesting(false)
                        .transition(.opacity)

                    VictoryScene(
                        celebration: victory,
                        floorOrigin: light.floorCenter,
                        motion: motion,
                        onSkip: { coordinator.skipCelebration() }
                    )
                    .transition(.opacity)
                }
            }
            .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
            .animation(motion.animates ? .easeInOut(duration: 0.6) : nil, value: showsVictory)
        }
        .coordinateSpace(.named(LockStageLayout.rootSpace))
        .background(DirectionCTheme.ground.ignoresSafeArea())
        .environment(\.lockPhaseTint, tint)
        .animation(motion.animates ? DirectionCTheme.Motion.tintShift : nil, value: lightPhase)
        .environment(\.colorScheme, .dark)
        .onAppear {
            guard !entered else { return }
            if !motion.animates || coordinator.sessionElapsedSeconds > 1 {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { entered = true }
            }
        }
        .task {
            guard !entered else { return }
            try? await Task.sleep(for: .seconds(DirectionCTheme.Motion.windowFadeInSeconds))
            entered = true
        }
        .onDisappear {
            cancelStrictOverrideHold()
        }
    }

    // MARK: - Content (header, rail, brief, stage, form, timeline, dock)

    /// `k` is `LockStageLayout.scale(for:)`: 1 at the 1512 × 982 design frame and above, down to 0.65 on small
    /// displays, applied to the layout metrics and the display numerals (never `scaleEffect`, which would blur the type).
    private func content(
        rail: StationRailModel,
        isResting: Bool,
        chromeHidden: Bool,
        motion: ResolvedStudioMotion,
        k: CGFloat
    ) -> some View {
        let railWidth = LockStageLayout.railWidth(k, rail: rail)
        return VStack(alignment: .leading, spacing: 0) {
            LockHeaderBar(coordinator: coordinator, motion: motion)
                .frame(height: LockStageLayout.headerHeight * k, alignment: .top)
                .modifier(LockEntranceItem(index: 2, entered: entered, motion: motion))
                .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))

            HStack(alignment: .top, spacing: 0) {
                LockStationRail(model: rail, isResting: isResting, motion: motion)
                    .frame(width: railWidth, alignment: .topLeading)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(LockEntranceItem(index: 3, entered: entered, motion: motion))
                    .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))

                Color.clear.frame(width: LockStageLayout.gutter * k)

                LockBriefColumn(coordinator: coordinator, rail: rail, motion: motion)
                    .frame(width: LockStageLayout.briefWidth * k, alignment: .topLeading)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .mask { LockStageLayout.verticalClip }
                    .modifier(LockEntranceItem(index: 4, entered: entered, motion: motion))
                    .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))

                LockStageColumn(coordinator: coordinator, isResting: isResting, isPlaybackEnabled: !stageParked)
                    .modifier(LockEntranceItem(index: 1, entered: entered, motion: motion))
                    .background {
                        Color.clear
                            .onGeometryChange(for: CGRect.self) { geometry in
                                geometry.frame(in: .named(LockStageLayout.rootSpace))
                            } action: { frame in
                                stageFrame = frame
                            }
                    }
                    .modifier(LockChromeFallAway(isHidden: chromeHidden, lifts: false, motion: motion))
                    .padding(.leading, -LockStageLayout.stageOverlapLeading * k)
                    .padding(.trailing, -LockStageLayout.stageOverlapTrailing * k)
                    .padding(.top, -LockStageLayout.stageOverlapTop * k)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LockFormColumn(coordinator: coordinator, motion: motion)
                    .frame(width: LockStageLayout.formWidth * k, alignment: .topLeading)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .mask { LockStageLayout.verticalClip }
                    .opacity(isResting ? 0.25 : 1)
                    .animation(motion.animates ? .easeInOut(duration: 0.8) : nil, value: isResting)
                    .modifier(LockEntranceItem(index: 5, entered: entered, motion: motion))
                    .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))
            }
            // The middle row gives way first, so the timeline and the safety dock always stay on screen.
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .padding(.top, 26 * k)
            .layoutPriority(-1)

            LockTimelineStrip(coordinator: coordinator, rail: rail, motion: motion)
                .frame(height: 90 * k, alignment: .bottom)
                .padding(.top, 8 * k)
                .modifier(LockEntranceItem(index: 6, entered: entered, motion: motion))
                .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))

            agencyAndSafetyDockSection(motion: motion)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 30 * k)
                .modifier(LockEntranceItem(index: 7, entered: entered, motion: motion))
                .modifier(LockChromeFallAway(isHidden: chromeHidden, motion: motion))
                .layoutPriority(1)
        }
        .padding(.horizontal, LockStageLayout.sideMargin * k)
        .padding(.top, 34 * k)
        .padding(.bottom, 38 * k)
        .environment(\.lockLayoutScale, k)
        .environment(\.lockRailWidth, railWidth)
    }

    // MARK: - Agency & Safety Dock + Inline Drawers

    private func agencyAndSafetyDockSection(motion: ResolvedStudioMotion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let feedback = coordinator.snoozeFeedbackMessage, !feedback.isEmpty {
                Text(feedback)
                    .font(DirectionCTheme.body(12.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showStrictOverrideForm && coordinator.isStrictSnoozeStage {
                StrictDebtOverrideDrawer(
                    reason: $strictOverrideReason,
                    isHolding: isHoldingStrictOverride,
                    elapsedSeconds: strictHoldSecondsElapsed,
                    requiredSeconds: Double(LockPolicyEngine.strictOverrideHoldSeconds),
                    onBeginHold: beginStrictOverrideHold,
                    onCancelHold: cancelStrictOverrideHold,
                    onClose: {
                        cancelStrictOverrideHold()
                        withAnimation(motion.animates ? .easeInOut(duration: 0.18) : nil) {
                            showStrictOverrideForm = false
                        }
                    }
                )
            }

            if showRecoveryPhraseField {
                RecoveryPhraseDrawer(
                    phraseInput: $recoveryPhraseInput,
                    errorMessage: coordinator.recoveryPhraseError,
                    onSubmit: handleSubmitRecoveryPhrase,
                    onClose: {
                        withAnimation(motion.animates ? .easeInOut(duration: 0.18) : nil) {
                            showRecoveryPhraseField = false
                        }
                    }
                )
            }

            Rectangle()
                .fill(DirectionCTheme.hairline)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 14) {
                EnvironmentModeToggle(
                    selectedMode: coordinator.environmentMode,
                    motion: motion,
                    onSelect: coordinator.selectEnvironmentMode
                )

                .fixedSize()

                // Full labels when they fit on one line, then shorter ones: a label never wraps mid-phrase.
                ViewThatFits(in: .horizontal) {
                    agencyButtons(swapShort: false, snoozeShort: false, cameraShort: false, includeCamera: true, motion: motion)
                    agencyButtons(swapShort: true, snoozeShort: false, cameraShort: false, includeCamera: true, motion: motion)
                    agencyButtons(swapShort: true, snoozeShort: true, cameraShort: false, includeCamera: true, motion: motion)
                    agencyButtons(swapShort: true, snoozeShort: true, cameraShort: true, includeCamera: true, motion: motion)
                    agencyButtons(swapShort: true, snoozeShort: true, cameraShort: true, includeCamera: false, motion: motion)
                }
                .layoutPriority(1)

                Spacer(minLength: 10)

                EmergencySafetyCluster(
                    escapeProgress: coordinator.escapeProgress,
                    isPhraseDrawerOpen: showRecoveryPhraseField,
                    onTogglePhraseDrawer: {
                        withAnimation(motion.animates ? .easeInOut(duration: 0.18) : nil) {
                            showRecoveryPhraseField.toggle()
                        }
                    }
                )
                .fixedSize()
            }
            .padding(.top, 4)
        }
    }

    private func agencyButtons(swapShort: Bool, snoozeShort: Bool, cameraShort: Bool, includeCamera: Bool, motion: ResolvedStudioMotion) -> some View {
        HStack(alignment: .center, spacing: 14) {
            if includeCamera && (coordinator.cameraErrorMessage == nil || coordinator.isCameraDisabledForSession) {
                CameraSessionToggleButton(
                    isCameraDisabled: coordinator.isCameraDisabledForSession,
                    short: cameraShort,
                    onToggle: { coordinator.toggleCameraForCurrentSession() }
                )
            }
            ActiveRecoverySwapButton(
                isAlreadyActive: coordinator.usedActiveRecoverySwapInCurrentSession,
                short: swapShort,
                onSwap: { coordinator.swapToActiveRecovery() }
            )
            snoozeControlButton(short: snoozeShort, motion: motion)
        }
    }

    @ViewBuilder
    private func snoozeControlButton(short: Bool, motion: ResolvedStudioMotion) -> some View {
        if coordinator.isStrictSnoozeStage {
            Button {
                withAnimation(motion.animates ? .easeInOut(duration: 0.18) : nil) {
                    showStrictOverrideForm.toggle()
                }
            } label: {
                (
                    Text("Debt override")
                        .font(DirectionCTheme.body(13.5, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.coral)
                    + Text(short ? "  +2 min" : "  +2 min · \(LockPolicyEngine.strictOverrideHoldSeconds) s hold")
                        .font(DirectionCTheme.body(13.5, weight: .medium))
                        .foregroundStyle(DirectionCTheme.boneSecondary)
                )
                .monospacedDigit()
                .fixedSize()
            }
            .buttonStyle(LockDockButtonStyle())
        } else {
            let freeLeft = coordinator.freeSnoozesRemainingToday
            let debt = coordinator.profile.exerciseDebtMinutes
            let maxDebt = coordinator.profile.maxExerciseDebtMinutes

            Button {
                coordinator.requestSnooze(request: .freeOrDebtSnooze)
            } label: {
                (
                    Text(freeLeft > 0 ? "Snooze 15 min" : "Borrow 15 min")
                        .font(DirectionCTheme.body(13.5, weight: .semibold))
                        .foregroundStyle(freeLeft > 0 ? DirectionCTheme.bone : DirectionCTheme.coral)
                    + Text(
                        freeLeft > 0
                            ? (short ? " · \(freeLeft) left" : " · \(freeLeft) free left today")
                            : (short ? " · +2 min debt" : " · +2 min debt, \(debt) of \(maxDebt) min")
                    )
                    .font(DirectionCTheme.body(13.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.boneSecondary)
                )
                .monospacedDigit()
                .fixedSize()
            }
            .buttonStyle(LockDockButtonStyle())
        }
    }

    // MARK: - Actions

    private func handleSubmitRecoveryPhrase() {
        let accepted = coordinator.submitRecoveryPhrase(recoveryPhraseInput)
        if accepted {
            recoveryPhraseInput = ""
            showRecoveryPhraseField = false
        }
    }

    private func beginStrictOverrideHold(requiredSeconds: Double) {
        isHoldingStrictOverride = true
        strictHoldSecondsElapsed = 0
        strictHoldTask?.cancel()
        strictHoldTask = Task {
            let start = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                strictHoldSecondsElapsed = min(elapsed, requiredSeconds)
                if elapsed >= requiredSeconds {
                    let outcome = coordinator.requestSnooze(
                        request: .debtOnlyOverride,
                        reasonTag: strictOverrideReason
                    )
                    if outcome.granted {
                        strictOverrideReason = ""
                        showStrictOverrideForm = false
                    }
                    isHoldingStrictOverride = false
                    strictHoldSecondsElapsed = 0
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func cancelStrictOverrideHold() {
        strictHoldTask?.cancel()
        strictHoldTask = nil
        isHoldingStrictOverride = false
        strictHoldSecondsElapsed = 0
    }
}

// MARK: - Layout constants

/// Lock screen layout metrics (the concept's 1512 × 982 design frame), multiplied by `scale(for:)` on smaller screens.
enum LockStageLayout {
    /// 1 at the design frame and above; smaller screens shrink the layout to fit, never below 0.65.
    static func scale(for canvas: CGSize) -> CGFloat {
        min(1, max(0.65, min(canvas.width / 1512, canvas.height / 982)))
    }

    /// Below this scale the brief column drops the headline's three-line reserve.
    static let compactScale: CGFloat = 0.85

    /// Scale for coach copy and small type on small screens: gentler than `k` (its square root, never below 0.85),
    /// so the lead line, cue and notes keep their ratio to the display type without falling under ~13 pt.
    static func textScale(_ k: CGFloat) -> CGFloat { max(0.85, k.squareRoot()) }

    /// Clips a column at its bottom only (glyph tops and glows may still spill), so a column that runs out of
    /// height on a small screen never draws over the timeline.
    static var verticalClip: some View { Rectangle().padding(.horizontal, -80).padding(.top, -80) }

    static let rootSpace = "lockRoot"
    static let sideMargin: CGFloat = 44
    static let headerHeight: CGFloat = 86
    /// The rail (and the clock under it) scales with the layout, but never below 180 pt (the stage line) or the
    /// width this plan's longest status line needs at its full 12 pt: trailing 14 + inset 18 + set dots + 6 + check
    /// slot 12 + 6 + "Now · n of n" (about 80 pt for twelve stations, so two rounds need 168 pt).
    static func railWidth(_ k: CGFloat, rail: StationRailModel) -> CGFloat {
        let n = rail.stationCount
        let status = NSAttributedString(
            string: "Now · \(n) of \(n)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
        ).size().width
        let dots = CGFloat(max(1, rail.totalRounds)) * 18 - 4
        let floor = 14 + LockRailMoveRow.textInset + dots + 24 + status.rounded(.up)
        return max(180, floor, 196 * k)
    }
    static let gutter: CGFloat = 36
    static let briefWidth: CGFloat = 400
    static let formWidth: CGFloat = 270
    /// The stage reaches under the brief and form columns and up into the header gap, so CALI reads larger than the columns.
    static let stageOverlapLeading: CGFloat = 26
    static let stageOverlapTrailing: CGFloat = 12
    static let stageOverlapTop: CGFloat = 26
    /// Space the rail keeps free above the timeline row. With the strip's 8 pt top padding and the clock block
    /// filling its 90 pt frame, this leaves at least 28 pt between the last rail row and the clock.
    static let railClockClearance: CGFloat = 20
    /// CALI's posters put the soles at ~0.89 of the square; lifting the figure by 7 % of its side lands the soles
    /// on the light rig's floor line (`StudioLight.floorLineFraction` = 0.82), so the floor light sits under the
    /// sneakers in work, rest and the celebration.
    static let figureLiftFraction: CGFloat = 0.07
}

extension EnvironmentValues {
    /// `LockStageLayout.scale(for:)` of the lock canvas.
    @Entry var lockLayoutScale: CGFloat = 1
    /// `LockStageLayout.railWidth(_:rail:)`: the rail column and the clock under it share it.
    @Entry var lockRailWidth: CGFloat = 196
}

// MARK: - Stage (CALI) — reads Vision data itself

struct LockStageColumn: View {
    let coordinator: AppSessionCoordinator
    let isResting: Bool
    let isPlaybackEnabled: Bool
    /// Keeps CALI on the last move while the chrome falls away (the station clears before the celebration).
    @State private var lastExerciseId: String?

    var body: some View {
        CameraSkeletonPreviewView(
            captureSession: coordinator.cameraSession,
            overlayFrame: coordinator.latestVisionFrame,
            showLivePreview: coordinator.preferences.showLiveCameraPreview,
            showSkeletonOverlay: coordinator.preferences.showSkeletonOverlay,
            activeCameraName: coordinator.activeCameraName,
            thermalMode: coordinator.cameraThermalMode,
            errorMessage: coordinator.cameraErrorMessage,
            isCameraDisabled: coordinator.isCameraDisabledForSession,
            exerciseId: coordinator.currentStation?.exerciseId ?? lastExerciseId,
            exerciseSpec: coordinator.currentExercise,
            isResting: isResting,
            isFormFaultPresented: coordinator.presentedFormFault != nil && coordinator.stationPhase == .work,
            isMascotPlaybackEnabled: isPlaybackEnabled,
            onToggleCamera: { coordinator.toggleCameraForCurrentSession() }
        )
        .onChange(of: coordinator.currentStation?.exerciseId, initial: true) { _, id in
            if let id { lastExerciseId = id }
        }
    }
}
