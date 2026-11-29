import CaliLockCore
import SwiftUI

// MARK: - Watch Palette (OLED Calm Editorial)

private enum WatchPalette {
    static let canvas = Color.black
    static let surface = Color(white: 0.12)
    static let surfaceRaised = Color(white: 0.17)
    static let inkPrimary = Color(red: 0.96, green: 0.95, blue: 0.92)
    static let inkSecondary = Color(red: 0.67, green: 0.66, blue: 0.62)
    static let accentWarm = Color(red: 0.93, green: 0.62, blue: 0.24)
    static let linkGreen = Color(red: 0.36, green: 0.78, blue: 0.54)
    static let mirrorSlate = Color(red: 0.54, green: 0.73, blue: 0.84)
    static let cautionRed = Color(red: 0.90, green: 0.36, blue: 0.33)
}

// MARK: - Root Watch Workout View

/// Primary watchOS companion view for CaliLock.
/// Designed for instant glanceability mid-set: large tabular BPM readout, live LAN / Mirroring
/// link status, proactive wrist-placement guidance on high-risk exercises, and direct session controls.
public struct WatchWorkoutView: View {
    @Bindable private var viewModel: WatchSessionViewModel
    @State private var isShowingExercisePicker = false
    @State private var isShowingPairingSheet = false

    public init(viewModel: WatchSessionViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    WatchStatusHeader(
                        route: viewModel.transportRoute,
                        phase: viewModel.phase
                    )

                    if let reminder = viewModel.activeReminder {
                        WristPlacementBanner(
                            reminder: reminder,
                            onDismiss: viewModel.dismissReminder
                        )
                    }

                    LiveBiometricsSection(
                        heartRateBPM: viewModel.filteredHeartRateBPM,
                        restingHeartRateBPM: viewModel.restingHeartRateBPM,
                        wristAccelRMS: viewModel.wristAccelRMS,
                        activeKcal: viewModel.activeKcal,
                        isArtifactSuspected: viewModel.isWristArtifactSuspected,
                        isSessionActive: viewModel.isWorkoutRunning
                    )

                    ExerciseSelectionRow(
                        exercise: viewModel.activeExercise,
                        onTap: openExercisePicker
                    )

                    PairingStatusRow(
                        isPaired: viewModel.isLANPaired,
                        onTap: openPairingSheet
                    )

                    if let errorMessage = viewModel.errorMessage {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(WatchPalette.cautionRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    WatchSessionControls(
                        phase: viewModel.phase,
                        isTransitioning: viewModel.isTransitioning,
                        onStart: startSession,
                        onTogglePause: togglePauseSession,
                        onEnd: endSession
                    )
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .background(WatchPalette.canvas)
            .navigationTitle("CaliLock")
            .sheet(isPresented: $isShowingExercisePicker) {
                WatchExercisePickerSheet(
                    exercises: viewModel.catalogExercises,
                    selectedExerciseID: viewModel.activeExercise?.id,
                    onSelect: selectExercise
                )
            }
            .sheet(isPresented: $isShowingPairingSheet) {
                WatchPairingSheet(
                    isPaired: viewModel.isLANPaired,
                    errorMessage: viewModel.pairingErrorMessage,
                    onSave: savePairingCode,
                    onClear: clearPairingCode
                )
            }
        }
    }

    private func openExercisePicker() {
        isShowingExercisePicker = true
    }

    private func openPairingSheet() {
        isShowingPairingSheet = true
    }

    private func selectExercise(_ exercise: ExerciseSpec) {
        viewModel.selectExercise(exercise)
    }

    private func savePairingCode(_ code: String) -> Bool {
        viewModel.savePairingPasscode(code)
    }

    private func clearPairingCode() {
        viewModel.clearPairingPasscode()
    }

    private func startSession() {
        Task {
            await viewModel.startWorkout()
        }
    }

    private func togglePauseSession() {
        Task {
            await viewModel.togglePause()
        }
    }

    private func endSession() {
        Task {
            await viewModel.endWorkout()
        }
    }
}

// MARK: - Subviews

private struct WatchStatusHeader: View {
    let route: WatchTransportRoute
    let phase: WatchWorkoutPhase

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 7, height: 7)

