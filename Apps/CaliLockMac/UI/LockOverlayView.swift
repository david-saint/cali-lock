import AppKit
import CaliLockCore
import SwiftUI

// MARK: - Warm Editorial Palette

/// Shared warm, calm editorial macOS palette for CaliLock.
/// Deliberately avoids cold dark-blue/indigo tones, purple gradients, and neon borders.
enum CaliLockPalette {
    /// Deep warm obsidian (`#161513`).
    static let background = Color(red: 22.0 / 255.0, green: 21.0 / 255.0, blue: 19.0 / 255.0)
    /// Warm stone charcoal surface (`#1F1D1A`).
    static let surface = Color(red: 31.0 / 255.0, green: 29.0 / 255.0, blue: 26.0 / 255.0)
    /// Subtle warm charcoal control well (`#292622`).
    static let elevatedControl = Color(red: 41.0 / 255.0, green: 38.0 / 255.0, blue: 34.0 / 255.0)
    /// Warm alabaster ivory primary text (`#F5F1EA`).
    static let primaryText = Color(red: 245.0 / 255.0, green: 241.0 / 255.0, blue: 234.0 / 255.0)
    /// Warm stone secondary text (`#A69E92`).
    static let secondaryText = Color(red: 166.0 / 255.0, green: 158.0 / 255.0, blue: 146.0 / 255.0)
    /// Muted stone tertiary text (`#787168`).
    static let tertiaryText = Color(red: 120.0 / 255.0, green: 113.0 / 255.0, blue: 104.0 / 255.0)
    /// Sage / moss green verified-progress accent for dark obsidian surfaces (`#7CA982`).
    static let verified = Color(red: 124.0 / 255.0, green: 169.0 / 255.0, blue: 130.0 / 255.0)
    /// Terracotta amber gentle caution accent for dark obsidian surfaces (`#D4845A`).
    static let caution = Color(red: 212.0 / 255.0, green: 132.0 / 255.0, blue: 90.0 / 255.0)
    /// Appearance-adaptive verified sage (deep forest sage in Light mode, luminous sage in Dark mode).
    static let adaptiveVerified = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 124.0 / 255.0, green: 169.0 / 255.0, blue: 130.0 / 255.0, alpha: 1.0)
                : NSColor(red: 47.0 / 255.0, green: 102.0 / 255.0, blue: 58.0 / 255.0, alpha: 1.0)
        }
    )
    /// Appearance-adaptive caution terracotta (deep burnt sienna in Light mode, warm terracotta in Dark mode).
    static let adaptiveCaution = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(red: 212.0 / 255.0, green: 132.0 / 255.0, blue: 90.0 / 255.0, alpha: 1.0)
                : NSColor(red: 168.0 / 255.0, green: 74.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0)
        }
    )
    /// Crisp 1pt hairline divider (`#F5F1EA` at 12% opacity).
    static let hairline = Color(red: 245.0 / 255.0, green: 241.0 / 255.0, blue: 234.0 / 255.0).opacity(0.12)
}

// MARK: - Primary Display Lock Overlay

/// Calm, full-screen two-column workout view hosted on the primary display while locked.
public struct LockOverlayView: View {
    private let coordinator: AppSessionCoordinator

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
            CaliLockPalette.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                LockOverlayHeaderBar(coordinator: coordinator)
                    .padding(.bottom, 22)

                HairlineRule()

                HStack(alignment: .center, spacing: 52) {
                    leftSensorColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    rightCoachingColumn
                        .frame(minWidth: 360, idealWidth: 440, maxWidth: 490, maxHeight: .infinity, alignment: .leading)
                }
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HairlineRule()

