import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Direction C — Mirror Primary Lock Overlay

/// Full-screen Direction C — Mirror kiosk overlay hosted on the primary display during an active reset.
/// Features near-black poster polarity (`#0B0B0A`), Volt Lime (`#D4F04C`) kinetic accents,
/// left vertical station rail, oversized condensed typography, center CALI 3D demonstration stage
/// with vector biomechanical guides, precision joint-angle target gauge, full-width 60-bar
/// work/rest timeline strip, and single-row non-coercive agency + emergency safety dock.
public struct LockOverlayView: View {
    private let coordinator: AppSessionCoordinator

    private static let railWidth: CGFloat = 176
    private static let columnGutter: CGFloat = 36

    @State private var showRecoveryPhraseField = false
    @State private var recoveryPhraseInput = ""
    @State private var showStrictOverrideForm = false
    @State private var strictOverrideReason = ""
    @State private var strictHoldSecondsElapsed: Double = 0
    @State private var isHoldingStrictOverride = false
    @State private var strictHoldTask: Task<Void, Never>?

    public init(coordinator: AppSessionCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            DirectionCTheme.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                LockOverlayHeaderBar(
                    coordinator: coordinator,
                    railWidth: Self.railWidth,
                    gutter: Self.columnGutter
                )
                .padding(.bottom, 26)

                HStack(alignment: .top, spacing: Self.columnGutter) {
                    StationRailView(
                        stations: coordinator.activePlan?.stations ?? [],
                        currentIndex: coordinator.currentStationIndex
                    )
                    .frame(width: Self.railWidth)
                    .frame(maxHeight: .infinity, alignment: .top)

                    ExerciseBriefHeroColumn(
                        coordinator: coordinator,
                        hasCaution: hasActiveSpoofCaution
                    )
                    .frame(minWidth: 280, idealWidth: 364, maxWidth: 400, maxHeight: .infinity, alignment: .topLeading)

                    CameraSkeletonPreviewView(
                        captureSession: coordinator.cameraSession,
                        overlayFrame: coordinator.latestVisionFrame,
                        showLivePreview: coordinator.preferences.showLiveCameraPreview,
                        showSkeletonOverlay: coordinator.preferences.showSkeletonOverlay,
                        activeCameraName: coordinator.activeCameraName,
                        thermalMode: coordinator.cameraThermalMode,
                        errorMessage: coordinator.cameraErrorMessage,
                        exerciseId: coordinator.currentStation?.exerciseId,
                        exerciseSpec: coordinator.currentExercise,
                        isVictoryCelebration: isVictoryCelebrationState
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    FormAndTargetRangeColumn(
                        coordinator: coordinator,
                        hasActiveFault: hasActiveFormFault,
                        hasSpoofCaution: hasActiveSpoofCaution
                    )
                    .frame(width: 264)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                WorkRestTimelineStrip(
                    coordinator: coordinator,
                    railWidth: Self.railWidth,
                    gutter: Self.columnGutter
                )
                .padding(.top, 18)

                agencyAndSafetyDockSection
                    .padding(.leading, Self.railWidth + Self.columnGutter)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 40)
            .padding(.top, 28)
            .padding(.bottom, 28)
        }
        .preferredColorScheme(.dark)
        .onDisappear {
            cancelStrictOverrideHold()
        }
    }

    // MARK: - Agency & Safety Dock + Inline Drawers