            Text(route.compactLabel)
                .font(.caption2)
                .bold()
                .foregroundStyle(WatchPalette.inkPrimary)

            Spacer(minLength: 4)

            Text(phaseLabel)
                .font(.caption2)
                .foregroundStyle(WatchPalette.inkSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(WatchPalette.surface, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Connection \(route.statusLabel), session \(phaseLabel)")
    }

    private var indicatorColor: Color {
        switch route {
        case .directLAN:
            return WatchPalette.linkGreen
        case .healthKitMirroringFallback:
            return WatchPalette.mirrorSlate
        case .advertisingLAN:
            return WatchPalette.accentWarm
        case .failed:
            return WatchPalette.cautionRed
        case .idle:
            return WatchPalette.inkSecondary
        }
    }

    private var phaseLabel: String {
        switch phase {
        case .idle, .ended: "Ready"
        case .authorizing, .starting: "Starting"
        case .running: "Live"
        case .paused: "Paused"
        case .stopping: "Ending"
        case .failed: "Retry"
        }
    }
}

private struct WristPlacementBanner: View {
    let reminder: WristPlacementReminder
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.caption2)
                    .foregroundStyle(WatchPalette.accentWarm)

                Text(reminder.headline)
                    .font(.caption2)
                    .bold()
                    .foregroundStyle(WatchPalette.inkPrimary)

                Spacer(minLength: 2)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(WatchPalette.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss wrist placement reminder")
            }