                LockOverlayEmergencyFooter(
                    escapeProgress: coordinator.escapeProgress,
                    recoveryPhraseError: coordinator.recoveryPhraseError,
                    showRecoveryPhraseField: $showRecoveryPhraseField,
                    recoveryPhraseInput: $recoveryPhraseInput,
                    onSubmitPhrase: handleSubmitRecoveryPhrase
                )
                .padding(.top, 18)
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 34)
        }
        .preferredColorScheme(.dark)
        .onDisappear {
            cancelStrictOverrideHold()
        }
    }

    // MARK: - Left Column (Camera + Skeleton Protractor + Watch/Sensor Telemetry)

    private var leftSensorColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            CameraSkeletonPreviewView(
                captureSession: coordinator.cameraSession,
                overlayFrame: coordinator.latestVisionFrame,
                showLivePreview: coordinator.preferences.showLiveCameraPreview,
                showSkeletonOverlay: coordinator.preferences.showSkeletonOverlay,
                activeCameraName: coordinator.activeCameraName,
                thermalMode: coordinator.cameraThermalMode,
                errorMessage: coordinator.cameraErrorMessage
            )
            .frame(maxWidth: .infinity, minHeight: 320, maxHeight: 540)

            VStack(alignment: .leading, spacing: 12) {
                if let framingCue = coordinator.currentExercise?.coaching.framingCue, !framingCue.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                            .padding(.top, 2)

                        Text(framingCue)
                            .font(.system(size: 13.5))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HairlineRule()

                LiveSensorStatusRow(
                    watchState: coordinator.watchConnectionState,
                    latestWatch: coordinator.latestWatchSample,
                    fusionSnapshot: coordinator.latestFusionSnapshot
                )
            }
        }
    }

    // MARK: - Right Column (Editorial Title + Ring + Guidance + Agency Controls)

    private var rightCoachingColumn: some View {
        VStack(alignment: .leading, spacing: 22) {
            exerciseTitleSection

            countdownAndTelemetryRow

            HairlineRule()

            guidanceSection

            HairlineRule()

            agencyControlsSection

            Spacer(minLength: 0)
        }
    }

    private var exerciseTitleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(coordinator.stationPhase.displayName.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(
                        coordinator.stationPhase == .work
                            ? CaliLockPalette.verified
                            : CaliLockPalette.caution
                    )

                if let station = coordinator.currentStation {
                    Text("·")
                        .foregroundStyle(CaliLockPalette.tertiaryText)
                    Text(station.pattern.displayName.uppercased())
                        .font(.system(size: 11, weight: .medium))
                        .tracking(1.2)
                        .foregroundStyle(CaliLockPalette.secondaryText)
                    Text("·")
                        .foregroundStyle(CaliLockPalette.tertiaryText)
                    Text("TIER \(station.tier)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .tracking(1.2)
                        .foregroundStyle(CaliLockPalette.secondaryText)
                }
            }

            Text(coordinator.currentStation?.exerciseName ?? "Movement Reset")
                .font(.system(size: 38, weight: .regular, design: .serif))
                .foregroundStyle(CaliLockPalette.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
        }
    }

    private var countdownAndTelemetryRow: some View {
        HStack(alignment: .center, spacing: 28) {
            VerifiedProgressRing(
                progress: coordinator.currentRingProgressFraction,
                remainingSeconds: coordinator.phaseRemainingSeconds,
                phase: coordinator.stationPhase,
                hasCautionState: hasActiveFormOrSpoofCaution
            )

            VStack(alignment: .leading, spacing: 10) {
                primaryRepOrHoldMetric

                if let angle = coordinator.latestVisionFrame?.primaryAngleDeg, angle.isFinite {
                    HStack(spacing: 6) {
                        Text("Joint angle")
                            .font(.system(size: 12))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                        Text("\(Int(angle.rounded()))°")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(CaliLockPalette.primaryText)
                    }
                }

                if let next = coordinator.nextStation {
                    let isRepeat = next.exerciseId == coordinator.currentStation?.exerciseId
                    HStack(spacing: 6) {
                        Text("Next")
                            .font(.system(size: 12))
                            .foregroundStyle(CaliLockPalette.tertiaryText)
                        Text(isRepeat ? "Set \(next.roundIndex) · \(next.exerciseName)" : next.exerciseName)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var primaryRepOrHoldMetric: some View {
        let mode = coordinator.currentExercise?.visionSpec.trackingMode ?? .isotonicRep
        let poseResult = coordinator.latestVisionFrame?.poseResult

        switch mode {
        case .isotonicRep:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(poseResult?.repCount ?? 0)")
                    .font(.system(size: 32, weight: .light, design: .serif).monospacedDigit())
                    .foregroundStyle(CaliLockPalette.primaryText)
                Text("reps")
                    .font(.system(size: 13.5))
                    .foregroundStyle(CaliLockPalette.secondaryText)
            }

        case .isometricHold:
            let holdSec = Int((poseResult?.validHoldSeconds ?? 0).rounded())
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(holdSec)s")
                    .font(.system(size: 32, weight: .light, design: .serif).monospacedDigit())
                    .foregroundStyle(CaliLockPalette.primaryText)
                Text("verified hold")
                    .font(.system(size: 13.5))
                    .foregroundStyle(CaliLockPalette.secondaryText)
            }

        case .rhythmicCadence:
            let cadence = Int((poseResult?.cadenceCyclesPerMinute ?? 0).rounded())
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(cadence)")
                    .font(.system(size: 32, weight: .light, design: .serif).monospacedDigit())
                    .foregroundStyle(CaliLockPalette.primaryText)
                Text("cycles / min")
                    .font(.system(size: 13.5))
                    .foregroundStyle(CaliLockPalette.secondaryText)
            }
        }
    }

    private var guidanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fault = coordinator.latestVisionFrame?.activeFaults.first {
                EditorialCalloutLine(
                    accent: CaliLockPalette.caution,
                    title: "Form adjustment",
                    detail: fault.faultCue
                )
            } else if coordinator.latestFusionSnapshot?.isStationaryHRSpoofSuspected == true {
                EditorialCalloutLine(
                    accent: CaliLockPalette.caution,
                    title: "Movement needed",
                    detail: "Your wrist appears stationary — keep moving smoothly to verify effort."
                )
            } else if coordinator.stationPhase == .rest {
                EditorialCalloutLine(
                    accent: CaliLockPalette.verified,
                    title: "Catch your breath",
                    detail: coordinator.nextStation.map { "Prepare for \($0.exerciseName)." }
                        ?? "Final recovery breath before completing your session."
                )
            } else if let cues = coordinator.currentExercise?.coaching.cues, !cues.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(cues.prefix(2)), id: \.self) { cue in
                        HStack(alignment: .top, spacing: 10) {
                            Text("—")
                                .font(.system(size: 13))
                                .foregroundStyle(CaliLockPalette.tertiaryText)
                            Text(cue)
                                .font(.system(size: 13.5))
                                .foregroundStyle(CaliLockPalette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var agencyControlsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Floor vs Standing Quiet instant toggle.
            HStack(spacing: 12) {
                Text("Space")
                    .font(.system(size: 12))
                    .foregroundStyle(CaliLockPalette.secondaryText)

                EnvironmentModeToggle(
                    selectedMode: coordinator.environmentMode,
                    onSelect: coordinator.selectEnvironmentMode
                )
            }

            // 1-tap Active Recovery swap.
            Button {
                coordinator.swapToActiveRecovery()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "leaf")
                        .font(.system(size: 12.5))
                    Text(
                        coordinator.usedActiveRecoverySwapInCurrentSession
                            ? "Active Recovery Active — Gentle Mobility Unlocks Screen"
                            : "Sore / Low Energy? Swap to Active Recovery"
                    )
                    .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(
                    coordinator.usedActiveRecoverySwapInCurrentSession
                        ? CaliLockPalette.verified
                        : CaliLockPalette.primaryText
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(CaliLockPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            coordinator.usedActiveRecoverySwapInCurrentSession
                                ? CaliLockPalette.verified.opacity(0.45)
                                : CaliLockPalette.hairline,
                            lineWidth: 1
                        )
                }
            }
            .buttonStyle(.plain)
            .disabled(coordinator.usedActiveRecoverySwapInCurrentSession)

            // Stage-aware Snooze / Exercise Debt control.
            snoozeOrDebtControl

            if let feedback = coordinator.snoozeFeedbackMessage, !feedback.isEmpty {
                Text(feedback)
                    .font(.system(size: 12))
                    .foregroundStyle(CaliLockPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var snoozeOrDebtControl: some View {
        if coordinator.isStrictSnoozeStage {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showStrictOverrideForm.toggle()
                    }
                } label: {
                    HStack {
                        Text("Need a 15-min Debt Override? (+2m Debt · Reason Required)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                        Spacer()
                        Image(systemName: showStrictOverrideForm ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11))
                            .foregroundStyle(CaliLockPalette.tertiaryText)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                if showStrictOverrideForm {
                    let requiredHold = Double(LockPolicyEngine.strictOverrideHoldSeconds)
                    let trimmedReason = strictOverrideReason.trimmingCharacters(in: .whitespacesAndNewlines)

                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Brief reason (e.g. urgent deploy)", text: $strictOverrideReason)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CaliLockPalette.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(CaliLockPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
                            }

                        HStack(spacing: 12) {
                            Text(
                                isHoldingStrictOverride
                                    ? "Holding… \(strictHoldSecondsElapsed, format: .number.precision(.fractionLength(1)))s / \(LockPolicyEngine.strictOverrideHoldSeconds)s"
                                    : "Press & hold \(LockPolicyEngine.strictOverrideHoldSeconds)s to borrow 15m"
                            )
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(trimmedReason.isEmpty ? CaliLockPalette.tertiaryText : CaliLockPalette.caution)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(CaliLockPalette.elevatedControl, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(
                                        trimmedReason.isEmpty
                                            ? CaliLockPalette.hairline
                                            : CaliLockPalette.caution.opacity(0.45),
                                        lineWidth: 1
                                    )
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in
                                        guard !trimmedReason.isEmpty, !isHoldingStrictOverride else { return }
                                        beginStrictOverrideHold(requiredSeconds: requiredHold)
                                    }
                                    .onEnded { _ in
                                        cancelStrictOverrideHold()
                                    }
                            )

                            if isHoldingStrictOverride {
                                SlimProgressBar(
                                    fraction: min(1.0, strictHoldSecondsElapsed / max(1.0, requiredHold)),
                                    width: 96,
                                    height: 3,
                                    tint: CaliLockPalette.caution
                                )
                            }
                        }
                    }
                }
            }
        } else {
            let freeLeft = coordinator.freeSnoozesRemainingToday
            let debt = coordinator.profile.exerciseDebtMinutes
            let maxDebt = coordinator.profile.maxExerciseDebtMinutes
            let label = freeLeft > 0
                ? "Snooze 15 min (\(freeLeft) free left today)"
                : "Borrow 15 min (+2m Exercise Debt · \(debt)/\(maxDebt)m)"

            Button {
                coordinator.requestSnooze(request: .freeOrDebtSnooze)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12))
                    Text(label)
                        .font(.system(size: 12.5).monospacedDigit())
                }
                .foregroundStyle(freeLeft > 0 ? CaliLockPalette.secondaryText : CaliLockPalette.caution)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
    }

    private var hasActiveFormOrSpoofCaution: Bool {
        !(coordinator.latestVisionFrame?.activeFaults.isEmpty ?? true)
            || (coordinator.latestFusionSnapshot?.isStationaryHRSpoofSuspected ?? false)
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

// MARK: - Secondary Display Calm Curtain

/// Ultra-calm obsidian curtain displayed on secondary monitors during an active session.
public struct SecondaryLockCurtainView: View {
    private let coordinator: AppSessionCoordinator?

    public init(coordinator: AppSessionCoordinator?) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            CaliLockPalette.background
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Text("CALILOCK")
                    .font(.system(size: 11, weight: .medium))
                    .tracking(2.6)
                    .foregroundStyle(CaliLockPalette.tertiaryText)

                Text(coordinator?.currentStation?.exerciseName ?? "Movement Reset in Progress")
                    .font(.system(size: 32, weight: .regular, design: .serif))
                    .foregroundStyle(CaliLockPalette.primaryText)

                if let coordinator {
                    Text(AppSessionCoordinator.formatDuration(coordinator.phaseRemainingSeconds))
                        .font(.system(size: 22, weight: .light).monospacedDigit())
                        .foregroundStyle(CaliLockPalette.secondaryText)

                    SlimProgressBar(
                        fraction: coordinator.overallProgressFraction,
                        width: 220,
                        height: 2.5,
                        tint: CaliLockPalette.verified
                    )
                    .padding(.top, 4)

                    if coordinator.escapeProgress.isHolding {
                        Text(
                            "Emergency hold: \(coordinator.escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1)))s / \(Int(coordinator.escapeProgress.requiredSeconds))s"
                        )
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(CaliLockPalette.caution)
                        .padding(.top, 8)
                    }
                }

                Text("Active on your primary display")
                    .font(.system(size: 13))
                    .foregroundStyle(CaliLockPalette.tertiaryText)
                    .padding(.top, 6)
            }
            .padding(48)
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Supporting Editorial Subviews

private struct HairlineRule: View {
    var body: some View {
        Rectangle()
            .fill(CaliLockPalette.hairline)
            .frame(height: 1)
    }
}

private struct SlimProgressBar: View {
    let fraction: Double
    let width: CGFloat
    let height: CGFloat
    let tint: Color

    var body: some View {
        let clamped = min(1.0, max(0.0, fraction))
        ZStack(alignment: .leading) {
            Capsule()
                .fill(CaliLockPalette.hairline)
                .frame(width: width, height: height)
            Capsule()
                .fill(tint)
                .frame(width: width * clamped, height: height)
        }
    }
}

private struct LockOverlayHeaderBar: View {
    let coordinator: AppSessionCoordinator

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    "CALILOCK · STAGE \(coordinator.profile.currentStage.rawValue) · \(coordinator.profile.currentStage.displayName.uppercased())"
                )
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .tracking(1.6)
                .foregroundStyle(CaliLockPalette.secondaryText)

                Text(framingLine)
                    .font(.system(size: 16, weight: .regular, design: .serif))
                    .foregroundStyle(CaliLockPalette.primaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: 16)

            if coordinator.totalStationsCount > 0 {
                VStack(alignment: .trailing, spacing: 6) {
                    Text("Station \(coordinator.currentStationIndex + 1) of \(coordinator.totalStationsCount)")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(CaliLockPalette.primaryText)

                    SlimProgressBar(
                        fraction: coordinator.overallProgressFraction,
                        width: 140,
                        height: 2.5,
                        tint: CaliLockPalette.verified
                    )
                }
            }
        }
    }

    private var framingLine: String {
        if let framing = coordinator.activePlan?.framingMessage, !framing.isEmpty {
            return framing
        }
        let mins = coordinator.profile.currentStage.anchorDurationMinutes
        return "Your \(mins)-min reset is ready — pick Floor or Standing Quiet."
    }
}

