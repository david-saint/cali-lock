import AppKit
import CaliLockCore
import SwiftUI

/// Calm, distraction-free menu bar popover showing next lock / heads-up / call-deferral
/// status, quick-start movement actions, stage & tendon-prep telemetry, Preferences, and Quit.
public struct MenuBarView: View {
    private let coordinator: AppSessionCoordinator
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    public init(coordinator: AppSessionCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            Divider()

            statusBannerSection

            Divider()

            quickStartSection

            Divider()

            telemetrySummarySection

            Divider()

            footerActionsSection
        }
        .padding(16)
        .frame(width: 320)
    }

    // MARK: - Sections

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CaliLock")
                    .font(.system(size: 18, weight: .regular, design: .serif))

                Text(
                    "Stage \(coordinator.profile.currentStage.rawValue) · \(coordinator.profile.currentStage.displayName) · \(coordinator.profile.currentStage.anchorDurationMinutes)-min anchor"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Circle()
                .fill(headerStatusDotColor)
                .frame(width: 8, height: 8)
        }
    }

    private var statusBannerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(statusOverline)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(statusOverlineColor)

            Text(coordinator.menuBarStatusSubtitle)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if let message = coordinator.statusMessage, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private var quickStartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("QUICK START")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(.secondary)

            QuickStartActionButton(
                title: "Start Anchor Now",
                detail: "\(coordinator.profile.currentStage.anchorDurationMinutes) min",
                systemImage: "figure.strengthtraining.traditional",
                isDisabled: coordinator.isLocked
            ) {
                dismiss()
                coordinator.startSession(kind: .anchor)
            }

            QuickStartActionButton(
                title: "Start Exercise Snack",
                detail: "\(coordinator.profile.currentStage.snackDurationSeconds)s",
                systemImage: "figure.walk",
                isDisabled: coordinator.isLocked
            ) {
                dismiss()
                coordinator.startSession(kind: .exerciseSnack)
            }

            QuickStartActionButton(
                title: "Active Recovery Reset",
                detail: "3 min",
                systemImage: "leaf",
                isDisabled: coordinator.isLocked
            ) {
                dismiss()
                coordinator.startSession(kind: .activeRecovery)
            }
        }
    }

    private var telemetrySummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            summaryRow(
                label: "Tendon prep",
                value: coordinator.isTier4GearUnlocked
                    ? "Tier 4 ready"
                    : "Week \(coordinator.weeksTendonPrepElapsed) of 6 (\(coordinator.tendonPrepDaysRemaining)d left)",
                accent: coordinator.isTier4GearUnlocked ? CaliLockPalette.adaptiveVerified : .secondary
            )

            summaryRow(
                label: "Exercise debt",
                value: coordinator.profile.exerciseDebtMinutes == 0
                    ? "0 min"
                    : "+\(coordinator.profile.exerciseDebtMinutes) min",
                accent: coordinator.profile.exerciseDebtMinutes > 0 ? CaliLockPalette.adaptiveCaution : .secondary
            )

            summaryRow(
                label: "Free snoozes today",
                value: "\(coordinator.freeSnoozesRemainingToday)",
                accent: .secondary
            )

            summaryRow(
                label: "Apple Watch",
                value: coordinator.watchConnectionState.statusLabel,
                accent: coordinator.watchConnectionState.isConnected ? CaliLockPalette.adaptiveVerified : .secondary
            )
        }
    }

    private var footerActionsSection: some View {
        HStack {
            Button("Preferences…") {
                NSApplication.shared.activate()
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button("Quit CaliLock") {
                coordinator.shutdownForTermination()
                NSApplication.shared.terminate(nil)
            }
            .disabled(coordinator.isLocked)
            .help(coordinator.isLocked ? "Complete your session or use the emergency escape valve before quitting." : "Quit CaliLock")
        }
    }

    // MARK: - Helpers

    private func summaryRow(label: String, value: String, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(accent)
                .lineLimit(1)
        }
    }

    private var headerStatusDotColor: Color {
        if coordinator.isLocked {
            return CaliLockPalette.adaptiveCaution
        }
        switch coordinator.scheduleDecision.action {
        case .headsUp:
            return CaliLockPalette.adaptiveCaution
        case .deferred:
            return .secondary
        case .none, .engageLock:
            return CaliLockPalette.adaptiveVerified
        }
    }

    private var statusOverline: String {
        if coordinator.isLocked {
            return "SESSION ACTIVE"
        }
        switch coordinator.scheduleDecision.action {
        case .headsUp:
            return "HEADS-UP COUNTDOWN"
        case .deferred:
            return "DEFERRED"
        case .none, .engageLock:
            return "SCHEDULED"
        }
    }

    private var statusOverlineColor: Color {
        if coordinator.isLocked || coordinator.scheduleDecision.action == .headsUp {
            return CaliLockPalette.adaptiveCaution
        }
        return coordinator.scheduleDecision.action == .deferred ? .secondary : CaliLockPalette.adaptiveVerified
    }
}

private struct QuickStartActionButton: View {
    let title: String
    let detail: String
    let systemImage: String
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5))
                    .frame(width: 18)
                    .foregroundStyle(isDisabled ? Color.secondary : CaliLockPalette.adaptiveVerified)

                Text(title)
                    .font(.subheadline)

                Spacer(minLength: 8)

                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1.0)
    }
}