            Text(reminder.message)
                .font(.caption2)
                .foregroundStyle(WatchPalette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(WatchPalette.surfaceRaised, in: .rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(WatchPalette.accentWarm.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct LiveBiometricsSection: View {
    let heartRateBPM: Double?
    let restingHeartRateBPM: Double?
    let wristAccelRMS: Double
    let activeKcal: Double
    let isArtifactSuspected: Bool
    let isSessionActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let heartRateBPM {
                    Text(Int(heartRateBPM.rounded()), format: .number)
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WatchPalette.inkPrimary)
                } else {
                    Text(isSessionActive ? "--" : "00")
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WatchPalette.inkSecondary)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("BPM")
                        .font(.caption2)
                        .bold()
                        .foregroundStyle(
                            isArtifactSuspected ? WatchPalette.accentWarm : WatchPalette.inkSecondary
                        )

                    if isArtifactSuspected {
                        Text("Settling")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(WatchPalette.accentWarm)
                    } else if let restingHeartRateBPM {
                        Text("RHR \(Int(restingHeartRateBPM.rounded()))")
                            .font(.system(size: 10, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(WatchPalette.inkSecondary)
                    }
                }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("MOTION")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(WatchPalette.inkSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(wristAccelRMS, format: .number.precision(.fractionLength(2)))
                            .font(.caption)
                            .bold()
                            .monospacedDigit()
                            .foregroundStyle(WatchPalette.inkPrimary)
                        Text("G")
                            .font(.caption2)
                            .foregroundStyle(WatchPalette.inkSecondary)
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 1) {
                    Text("ACTIVE")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(WatchPalette.inkSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(Int(activeKcal.rounded()), format: .number)
                            .font(.caption)
                            .bold()
                            .monospacedDigit()
                            .foregroundStyle(WatchPalette.inkPrimary)
                        Text("kcal")
                            .font(.caption2)
                            .foregroundStyle(WatchPalette.inkSecondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ExerciseSelectionRow: View {
    let exercise: ExerciseSpec?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise?.name ?? "Select Exercise")
                        .font(.caption)
                        .bold()
                        .foregroundStyle(WatchPalette.inkPrimary)
                        .lineLimit(1)

                    if let exercise {
                        Text(riskCaption(for: exercise.watchSpec.wristFlexionArtifactRisk))
                            .font(.system(size: 10))
                            .foregroundStyle(
                                exercise.watchSpec.wristFlexionArtifactRisk == .high
                                    ? WatchPalette.accentWarm
                                    : WatchPalette.inkSecondary
                            )
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(WatchPalette.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(WatchPalette.surface, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func riskCaption(for risk: WristFlexionArtifactRisk) -> String {
        switch risk {
        case .high: "High wrist flex · Slide Watch up"
        case .medium: "Moderate wrist flex"
        case .low: "Steady optical wrist tracking"
        }
    }
}

private struct WatchSessionControls: View {
    let phase: WatchWorkoutPhase
    let isTransitioning: Bool
    let onStart: () -> Void
    let onTogglePause: () -> Void
    let onEnd: () -> Void

    var body: some View {
        if phase == .running || phase == .paused {
            HStack(spacing: 6) {
                Button(action: onTogglePause) {
                    Label(
                        phase == .paused ? "Resume" : "Pause",
                        systemImage: phase == .paused ? "play.fill" : "pause.fill"
                    )
                    .font(.caption2)
                    .bold()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(WatchPalette.surfaceRaised, in: .rect(cornerRadius: 12))
                    .foregroundStyle(WatchPalette.inkPrimary)
                }
                .buttonStyle(.plain)
                .disabled(isTransitioning)

                Button(action: onEnd) {
                    Label("End", systemImage: "stop.fill")
                        .font(.caption2)
                        .bold()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(WatchPalette.cautionRed.opacity(0.24), in: .rect(cornerRadius: 12))
                        .foregroundStyle(WatchPalette.cautionRed)
                }
                .buttonStyle(.plain)
                .disabled(isTransitioning)
            }
        } else {
            Button(action: onStart) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.caption)
                    Text(isTransitioning ? "Starting…" : "Start Session")
                        .font(.caption)
                        .bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(WatchPalette.accentWarm, in: .rect(cornerRadius: 14))
                .foregroundStyle(WatchPalette.canvas)
            }
            .buttonStyle(.plain)
            .disabled(isTransitioning)
        }
    }
}

private struct WatchExercisePickerSheet: View {
    let exercises: [ExerciseSpec]
    let selectedExerciseID: String?
    let onSelect: (ExerciseSpec) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(exercises) { exercise in
                    Button {
                        onSelect(exercise)
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.name)
                                    .font(.caption)
                                    .foregroundStyle(WatchPalette.inkPrimary)
                                Text("Tier \(exercise.tier) · \(exercise.pattern.displayName)")
                                    .font(.caption2)
                                    .foregroundStyle(WatchPalette.inkSecondary)
                            }

                            Spacer(minLength: 4)

                            if exercise.watchSpec.wristFlexionArtifactRisk == .high {
                                Image(systemName: "hand.raised.fill")
                                    .font(.caption2)
                                    .foregroundStyle(WatchPalette.accentWarm)
                                    .accessibilityLabel("High wrist flexion risk")
                            }

                            if exercise.id == selectedExerciseID {
                                Image(systemName: "checkmark")
                                    .font(.caption2)
                                    .foregroundStyle(WatchPalette.linkGreen)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Movement")
        }
    }
}

private struct PairingStatusRow: View {
    let isPaired: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: isPaired ? "lock.shield.fill" : "lock.open.fill")
                    .font(.caption2)
                    .foregroundStyle(isPaired ? WatchPalette.linkGreen : WatchPalette.accentWarm)

                Text(isPaired ? "Mac LAN Paired" : "Pair Mac LAN Code")
                    .font(.caption2)
                    .foregroundStyle(WatchPalette.inkPrimary)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(WatchPalette.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(WatchPalette.surface, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

private struct WatchPairingSheet: View {
    let isPaired: Bool
    let errorMessage: String?
    let onSave: (String) -> Bool
    let onClear: () -> Void

    @State private var passcode = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Enter the 6+ character pairing code shared with CaliLock on Mac for encrypted TLS-PSK LAN streaming.")
                        .font(.caption2)
                        .foregroundStyle(WatchPalette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SecureField("Pairing code", text: $passcode)
                        .font(.caption)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(WatchPalette.cautionRed)
                    }

                    Button {
                        if onSave(passcode) {
                            dismiss()
                        }
                    } label: {
                        Text("Save Pairing Code")
                            .font(.caption2)
                            .bold()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(WatchPalette.accentWarm, in: .rect(cornerRadius: 10))
                            .foregroundStyle(WatchPalette.canvas)
                    }
                    .buttonStyle(.plain)

                    if isPaired {
                        Button {
                            onClear()
                            dismiss()
                        } label: {
                            Text("Remove Pairing")
                                .font(.caption2)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(WatchPalette.cautionRed)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
            .navigationTitle("Mac Pairing")
        }
    }
}