private struct VerifiedProgressRing: View {
    let progress: Double
    let remainingSeconds: Int
    let phase: StationPhase
    let hasCautionState: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(CaliLockPalette.hairline, lineWidth: 3.5)

            Circle()
                .trim(from: 0, to: min(1.0, max(0.0, progress)))
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.25), value: progress)

            VStack(spacing: 2) {
                Text(AppSessionCoordinator.formatDuration(remainingSeconds))
                    .font(.system(size: 26, weight: .light).monospacedDigit())
                    .foregroundStyle(CaliLockPalette.primaryText)

                Text(phase == .work ? "remaining" : "rest")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CaliLockPalette.tertiaryText)
            }
        }
        .frame(width: 112, height: 112)
    }

    private var ringColor: Color {
        if hasCautionState {
            return CaliLockPalette.caution
        }
        return phase == .work ? CaliLockPalette.verified : CaliLockPalette.secondaryText
    }
}

private struct LiveSensorStatusRow: View {
    let watchState: WatchConnectionState
    let latestWatch: WatchTelemetrySample?
    let fusionSnapshot: FusionSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                // Apple Watch BPM / status.
                HStack(spacing: 6) {
                    Circle()
                        .fill(watchState.isConnected ? CaliLockPalette.verified : CaliLockPalette.tertiaryText)
                        .frame(width: 6, height: 6)

                    if let watch = latestWatch, watch.heartRateBPM.isFinite, watch.heartRateBPM > 0 {
                        Text("\(Int(watch.heartRateBPM.rounded())) BPM")
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(CaliLockPalette.primaryText)
                    } else {
                        Text(watchState.statusLabel)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CaliLockPalette.secondaryText)
                    }
                }

                Spacer(minLength: 8)

                // Fusion effort score readout.
                if let snapshot = fusionSnapshot {
                    let scorePct = Int((snapshot.rollingAverageScore * 100.0).rounded())
                    Text("Verified effort \(scorePct)%")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(
                            snapshot.rollingAverageScore >= 0.72
                                ? CaliLockPalette.verified
                                : CaliLockPalette.secondaryText
                        )
                } else {
                    Text("Awaiting movement")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CaliLockPalette.tertiaryText)
                }
            }

            if let banner = fusionSnapshot?.statusBanner, !banner.isEmpty {
                Text(banner)
                    .font(.system(size: 12))
                    .foregroundStyle(
                        fusionSnapshot?.sensorMode == .degradedUnavailable
                            ? CaliLockPalette.caution
                            : CaliLockPalette.secondaryText
                    )
            }
        }
    }
}