    private var agencyAndSafetyDockSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let feedback = coordinator.snoozeFeedbackMessage, !feedback.isEmpty {
                Text(feedback)
                    .font(DirectionCTheme.body(12))
                    .foregroundStyle(DirectionCTheme.secondaryText)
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
                        withAnimation(.easeInOut(duration: 0.18)) {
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
                        withAnimation(.easeInOut(duration: 0.18)) {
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
                    onSelect: coordinator.selectEnvironmentMode
                )

                ActiveRecoverySwapButton(
                    isAlreadyActive: coordinator.usedActiveRecoverySwapInCurrentSession,
                    onSwap: {
                        coordinator.swapToActiveRecovery()
                    }
                )

                snoozeControlButton

                Spacer(minLength: 10)

                EmergencySafetyCluster(
                    escapeProgress: coordinator.escapeProgress,
                    isPhraseDrawerOpen: showRecoveryPhraseField,
                    onTogglePhraseDrawer: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showRecoveryPhraseField.toggle()
                        }
                    }
                )
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var snoozeControlButton: some View {
        if coordinator.isStrictSnoozeStage {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showStrictOverrideForm.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Debt override")
                        .font(DirectionCTheme.body(13, weight: .semibold))
                        .foregroundStyle(DirectionCTheme.caution)
                    Text("+2m · \(LockPolicyEngine.strictOverrideHoldSeconds)s hold")
                        .font(DirectionCTheme.body(12.5).monospacedDigit())
                        .foregroundStyle(DirectionCTheme.secondaryText)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            let freeLeft = coordinator.freeSnoozesRemainingToday
            let debt = coordinator.profile.exerciseDebtMinutes
            let maxDebt = coordinator.profile.maxExerciseDebtMinutes

            Button {
                coordinator.requestSnooze(request: .freeOrDebtSnooze)
            } label: {
                HStack(spacing: 6) {
                    Text(freeLeft > 0 ? "Snooze 15 min" : "Borrow 15 min")
                        .font(DirectionCTheme.body(13, weight: .semibold))
                        .foregroundStyle(freeLeft > 0 ? DirectionCTheme.bone : DirectionCTheme.caution)

                    Text(
                        freeLeft > 0
                            ? "\(freeLeft) free left today"
                            : "+2m debt · \(debt)/\(maxDebt)m"
                    )
                    .font(DirectionCTheme.body(12.5).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.secondaryText)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Derived State & Actions

    private var hasActiveFormFault: Bool {
        !(coordinator.latestVisionFrame?.activeFaults.isEmpty ?? true)
    }

    private var hasActiveSpoofCaution: Bool {
        coordinator.latestFusionSnapshot?.isStationaryHRSpoofSuspected ?? false
    }

    private var isVictoryCelebrationState: Bool {
        !coordinator.isLocked && coordinator.lastCompletionToken != nil
    }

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

// MARK: - Secondary Display Direction C Curtain

/// Harmonized Direction C near-black curtain displayed on secondary monitors during an active session.
public struct SecondaryLockCurtainView: View {
    private let coordinator: AppSessionCoordinator?

    public init(coordinator: AppSessionCoordinator?) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            DirectionCTheme.background
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Text("CALILOCK")
                    .font(DirectionCTheme.displayHeavy(16))
                    .tracking(2.4)
                    .foregroundStyle(DirectionCTheme.tertiaryText)

                Text((coordinator?.currentStation?.exerciseName ?? "Movement Reset in Progress").uppercased())
                    .font(DirectionCTheme.displayHeavy(46))
                    .foregroundStyle(DirectionCTheme.bone)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                if let coordinator {
                    Text(AppSessionCoordinator.formatDuration(coordinator.phaseRemainingSeconds))
                        .font(DirectionCTheme.displayBold(34).monospacedDigit())
                        .foregroundStyle(DirectionCTheme.accent)

                    SixtyBarMiniProgressStrip(progress: coordinator.overallProgressFraction)
                        .frame(width: 280, height: 14)
                        .padding(.top, 2)

                    if coordinator.escapeProgress.isHolding || coordinator.escapeProgress.elapsedSeconds > 0 {
                        HStack(spacing: 10) {
                            EmergencyTickRing(progress: coordinator.escapeProgress)
                                .frame(width: 20, height: 20)

                            Text(
                                "Emergency hold: \(coordinator.escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1)))s / \(Int(coordinator.escapeProgress.requiredSeconds))s"
                            )
                            .font(DirectionCTheme.mono(12, weight: .medium))
                            .foregroundStyle(DirectionCTheme.caution)
                        }
                        .padding(.top, 8)
                    }
                }

                Text("ACTIVE ON YOUR PRIMARY DISPLAY")
                    .font(DirectionCTheme.body(10.5, weight: .semibold))
                    .tracking(1.8)
                    .foregroundStyle(DirectionCTheme.tertiaryText)
                    .padding(.top, 8)
            }
            .padding(48)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Top Header Bar

private struct LockOverlayHeaderBar: View {
    let coordinator: AppSessionCoordinator
    let railWidth: CGFloat
    let gutter: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: gutter) {
            // Left brand & stage mark aligned with station rail.
            VStack(alignment: .leading, spacing: 6) {
                Text("CALILOCK")
                    .font(DirectionCTheme.displayHeavy(20))
                    .tracking(1.5)
                    .foregroundStyle(DirectionCTheme.bone)

                Text(
                    "STAGE \(coordinator.profile.currentStage.rawValue) · \(coordinator.profile.currentStage.displayName.uppercased())"
                )
                .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                .tracking(1.7)
                .foregroundStyle(DirectionCTheme.secondaryText)
            }
            .frame(width: railWidth, alignment: .leading)

            // Center calm, non-coercive two-tone framing message.
            twoToneFramingHeading
                .frame(maxWidth: 560, alignment: .leading)

            Spacer(minLength: 16)

            // Right 4-metric live sensor bar.
            HybridSensorTelemetryStrip(
                watchState: coordinator.watchConnectionState,
                latestWatch: coordinator.latestWatchSample,
                fusionSnapshot: coordinator.latestFusionSnapshot,
                exercise: coordinator.currentExercise,
                overlayFrame: coordinator.latestVisionFrame,
                thermalMode: coordinator.cameraThermalMode,
                cameraErrorMessage: coordinator.cameraErrorMessage
            )
        }
    }

    private var twoToneFramingHeading: some View {
        let raw = resolvedFramingText
        let split = splitFramingSentences(raw)
        return (
            Text(split.lead)
                .font(DirectionCTheme.body(18.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.bone)
            + Text(split.tail)
                .font(DirectionCTheme.body(18.5, weight: .regular))
                .foregroundStyle(DirectionCTheme.secondaryText)
        )
        .lineSpacing(2)
        .lineLimit(3)
        .minimumScaleFactor(0.75)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var resolvedFramingText: String {
        if let framing = coordinator.activePlan?.framingMessage, !framing.isEmpty {
            return framing
        }
        let mins = coordinator.profile.currentStage.anchorDurationMinutes
        let stage = coordinator.profile.currentStage.displayName
        return "Your \(mins)-min \(stage) reset is ready. Move the way your body wants today."
    }

    private func splitFramingSentences(_ message: String) -> (lead: String, tail: String) {
        if let range = message.range(of: ". ") {
            let lead = String(message[..<range.upperBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(message[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (lead, tail.isEmpty ? "" : " \(tail)")
        }
        if let range = message.range(of: " — ") {
            let lead = String(message[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(message[range.lowerBound...])
            return (lead, tail)
        }
        return (message, "")
    }
}

private struct HybridSensorTelemetryStrip: View {
    let watchState: WatchConnectionState
    let latestWatch: WatchTelemetrySample?
    let fusionSnapshot: FusionSnapshot?
    let exercise: ExerciseSpec?
    let overlayFrame: VisionOverlayFrame?
    let thermalMode: CameraThermalMode
    let cameraErrorMessage: String?

    var body: some View {
        let blend = SensorBlendRatio.compute(snapshot: fusionSnapshot, exercise: exercise)
        let activeThermal = overlayFrame?.thermalMode ?? thermalMode
        let liveFPS = overlayFrame?.currentFPS ?? activeThermal.targetFPS

        HStack(alignment: .top, spacing: 26) {
            // 1. WATCH
            telemetryMetric(label: "WATCH") {
                let watchLive = isWatchStreamFresh
                HStack(alignment: .center, spacing: 6) {
                    Circle()
                        .fill(watchDotColor)
                        .frame(width: 8, height: 8)

                    if watchLive, let watch = latestWatch, watch.heartRateBPM.isFinite, watch.heartRateBPM > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(Int(watch.heartRateBPM.rounded()))")
                                .font(DirectionCTheme.displayBold(26).monospacedDigit())
                                .foregroundStyle(DirectionCTheme.bone)
                            Text("BPM")
                                .font(DirectionCTheme.body(10.5, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(DirectionCTheme.secondaryText)
                        }
                    } else {
                        Text(watchCompactStatus)
                            .font(DirectionCTheme.displayBold(22))
                            .foregroundStyle(DirectionCTheme.tertiaryText)
                    }
                }
            }

            // 2. VERIFIED
            telemetryMetric(label: "VERIFIED") {
                if let snapshot = fusionSnapshot {
                    let pct = Int((snapshot.rollingAverageScore * 100.0).rounded())
                    let isSpoof = snapshot.isStationaryHRSpoofSuspected
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(pct)")
                            .font(DirectionCTheme.displayBold(26).monospacedDigit())
                            .foregroundStyle(isSpoof ? DirectionCTheme.caution : DirectionCTheme.bone)
                        Text("%")
                            .font(DirectionCTheme.body(11, weight: .semibold))
                            .foregroundStyle(DirectionCTheme.secondaryText)
                    }
                } else {
                    Text("--")
                        .font(DirectionCTheme.displayBold(26).monospacedDigit())
                        .foregroundStyle(DirectionCTheme.tertiaryText)
                }
            }

            // 3. BLEND
            telemetryMetric(label: "BLEND") {
                VStack(alignment: .leading, spacing: 5) {
                    SensorBlendBar(ratio: blend)
                        .frame(width: 92, height: 8)
                        .padding(.top, 3)

                    Text(blend.compactLabel)
                        .font(DirectionCTheme.mono(9.5, weight: .medium))
                        .tracking(0.6)
                        .foregroundStyle(
                            blend.isDegradedOffline ? DirectionCTheme.caution : DirectionCTheme.secondaryText
                        )
                }
            }

            // 4. CAMERA
            telemetryMetric(label: "CAMERA") {
                VStack(alignment: .leading, spacing: 2) {
                    if cameraErrorMessage != nil {
                        Text("OFF")
                            .font(DirectionCTheme.displayBold(24))
                            .foregroundStyle(DirectionCTheme.caution)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(Int(liveFPS.rounded()))")
                                .font(DirectionCTheme.displayBold(26).monospacedDigit())
                                .foregroundStyle(
                                    activeThermal == .throttled8FPS
                                        ? DirectionCTheme.caution
                                        : DirectionCTheme.bone
                                )
                            Text("FPS")
                                .font(DirectionCTheme.body(10.5, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(DirectionCTheme.secondaryText)
                        }

                        if activeThermal == .throttled8FPS {
                            Text("THERMAL")
                                .font(DirectionCTheme.mono(8.5, weight: .semibold))
                                .foregroundStyle(DirectionCTheme.caution)
                        }
                    }
                }
            }
        }
    }

    private func telemetryMetric<Content: View>(
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(DirectionCTheme.body(10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(DirectionCTheme.tertiaryText)
            content()
        }
    }

    private var isWatchStreamFresh: Bool {
        if let mode = fusionSnapshot?.sensorMode {
            return mode == .bothActive || mode == .watchOnly
        }
        return watchState.isConnected || (latestWatch != nil)
    }

    private var watchDotColor: Color {
        guard isWatchStreamFresh else { return DirectionCTheme.tertiaryText }
        if let watch = latestWatch, watch.heartRateBPM.isFinite, watch.heartRateBPM > 0 {
            return DirectionCTheme.accent
        }
        return watchState.isConnected ? DirectionCTheme.accent : DirectionCTheme.tertiaryText
    }

    private var watchCompactStatus: String {
        if let mode = fusionSnapshot?.sensorMode, mode == .poseOnly || mode == .degradedUnavailable {
            return "OFF"
        }
        return switch watchState {
        case .connected: "LIVE"
        case .searching: "SYNC"
        case .disconnected: "OFF"
        case .failed: "ERR"
        }
    }
}

private struct SensorBlendBar: View {
    let ratio: SensorBlendRatio

    var body: some View {
        Canvas { context, size in
            let fullRect = CGRect(origin: .zero, size: size)
            guard !ratio.isDegradedOffline else {
                context.fill(Path(fullRect), with: .color(DirectionCTheme.caution.opacity(0.28)))
                return
            }

            let gap: CGFloat = (ratio.watchPercent > 0 && ratio.posePercent > 0) ? 3.0 : 0.0
            let usableWidth = max(0, size.width - gap)
            let watchWidth = usableWidth * CGFloat(ratio.watchFraction)
            let poseWidth = usableWidth - watchWidth

            if watchWidth > 0 {
                let leftRect = CGRect(x: 0, y: 0, width: watchWidth, height: size.height)
                context.fill(Path(leftRect), with: .color(DirectionCTheme.bone))
            }
            if poseWidth > 0 {
                let rightRect = CGRect(x: watchWidth + gap, y: 0, width: poseWidth, height: size.height)
                context.fill(Path(rightRect), with: .color(DirectionCTheme.track))
            }
        }
    }
}

// MARK: - Left Vertical Station Rail

private struct StationRailView: View {
    let stations: [WorkoutStation]
    let currentIndex: Int

    var body: some View {
        Group {
            if stations.count <= 6 {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                        StationRailRow(
                            index: index,
                            total: stations.count,
                            station: station,
                            state: rowState(for: index)
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                                StationRailRow(
                                    index: index,
                                    total: stations.count,
                                    station: station,
                                    state: rowState(for: index)
                                )
                                .id(station.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: currentIndex) { _, newIndex in
                        guard newIndex >= 0, newIndex < stations.count else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(stations[newIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(.trailing, 14)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(DirectionCTheme.hairline)
                .frame(width: 1)
        }
    }

    private func rowState(for index: Int) -> StationRailRow.RowState {
        if index < currentIndex { return .done }
        if index == currentIndex { return .current }
        return .upcoming
    }
}

private struct StationRailRow: View {
    enum RowState {
        case done
        case current
        case upcoming
    }

    let index: Int
    let total: Int
    let station: WorkoutStation
    let state: RowState

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Rectangle()
                .fill(barColor)
                .frame(width: 3)
                .frame(minHeight: 58, maxHeight: 74)

            VStack(alignment: .leading, spacing: 2) {
                Text(StationHeroMetrics.formattedTwoDigitCount(index + 1))
                    .font(DirectionCTheme.displayHeavy(36).monospacedDigit())
                    .foregroundStyle(numberColor)
                    .lineLimit(1)

                if DirectionCTheme.showRailNames {
                    Text(station.exerciseName)
                        .font(DirectionCTheme.body(12.5, weight: .semibold))
                        .foregroundStyle(nameColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(subtitleText)
                        .font(DirectionCTheme.body(11, weight: .medium))
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                }
            }
        }
    }

    private var barColor: Color {
        switch state {
        case .current: DirectionCTheme.accent
        case .done: DirectionCTheme.secondaryText
        case .upcoming: DirectionCTheme.track
        }
    }

    private var numberColor: Color {
        switch state {
        case .current: DirectionCTheme.accent
        case .done: DirectionCTheme.secondaryText
        case .upcoming: DirectionCTheme.tertiaryText
        }
    }

    private var nameColor: Color {
        switch state {
        case .current: DirectionCTheme.bone
        case .done: DirectionCTheme.secondaryText
        case .upcoming: DirectionCTheme.tertiaryText
        }
    }

    private var subtitleColor: Color {
        switch state {
        case .current: DirectionCTheme.bone
        case .done, .upcoming: DirectionCTheme.tertiaryText
        }
    }

    private var subtitleText: String {
        switch state {
        case .done:
            return "Completed ✓"
        case .current:
            return "Now · \(index + 1) of \(total)"
        case .upcoming:
            return station.pattern.displayName
        }
    }
}

// MARK: - Center-Left Exercise Brief & Hero Counter

private struct ExerciseBriefHeroColumn: View {
    let coordinator: AppSessionCoordinator
    let hasCaution: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            metadataOverline

            PosterCondensedHeadline(
                text: (coordinator.currentStation?.exerciseName ?? "Movement Reset").uppercased()
            )

            heroMetricRow
                .padding(.top, 8)

            Spacer(minLength: 0)
        }
    }

    private var metadataOverline: some View {
        HStack(spacing: 8) {
            Text(coordinator.stationPhase.displayName.uppercased())
                .font(DirectionCTheme.body(11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(
                    coordinator.stationPhase == .work
                        ? DirectionCTheme.accent
                        : DirectionCTheme.bone
                )

            if let station = coordinator.currentStation {
                let total = max(1, coordinator.totalStationsCount)
                let currentNum = min(total, coordinator.currentStationIndex + 1)
                Text(
                    "\(station.pattern.displayName.uppercased()) · TIER \(station.tier) · STATION \(currentNum) OF \(total)"
                )
                .font(DirectionCTheme.body(11, weight: .semibold).monospacedDigit())
                .tracking(1.5)
                .foregroundStyle(DirectionCTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }

    @ViewBuilder
    private var heroMetricRow: some View {
        let mode = coordinator.currentExercise?.visionSpec.trackingMode ?? .isotonicRep
        let poseResult = coordinator.latestVisionFrame?.poseResult
        let stationWorkSec = coordinator.currentStation?.workSeconds ?? 30
        let metricColor = hasCaution ? DirectionCTheme.caution : DirectionCTheme.accent

        switch mode {
        case .isotonicRep:
            let reps = poseResult?.repCount ?? 0
            let targetReps = StationHeroMetrics.targetRepCount(for: stationWorkSec)
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text(StationHeroMetrics.formattedTwoDigitCount(reps))
                    .font(DirectionCTheme.displayHeavy(180).monospacedDigit())
                    .foregroundStyle(metricColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)

                VStack(alignment: .leading, spacing: 5) {
                    Text("/\(targetReps) REPS")
                        .font(DirectionCTheme.displayBold(24).monospacedDigit())
                        .tracking(0.6)
                        .foregroundStyle(DirectionCTheme.bone)
                    Text(
                        coordinator.usedActiveRecoverySwapInCurrentSession
                            ? "Gentle mobility · easy pace"
                            : "Leave 2–3 in the tank"
                    )
                    .font(DirectionCTheme.body(13))
                    .foregroundStyle(DirectionCTheme.secondaryText)
                }
                .padding(.bottom, 10)
            }

        case .isometricHold:
            let holdSec = Int((poseResult?.validHoldSeconds ?? 0).rounded())
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text("\(holdSec)s")
                    .font(DirectionCTheme.displayHeavy(162).monospacedDigit())
                    .foregroundStyle(metricColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)

                VStack(alignment: .leading, spacing: 5) {
                    Text("/\(stationWorkSec)S HOLD")
                        .font(DirectionCTheme.displayBold(24).monospacedDigit())
                        .tracking(0.6)
                        .foregroundStyle(DirectionCTheme.bone)
                    Text("Smooth nasal breathing")
                        .font(DirectionCTheme.body(13))
                        .foregroundStyle(DirectionCTheme.secondaryText)
                }
                .padding(.bottom, 10)
            }

        case .rhythmicCadence:
            let cadence = Int((poseResult?.cadenceCyclesPerMinute ?? 0).rounded())
            let targetCPM = Int((coordinator.currentExercise?.visionSpec.targetCadenceCyclesPerMin ?? 60).rounded())
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text(StationHeroMetrics.formattedTwoDigitCount(cadence))
                    .font(DirectionCTheme.displayHeavy(176).monospacedDigit())
                    .foregroundStyle(metricColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)

                VStack(alignment: .leading, spacing: 5) {
                    Text("/\(targetCPM) CPM")
                        .font(DirectionCTheme.displayBold(24).monospacedDigit())
                        .tracking(0.6)
                        .foregroundStyle(DirectionCTheme.bone)
                    Text("Steady rhythm · quiet feet")
                        .font(DirectionCTheme.body(13))
                        .foregroundStyle(DirectionCTheme.secondaryText)
                }
                .padding(.bottom, 10)
            }
        }
    }
}

// MARK: - Tight Poster Condensed Headline

/// Renders uppercase condensed poster exercise headlines with authentic Direction C ~0.86 line-height
/// (working around SwiftUI macOS `Text.lineSpacing` clamping negative values).
private struct PosterCondensedHeadline: View {
    let text: String

    var body: some View {
        let lines = Self.wrapPosterLines(text)
        let fontSize: CGFloat = lines.count >= 3 ? 74 : 80
        VStack(alignment: .leading, spacing: -20) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(DirectionCTheme.displayHeavy(fontSize))
                    .foregroundStyle(DirectionCTheme.bone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
        }
        .padding(.vertical, -8)
    }

    private static func wrapPosterLines(_ input: String) -> [String] {
        let words = input.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [input] }

        // Split hyphenated lead tokens if they are long (e.g. "CHAIR-ASSISTED" -> "CHAIR-", "ASSISTED").
        var tokens: [String] = []
        for word in words {
            if word.count >= 12, let dashIdx = word.firstIndex(of: "-") {
                let head = String(word[...dashIdx])
                let tail = String(word[word.index(after: dashIdx)...])
                tokens.append(head)
                if !tail.isEmpty { tokens.append(tail) }
            } else {
                tokens.append(word)
            }
        }

        let maxCharsPerLine = 12
        var lines: [String] = []
        var current = ""

        for token in tokens {
            if current.isEmpty {
                current = token
            } else if current.count + 1 + token.count <= maxCharsPerLine {
                current += " " + token
            } else {
                lines.append(current)
                current = token
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }

        // Collapse beyond 3 lines into the final line so headlines stay cleanly bounded.
        if lines.count > 3 {
            let head = Array(lines.prefix(2))
            let tail = lines.dropFirst(2).joined(separator: " ")
            return head + [tail]
        }
        return lines
    }
}

// MARK: - Right Side Form & Target-Range Column

private struct FormAndTargetRangeColumn: View {
    let coordinator: AppSessionCoordinator
    let hasActiveFault: Bool
    let hasSpoofCaution: Bool

    var body: some View {
        let range = JointAngleTargetRange.from(spec: coordinator.currentExercise?.visionSpec)
        let measuredAngle = coordinator.latestVisionFrame?.primaryAngleDeg
        let angleAccent = hasActiveFault ? DirectionCTheme.caution : DirectionCTheme.accent

        VStack(alignment: .leading, spacing: 0) {
            // Giant live joint angle readout.
            Text(formattedAngle(measuredAngle))
                .font(DirectionCTheme.displayHeavy(118).monospacedDigit())
                .foregroundStyle(measuredAngle != nil ? angleAccent : DirectionCTheme.tertiaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.vertical, -14)

            Text("\(range.jointLabel) · \(range.targetSubtitle)")
                .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                .tracking(1.5)
                .foregroundStyle(DirectionCTheme.secondaryText)
                .padding(.top, 10)

            JointAngleRangeGauge(
                range: range,
                measuredAngleDeg: measuredAngle,
                accentColor: angleAccent
            )
            .frame(height: 34)
            .padding(.top, 12)

            // Active form-fault callout OR crisp coaching cue + framing cue.
            guidanceBlock
                .padding(.top, 22)

            Spacer(minLength: 14)

            // Graceful sensor-dropout / degraded status banner when Watch or Camera is offline.
            if let sensorBanner = resolvedSensorBanner {
                SensorDropoutNoticeCard(
                    title: sensorBanner.title,
                    detail: sensorBanner.detail,
                    isDegraded: sensorBanner.isDegraded
                )
            }
        }
    }

    @ViewBuilder
    private var guidanceBlock: some View {
        if let fault = coordinator.latestVisionFrame?.activeFaults.first {
            DirectionCCalloutBlock(
                accent: DirectionCTheme.caution,
                title: "FORM ADJUSTMENT",
                detail: fault.faultCue
            )
        } else if hasSpoofCaution {
            DirectionCCalloutBlock(
                accent: DirectionCTheme.caution,
                title: "MOVEMENT NEEDED",
                detail: "Your wrist appears stationary — keep moving smoothly to verify effort."
            )
        } else if coordinator.stationPhase == .rest {
            DirectionCCalloutBlock(
                accent: DirectionCTheme.accent,
                title: "CATCH YOUR BREATH",
                detail: coordinator.nextStation.map { "Prepare for \($0.exerciseName)." }
                    ?? "Final recovery breath before unlocking your screen."
            )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let primaryCue = coordinator.currentExercise?.coaching.cues.first, !primaryCue.isEmpty {
                    Text(primaryCue)
                        .font(DirectionCTheme.body(16, weight: .medium))
                        .foregroundStyle(DirectionCTheme.bone)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let framingCue = coordinator.currentExercise?.coaching.framingCue, !framingCue.isEmpty {
                    Text(framingCue)
                        .font(DirectionCTheme.body(13))
                        .foregroundStyle(DirectionCTheme.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var resolvedSensorBanner: (title: String, detail: String, isDegraded: Bool)? {
        if let banner = coordinator.latestFusionSnapshot?.statusBanner, !banner.isEmpty {
            let degraded = (coordinator.latestFusionSnapshot?.sensorMode == .degradedUnavailable)
            return (
                title: degraded ? "SENSORS STANDBY" : "SINGLE-SENSOR MODE",
                detail: banner,
                isDegraded: degraded
            )
        }
        if let cameraError = coordinator.cameraErrorMessage, !cameraError.isEmpty {
            return (
                title: "CAMERA UNAVAILABLE",
                detail: cameraError,
                isDegraded: true
            )
        }
        return nil
    }

    private func formattedAngle(_ angle: Double?) -> String {
        guard let angle, angle.isFinite else { return "--°" }
        return "\(Int(angle.rounded()))°"
    }
}

private struct JointAngleRangeGauge: View {
    let range: JointAngleTargetRange
    let measuredAngleDeg: Double?
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            guard size.width > 20 else { return }
            let baselineY: CGFloat = 17.0
            let tickCount = 12

            // 13 precision ruler ticks alternating tall and short.
            for idx in 0...tickCount {
                let x = (CGFloat(idx) / CGFloat(tickCount)) * size.width
                let isMajor = (idx % 2 == 0)
                let topY: CGFloat = isMajor ? 5.0 : 11.0
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: topY))
                tick.addLine(to: CGPoint(x: x, y: baselineY))
                context.stroke(tick, with: .color(DirectionCTheme.tertiaryText), lineWidth: 1.0)
            }

            // Shaded target zone bar below baseline.
            let zoneX = CGFloat(range.normalizedTargetStart) * size.width
            let zoneW = CGFloat(range.normalizedTargetWidth) * size.width
            let zoneRect = CGRect(x: zoneX, y: baselineY, width: zoneW, height: 4.0)
            context.fill(Path(zoneRect), with: .color(DirectionCTheme.bone.opacity(0.50)))

            // Horizontal baseline rule.
            var base = Path()
            base.move(to: CGPoint(x: 0, y: baselineY))
            base.addLine(to: CGPoint(x: size.width, y: baselineY))
            context.stroke(base, with: .color(DirectionCTheme.tertiaryText), lineWidth: 1.0)

            // Live marker downward triangle arrow.
            if let angle = measuredAngleDeg, angle.isFinite {
                let markerX = min(size.width - 5, max(5, CGFloat(range.normalizedPosition(for: angle)) * size.width))
                var arrow = Path()
                arrow.move(to: CGPoint(x: markerX, y: baselineY - 2.0))
                arrow.addLine(to: CGPoint(x: markerX - 5.0, y: baselineY - 11.0))
                arrow.addLine(to: CGPoint(x: markerX + 5.0, y: baselineY - 11.0))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(accentColor))
            }

            // Min & Max mono scale labels.
            let minLabel = Text("\(Int(range.scaleMinDeg.rounded()))°")
                .font(DirectionCTheme.mono(9.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.secondaryText)
            let maxLabel = Text("\(Int(range.scaleMaxDeg.rounded()))°")
                .font(DirectionCTheme.mono(9.5, weight: .medium))
                .foregroundStyle(DirectionCTheme.secondaryText)

            context.draw(context.resolve(minLabel), at: CGPoint(x: 0, y: 31), anchor: .bottomLeading)
            context.draw(context.resolve(maxLabel), at: CGPoint(x: size.width, y: 31), anchor: .bottomTrailing)
        }
    }
}

private struct DirectionCCalloutBlock: View {
    let accent: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle()
                .fill(accent)
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(DirectionCTheme.body(10, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(accent)

                Text(detail)
                    .font(DirectionCTheme.body(15, weight: .medium))
                    .foregroundStyle(DirectionCTheme.bone)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SensorDropoutNoticeCard: View {
    let title: String
    let detail: String
    let isDegraded: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(isDegraded ? DirectionCTheme.caution : DirectionCTheme.secondaryText)
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DirectionCTheme.body(9.5, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(isDegraded ? DirectionCTheme.caution : DirectionCTheme.secondaryText)

                Text(detail)
                    .font(DirectionCTheme.body(12))
                    .foregroundStyle(DirectionCTheme.bone.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DirectionCTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}

// MARK: - Full-Width Bottom 60-Bar Timing Strip

private struct WorkRestTimelineStrip: View {
    let coordinator: AppSessionCoordinator
    let railWidth: CGFloat
    let gutter: CGFloat

    var body: some View {
        let station = coordinator.currentStation
        let workSec = station?.workSeconds ?? 30
        let restSec = station?.restSeconds ?? 30
        let timeline = SixtyBarTimelineModel(
            workSeconds: workSec,
            restSeconds: restSec,
            phase: coordinator.stationPhase,
            phaseProgress: coordinator.currentRingProgressFraction
        )

        HStack(alignment: .bottom, spacing: gutter) {
            // Left giant remaining clock aligned under station rail.
            VStack(alignment: .leading, spacing: 0) {
                Text(AppSessionCoordinator.formatDuration(coordinator.phaseRemainingSeconds))
                    .font(DirectionCTheme.displayHeavy(74).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.bone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .padding(.vertical, -10)

                Text(coordinator.stationPhase == .work ? "WORK LEFT" : "REST LEFT")
                    .font(DirectionCTheme.body(10, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(DirectionCTheme.secondaryText)
                    .padding(.top, 4)
            }
            .frame(width: railWidth, alignment: .leading)

            // Right full-width 60-bar timeline + labels.
            VStack(alignment: .leading, spacing: 6) {
                TimelineStripLabelsRow(
                    workSeconds: workSec,
                    restSeconds: restSec,
                    phase: coordinator.stationPhase,
                    restSplitFraction: timeline.restSplitFraction,
                    nextStationLabel: nextStationCallout
                )
                .frame(height: 16)

                SixtyBarCanvas(model: timeline)
                    .frame(height: 34)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
        }
    }

    private var nextStationCallout: String {
        guard let next = coordinator.nextStation else {
            return "FINAL STATION · UNLOCKING NEXT →"
        }
        let nextIndex = StationHeroMetrics.formattedTwoDigitCount(coordinator.currentStationIndex + 2)
        return "THEN \(nextIndex) \(next.exerciseName.uppercased()) →"
    }
}

private struct TimelineStripLabelsRow: View {
    let workSeconds: Int
    let restSeconds: Int
    let phase: StationPhase
    let restSplitFraction: Double
    let nextStationLabel: String

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Text("WORK · \(workSeconds) S")
                    .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                    .tracking(1.4)
                    .foregroundStyle(phase == .work ? DirectionCTheme.accent : DirectionCTheme.secondaryText)

                if restSeconds > 0 {
                    Text("REST · \(restSeconds) S")
                        .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                        .tracking(1.4)
                        .foregroundStyle(phase == .rest ? DirectionCTheme.accent : DirectionCTheme.secondaryText)
                        .offset(x: min(max(0, geo.size.width * CGFloat(restSplitFraction)), max(0, geo.size.width - 240)))
                }

                HStack {
                    Spacer(minLength: 0)
                    Text(nextStationLabel)
                        .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                        .tracking(1.3)
                        .foregroundStyle(DirectionCTheme.bone)
                        .lineLimit(1)
                }
            }
        }
    }
}

private struct SixtyBarCanvas: View {
    let model: SixtyBarTimelineModel

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let total = model.states.count
            guard total > 0 else { return }

            let step = size.width / CGFloat(total)
            let barWidth = max(2.0, step * 0.68)

            for (index, state) in model.states.enumerated() {
                let x = CGFloat(index) * step
                let rect = CGRect(x: x, y: 0, width: barWidth, height: size.height)

                switch state {
                case .done:
                    context.fill(Path(rect), with: .color(DirectionCTheme.accent))
                case .current:
                    let insetRect = rect.insetBy(dx: 1.0, dy: 1.0)
                    context.stroke(Path(insetRect), with: .color(DirectionCTheme.accent), lineWidth: 2.0)
                case .workRemaining:
                    context.fill(Path(rect), with: .color(DirectionCTheme.bone.opacity(0.32)))
                case .restRemaining:
                    context.fill(Path(rect), with: .color(DirectionCTheme.bone.opacity(0.10)))
                }
            }
        }
    }
}

private struct SixtyBarMiniProgressStrip: View {
    let progress: Double

    var body: some View {
        let model = SixtyBarTimelineModel(
            workSeconds: 60,
            restSeconds: 0,
            phase: .work,
            phaseProgress: progress
        )
        SixtyBarCanvas(model: model)
    }
}

// MARK: - Bottom Agency Controls & Emergency Safety Dock

private struct EnvironmentModeToggle: View {
    let selectedMode: WorkoutEnvironmentMode
    let onSelect: (WorkoutEnvironmentMode) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkoutEnvironmentMode.allCases, id: \.self) { mode in
                let isSelected = (mode == selectedMode)
                Button {
                    onSelect(mode)
                } label: {
                    Text(mode.displayName)
                        .font(DirectionCTheme.body(13, weight: .semibold))
                        .foregroundStyle(isSelected ? DirectionCTheme.background : DirectionCTheme.secondaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(isSelected ? DirectionCTheme.bone : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .clipShape(.rect(cornerRadius: 4))
        .overlay {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(DirectionCTheme.controlBorder, lineWidth: 1)
        }
    }
}

private struct ActiveRecoverySwapButton: View {
    let isAlreadyActive: Bool
    let onSwap: () -> Void

    var body: some View {
        Button(action: onSwap) {
            Group {
                if isAlreadyActive {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                        Text("Active Recovery active · gentle mobility unlocks screen")
                            .font(DirectionCTheme.body(13, weight: .semibold))
                    }
                    .foregroundStyle(DirectionCTheme.accent)
                } else {
                    HStack(spacing: 4) {
                        Text("Sore / low energy?")
                            .font(DirectionCTheme.body(13))
                            .foregroundStyle(DirectionCTheme.secondaryText)
                        Text("Swap to Active Recovery")
                            .font(DirectionCTheme.body(13, weight: .bold))
                            .foregroundStyle(DirectionCTheme.bone)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                isAlreadyActive ? DirectionCTheme.elevatedSurface : Color.clear,
                in: RoundedRectangle(cornerRadius: 4)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(
                        isAlreadyActive ? DirectionCTheme.accent.opacity(0.45) : DirectionCTheme.controlBorder,
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAlreadyActive)
    }
}

private struct EmergencySafetyCluster: View {
    let escapeProgress: EmergencyEscapeProgress
    let isPhraseDrawerOpen: Bool
    let onTogglePhraseDrawer: () -> Void

    var body: some View {
        let isHolding = escapeProgress.isHolding || escapeProgress.elapsedSeconds > 0

        HStack(alignment: .center, spacing: 18) {
            HStack(spacing: 8) {
                EmergencyTickRing(progress: escapeProgress)
                    .frame(width: 20, height: 20)

                if isHolding {
                    Text(
                        "Holding \(escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1)))s / \(Int(escapeProgress.requiredSeconds))s"
                    )
                    .font(DirectionCTheme.mono(11.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.caution)
                } else {
                    HStack(spacing: 5) {
                        Text("Hold")
                            .font(DirectionCTheme.body(11.5))
                            .foregroundStyle(DirectionCTheme.tertiaryText)
                        Text("⌃⌥⌘⎋")
                            .font(DirectionCTheme.body(11.5, weight: .medium))
                            .tracking(1.2)
                            .foregroundStyle(DirectionCTheme.secondaryText)
                        Text("15 s")
                            .font(DirectionCTheme.body(11.5).monospacedDigit())
                            .foregroundStyle(DirectionCTheme.tertiaryText)
                    }
                }
            }

            Button(action: onTogglePhraseDrawer) {
                Text(isPhraseDrawerOpen ? "Hide phrase" : "Recovery phrase")
                    .font(DirectionCTheme.body(11.5))
                    .foregroundStyle(DirectionCTheme.secondaryText)
                    .underline(true, color: DirectionCTheme.tertiaryText)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// 15-tick circular hold ring matching Direction C's radial emergency indicator (`#FF5A36` coral ticks as hold fills).
private struct EmergencyTickRing: View {
    let progress: EmergencyEscapeProgress

    var body: some View {
        let litCount = EmergencyHoldRingMetrics.litTickCount(for: progress)
        let total = EmergencyHoldRingMetrics.totalTicks

        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let outerR = min(size.width, size.height) * 0.48
            let innerR = outerR * 0.56

            for index in 0..<total {
                // Start at 12 o'clock (-pi/2) and advance clockwise.
                let theta = -CGFloat.pi * 0.5 + (CGFloat(index) / CGFloat(total)) * 2.0 * .pi
                let p1 = CGPoint(x: center.x + cos(theta) * innerR, y: center.y + sin(theta) * innerR)
                let p2 = CGPoint(x: center.x + cos(theta) * outerR, y: center.y + sin(theta) * outerR)

                var tick = Path()
                tick.move(to: p1)
                tick.addLine(to: p2)

                let isLit = index < litCount
                let color: Color = isLit
                    ? DirectionCTheme.caution
                    : (litCount > 0 ? DirectionCTheme.tertiaryText.opacity(0.45) : DirectionCTheme.tertiaryText)
                context.stroke(
                    tick,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: isLit ? 1.8 : 1.2, lineCap: .round)
                )
            }
        }
    }
}

// MARK: - Inline Drawers (Stage 3/4 Strict Override & Recovery Phrase)

private struct StrictDebtOverrideDrawer: View {
    @Binding var reason: String
    let isHolding: Bool
    let elapsedSeconds: Double
    let requiredSeconds: Double
    let onBeginHold: (Double) -> Void
    let onCancelHold: () -> Void
    let onClose: () -> Void

    var body: some View {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("STRICT DEBT OVERRIDE (+2 MIN DEBT · REASON & \(Int(requiredSeconds))S HOLD REQUIRED)")
                    .font(DirectionCTheme.body(10, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(DirectionCTheme.caution)
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(.plain)
                    .font(DirectionCTheme.body(11.5))
                    .foregroundStyle(DirectionCTheme.secondaryText)
            }

            HStack(spacing: 12) {
                TextField("Brief reason (e.g. urgent production incident)", text: $reason)
                    .textFieldStyle(.plain)
                    .font(DirectionCTheme.body(12.5))
                    .foregroundStyle(DirectionCTheme.bone)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DirectionCTheme.background, in: RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                    }

                Text(
                    isHolding
                        ? "Holding… \(elapsedSeconds, format: .number.precision(.fractionLength(1)))s / \(Int(requiredSeconds))s"
                        : "Press & hold \(Int(requiredSeconds))s to borrow 15m"
                )
                .font(DirectionCTheme.body(12, weight: .semibold).monospacedDigit())
                .foregroundStyle(trimmedReason.isEmpty ? DirectionCTheme.tertiaryText : DirectionCTheme.caution)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(DirectionCTheme.controlWell, in: RoundedRectangle(cornerRadius: 4))
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(
                            trimmedReason.isEmpty
                                ? DirectionCTheme.hairline
                                : DirectionCTheme.caution.opacity(0.55),
                            lineWidth: 1
                        )
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !trimmedReason.isEmpty, !isHolding else { return }
                            onBeginHold(requiredSeconds)
                        }
                        .onEnded { _ in
                            onCancelHold()
                        }
                )
            }

            if isHolding {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(DirectionCTheme.track)
                        Rectangle()
                            .fill(DirectionCTheme.caution)
                            .frame(width: geo.size.width * min(1.0, max(0.0, elapsedSeconds / max(1.0, requiredSeconds))))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(12)
        .background(DirectionCTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.caution.opacity(0.35), lineWidth: 1)
        }
    }
}

private struct RecoveryPhraseDrawer: View {
    @Binding var phraseInput: String
    let errorMessage: String?
    let onSubmit: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("EMERGENCY RECOVERY PHRASE")
                    .font(DirectionCTheme.body(10, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(DirectionCTheme.secondaryText)
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(.plain)
                    .font(DirectionCTheme.body(11.5))
                    .foregroundStyle(DirectionCTheme.secondaryText)
            }

            HStack(spacing: 10) {
                TextField("Enter 32-character recovery phrase", text: $phraseInput)
                    .textFieldStyle(.plain)
                    .font(DirectionCTheme.mono(12, weight: .medium))
                    .foregroundStyle(DirectionCTheme.bone)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DirectionCTheme.background, in: RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
                    }
                    .onSubmit(onSubmit)

                Button("Unlock", action: onSubmit)
                    .buttonStyle(.plain)
                    .font(DirectionCTheme.body(12.5, weight: .semibold))
                    .foregroundStyle(DirectionCTheme.background)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(DirectionCTheme.bone, in: RoundedRectangle(cornerRadius: 4))
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(DirectionCTheme.body(11.5))
                    .foregroundStyle(DirectionCTheme.caution)
            }
        }
        .padding(12)
        .background(DirectionCTheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(DirectionCTheme.hairline, lineWidth: 1)
        }
    }
}