private struct EditorialCalloutLine: View {
    let accent: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle()
                .fill(accent)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(accent)

                Text(detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(CaliLockPalette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct EnvironmentModeToggle: View {
    let selectedMode: WorkoutEnvironmentMode
    let onSelect: (WorkoutEnvironmentMode) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(WorkoutEnvironmentMode.allCases, id: \.self) { mode in
                let isSelected = (mode == selectedMode)
                Button {
                    onSelect(mode)
                } label: {
                    Text(mode.displayName)
                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(
                            isSelected ? CaliLockPalette.primaryText : CaliLockPalette.secondaryText
                        )
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? CaliLockPalette.elevatedControl : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(CaliLockPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
        }
    }
}

private struct LockOverlayEmergencyFooter: View {
    let escapeProgress: EmergencyEscapeProgress
    let recoveryPhraseError: String?
    @Binding var showRecoveryPhraseField: Bool
    @Binding var recoveryPhraseInput: String
    let onSubmitPhrase: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 20) {
                // 15-second Ctrl+Opt+Cmd+Esc hold progress bar.
                HStack(spacing: 12) {
                    Text("Emergency exit: hold ⌃⌥⌘⎋ for 15s")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(
                            escapeProgress.isHolding ? CaliLockPalette.caution : CaliLockPalette.tertiaryText
                        )

                    if escapeProgress.isHolding || escapeProgress.elapsedSeconds > 0 {
                        SlimProgressBar(
                            fraction: escapeProgress.fractionComplete,
                            width: 120,
                            height: 3,
                            tint: CaliLockPalette.caution
                        )

                        Text(
                            "\(escapeProgress.elapsedSeconds, format: .number.precision(.fractionLength(1)))s / \(Int(escapeProgress.requiredSeconds))s"
                        )
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(CaliLockPalette.caution)
                    }
                }

                Spacer(minLength: 12)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showRecoveryPhraseField.toggle()
                    }
                } label: {
                    Text(showRecoveryPhraseField ? "Hide Recovery Phrase" : "Use Recovery Phrase…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CaliLockPalette.secondaryText)
                }
                .buttonStyle(.plain)
            }

            if showRecoveryPhraseField {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        TextField("Enter 32-character recovery phrase", text: $recoveryPhraseInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(CaliLockPalette.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(CaliLockPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
                            }
                            .onSubmit(onSubmitPhrase)

                        Button("Unlock", action: onSubmitPhrase)
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CaliLockPalette.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(CaliLockPalette.elevatedControl, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
                            }
                    }

                    if let recoveryPhraseError, !recoveryPhraseError.isEmpty {
                        Text(recoveryPhraseError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(CaliLockPalette.caution)
                    }
                }
            }
        }
    }
}
