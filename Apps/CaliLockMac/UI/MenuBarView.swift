import AppKit
import CaliLockCore
import SwiftUI

/// Direction C — Mirror menu bar companion popover.
/// Displays `CALILOCK · DAY N`, bold condensed next-reset countdown / heads-up / active-call
/// deferral readout, slim adaptive accent progress bar, primary `Start Anchor Now` + `Exercise Snack`
/// + `Active Recovery` controls, tendon-prep & sensor telemetry, Preferences, and Quit with
/// razor-sharp contrast in both Dark (`#161614` / `#D4F04C`) and Light (`#F8F7F3` / `#3D6E1C`) macOS appearances.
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

            heroCountdownSection

            actionButtonsSection

            hairlineDivider

            telemetrySummarySection

            hairlineDivider

            footerActionsSection
        }
        .padding(16)
        .frame(width: 320)
        .background(DirectionCTheme.adaptiveCompanionBackground)
    }

    // MARK: - Header (`CALILOCK · DAY N`)

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 8) {
            DirectionCClockGlyph(accentColor: statusAccentColor)
                .frame(width: 14, height: 14)

            Text("CALILOCK")
                .font(DirectionCTheme.displayHeavy(16))
                .tracking(1.5)
                .foregroundStyle(DirectionCTheme.adaptivePrimaryText)

            Text("·")
                .foregroundStyle(DirectionCTheme.adaptiveTertiaryText)

            Text("STAGE \(coordinator.profile.currentStage.rawValue)")
                .font(DirectionCTheme.body(10.5, weight: .semibold).monospacedDigit())
                .tracking(1.2)
                .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)

            Spacer(minLength: 8)

            Text("DAY \(habitDayNumber)")
                .font(DirectionCTheme.displayBold(13).monospacedDigit())
                .tracking(1.2)
                .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)

            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
        }
    }

    // MARK: - Hero Countdown / Deferral Readout

    private var heroCountdownSection: some View {
        let hero = computedHeroReadout

        return VStack(alignment: .leading, spacing: 4) {
            Text(hero.overline)
                .font(DirectionCTheme.body(9.5, weight: .bold))
                .tracking(1.5)
                .foregroundStyle(hero.accent)

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(hero.primaryValue)
                    .font(DirectionCTheme.displayHeavy(46).monospacedDigit())
                    .foregroundStyle(DirectionCTheme.adaptivePrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if !hero.unitLabel.isEmpty {
                    Text(hero.unitLabel)
                        .font(DirectionCTheme.displayBold(15))
                        .tracking(1.2)
                        .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)
                }
            }
            .padding(.vertical, -6)

            Text(hero.subtitle)
                .font(DirectionCTheme.body(12.5))
                .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            if let message = coordinator.statusMessage, !message.isEmpty {
                Text(message)
                    .font(DirectionCTheme.body(11.5))
                    .foregroundStyle(DirectionCTheme.adaptiveTertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Slim 3pt Direction C accent progress bar.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(DirectionCTheme.adaptiveTrack)
                    Rectangle()
                        .fill(hero.accent)
                        .frame(width: geo.size.width * min(1.0, max(0.0, hero.progressFraction)))
                }
            }
            .frame(height: 3)
            .padding(.top, 6)
        }
    }

    // MARK: - Action Buttons

    private var actionButtonsSection: some View {
        VStack(spacing: 8) {
            // Primary high-contrast CTA button.
            Button {
                dismiss()
                coordinator.startSession(kind: .anchor)
            } label: {
                HStack(spacing: 8) {
                    Text("Start Anchor Now")
                        .font(DirectionCTheme.body(13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text("\(coordinator.profile.currentStage.anchorDurationMinutes) MIN")
                        .font(DirectionCTheme.displayBold(13).monospacedDigit())
                        .tracking(0.8)
                        .opacity(0.75)
                }
                .foregroundStyle(DirectionCTheme.adaptivePrimaryButtonLabel)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity)
                .background(DirectionCTheme.adaptivePrimaryButtonFill, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isLocked)
            .opacity(coordinator.isLocked ? 0.45 : 1.0)

            // Secondary side-by-side quick actions.
            HStack(spacing: 8) {
                SecondaryCompanionButton(
                    title: "Exercise Snack",
                    detail: "\(coordinator.profile.currentStage.snackDurationSeconds)s",
                    isDisabled: coordinator.isLocked
                ) {
                    dismiss()
                    coordinator.startSession(kind: .exerciseSnack)
                }

                SecondaryCompanionButton(
                    title: "Active Recovery",
                    detail: "3m",
                    isDisabled: coordinator.isLocked
                ) {
                    dismiss()
                    coordinator.startSession(kind: .activeRecovery)
                }
            }
        }
    }

    // MARK: - Telemetry Summary

    private var telemetrySummarySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            summaryRow(
                label: "Stage",
                value: "\(coordinator.profile.currentStage.displayName) · \(coordinator.profile.currentStage.anchorDurationMinutes)m anchor",
                accent: DirectionCTheme.adaptivePrimaryText
            )

            summaryRow(
                label: "Tendon prep",
                value: coordinator.isTier4GearUnlocked
                    ? "Tier 4 ready"
                    : "Week \(coordinator.weeksTendonPrepElapsed) of 6 (\(coordinator.tendonPrepDaysRemaining)d left)",
                accent: coordinator.isTier4GearUnlocked
                    ? DirectionCTheme.adaptiveAccent
                    : DirectionCTheme.adaptiveSecondaryText
            )

            summaryRow(
                label: "Exercise debt",
                value: coordinator.profile.exerciseDebtMinutes == 0
                    ? "0 min"
                    : "+\(coordinator.profile.exerciseDebtMinutes) min",
                accent: coordinator.profile.exerciseDebtMinutes > 0
                    ? DirectionCTheme.adaptiveCaution
                    : DirectionCTheme.adaptiveSecondaryText
            )

            summaryRow(
                label: "Free snoozes",
                value: "\(coordinator.freeSnoozesRemainingToday) left today",
                accent: DirectionCTheme.adaptiveSecondaryText
            )

            summaryRow(
                label: "Apple Watch",
                value: coordinator.watchConnectionState.statusLabel,
                accent: coordinator.watchConnectionState.isConnected
                    ? DirectionCTheme.adaptiveAccent
                    : DirectionCTheme.adaptiveSecondaryText
            )
        }
    }

    // MARK: - Footer

    private var footerActionsSection: some View {
        HStack {
            Button("Preferences…") {
                NSApplication.shared.activate()
                openSettings()
            }
            .buttonStyle(.plain)
            .font(DirectionCTheme.body(12.5, weight: .medium))
            .foregroundStyle(DirectionCTheme.adaptivePrimaryText)
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button("Quit CaliLock") {
                coordinator.shutdownForTermination()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(DirectionCTheme.body(12.5, weight: .medium))
            .foregroundStyle(
                coordinator.isLocked
                    ? DirectionCTheme.adaptiveTertiaryText
                    : DirectionCTheme.adaptiveSecondaryText
            )
            .disabled(coordinator.isLocked)
            .help(
                coordinator.isLocked
                    ? "Complete your session or use the emergency escape valve before quitting."
                    : "Quit CaliLock"
            )
        }
    }

    // MARK: - Helpers

    private var hairlineDivider: some View {
        Rectangle()
            .fill(DirectionCTheme.adaptiveHairline)
            .frame(height: 1)
    }

    private func summaryRow(label: String, value: String, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(DirectionCTheme.body(11.5))
                .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)
            Spacer(minLength: 8)
            Text(value)
                .font(DirectionCTheme.body(11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
                .lineLimit(1)
        }
    }

    private var habitDayNumber: Int {
        let days = Calendar.current.dateComponents([.day], from: coordinator.profile.startedAt, to: Date()).day ?? 0
        return max(1, days + 1)
    }

    private var statusAccentColor: Color {
        if coordinator.isLocked || coordinator.scheduleDecision.action == .headsUp {
            return DirectionCTheme.adaptiveCaution
        }
        return DirectionCTheme.adaptiveAccent
    }

    private var statusDotColor: Color {
        if coordinator.isLocked {
            return DirectionCTheme.adaptiveCaution
        }
        switch coordinator.scheduleDecision.action {
        case .headsUp:
            return DirectionCTheme.adaptiveCaution
        case .deferred:
            return DirectionCTheme.adaptiveTertiaryText
        case .none, .engageLock:
            return DirectionCTheme.adaptiveAccent
        }
    }

    private struct HeroReadout {
        let overline: String
        let primaryValue: String
        let unitLabel: String
        let subtitle: String
        let progressFraction: Double
        let accent: Color
    }

    private var computedHeroReadout: HeroReadout {
        let stageName = coordinator.profile.currentStage.displayName

        if coordinator.isLocked {
            return HeroReadout(
                overline: "SESSION ACTIVE",
                primaryValue: AppSessionCoordinator.formatDuration(coordinator.phaseRemainingSeconds),
                unitLabel: coordinator.stationPhase == .work ? "WORK" : "REST",
                subtitle: coordinator.menuBarStatusSubtitle,
                progressFraction: max(0.08, coordinator.overallProgressFraction),
                accent: DirectionCTheme.adaptiveCaution
            )
        }

        let now = Date()
        switch coordinator.scheduleDecision.action {
        case .headsUp:
            let lead = max(1.0, coordinator.scheduleDecision.headsUpLeadSeconds)
            let maxLeadSec = max(1, Int(ceil(lead)))
            let compact = coordinator.menuBarCompactLabel
            let remainingSec: Int
            let displayValue: String

            if let parsed = MenuBarCountdownParser.parseDurationSeconds(compact) {
                remainingSec = min(maxLeadSec, max(1, parsed))
                displayValue = compact
            } else if let trigger = coordinator.scheduleDecision.nextTriggerDate {
                let rawSec = Int(ceil(trigger.timeIntervalSince(now)))
                remainingSec = min(maxLeadSec, max(1, rawSec))
                displayValue = AppSessionCoordinator.formatDuration(remainingSec)
            } else {
                remainingSec = maxLeadSec
                displayValue = AppSessionCoordinator.formatDuration(remainingSec)
            }

            let progress = min(1.0, max(0.05, 1.0 - Double(remainingSec) / lead))
            return HeroReadout(
                overline: "HEADS-UP COUNTDOWN",
                primaryValue: displayValue,
                unitLabel: "LEFT",
                subtitle: coordinator.menuBarStatusSubtitle,
                progressFraction: progress,
                accent: DirectionCTheme.adaptiveCaution
            )

        case .deferred:
            let reason = coordinator.scheduleDecision.deferralReason
            switch reason {
            case .activeCallOrCamera, .calendarMeeting:
                return HeroReadout(
                    overline: reason == .calendarMeeting ? "MEETING DEFERRED" : "CALL DEFERRED",
                    primaryValue: "PAUSED",
                    unitLabel: reason == .calendarMeeting ? "MEETING" : "CALL",
                    subtitle: coordinator.menuBarStatusSubtitle,
                    progressFraction: 0.35,
                    accent: DirectionCTheme.adaptiveSecondaryText
                )
            case .snoozed:
                let mins: Int = {
                    if let parsedMins = MenuBarCountdownParser.parseSnoozeMinutes(coordinator.menuBarCompactLabel) {
                        return max(1, parsedMins)
                    }
                    if let trigger = coordinator.scheduleDecision.nextTriggerDate ?? coordinator.snoozedUntil {
                        return min(60, max(1, Int(ceil(trigger.timeIntervalSince(now) / 60.0))))
                    }
                    return 15
                }()
                let frac = min(1.0, max(0.08, 1.0 - Double(mins) / 15.0))
                return HeroReadout(
                    overline: "SNOOZED",
                    primaryValue: "\(mins)",
                    unitLabel: "MIN",
                    subtitle: coordinator.menuBarStatusSubtitle,
                    progressFraction: frac,
                    accent: DirectionCTheme.adaptiveCaution
                )
            case .outsideActiveHours:
                let resumeText = coordinator.scheduleDecision.nextTriggerDate.map {
                    AppSessionCoordinator.formatClockTime($0)
                } ?? "OFF"
                return HeroReadout(
                    overline: "OUTSIDE ACTIVE HOURS",
                    primaryValue: resumeText,
                    unitLabel: resumeText == "OFF" ? "" : "RESUMES",
                    subtitle: coordinator.menuBarStatusSubtitle,
                    progressFraction: 0.0,
                    accent: DirectionCTheme.adaptiveTertiaryText
                )
            case .cooldownActive, .none:
                return HeroReadout(
                    overline: "POST-CALL COOLDOWN",
                    primaryValue: "2",
                    unitLabel: "MIN",
                    subtitle: coordinator.menuBarStatusSubtitle,
                    progressFraction: 0.5,
                    accent: DirectionCTheme.adaptiveSecondaryText
                )
            }

        case .none, .engageLock:
            if let next = coordinator.scheduleDecision.nextTriggerDate {
                let remainingMinutes = max(1, Int(ceil(next.timeIntervalSince(now) / 60.0)))
                let intervalMinutes = max(15, coordinator.profile.effectiveSnackIntervalMinutes)
                let progress = min(1.0, max(0.08, 1.0 - Double(remainingMinutes) / Double(intervalMinutes)))
                let kindLabel = AppSessionCoordinator.sessionKindDisplayName(
                    coordinator.scheduleDecision.sessionKind ?? .anchor
                )
                return HeroReadout(
                    overline: "NEXT SCHEDULED RESET",
                    primaryValue: "\(remainingMinutes)",
                    unitLabel: "MIN",
                    subtitle: "until your next \(stageName) \(kindLabel.lowercased())",
                    progressFraction: progress,
                    accent: DirectionCTheme.adaptiveAccent
                )
            }

            return HeroReadout(
                overline: "READY",
                primaryValue: "\(coordinator.profile.currentStage.anchorDurationMinutes)",
                unitLabel: "MIN",
                subtitle: "Start a \(stageName) reset whenever you're ready.",
                progressFraction: 1.0,
                accent: DirectionCTheme.adaptiveAccent
            )
        }
    }
}

// MARK: - Countdown Label Parser (Coordinator-Clock Synced)

/// Parses `AppSessionCoordinator.menuBarCompactLabel` (`"1:00"`, `"0:45"`, `"15m"`) so `MenuBarView`'s
/// hero readout and progress bar always stay 100% synced with the coordinator's clock (including
/// deterministic injected clocks in tests and snapshots).
public enum MenuBarCountdownParser {
    /// Parses `"M:SS"` duration strings (e.g. `"1:00"` -> `60`, `"0:45"` -> `45`).
    public static func parseDurationSeconds(_ compactLabel: String) -> Int? {
        let trimmed = compactLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let minutes = Int(parts[0]),
              let seconds = Int(parts[1]),
              minutes >= 0,
              seconds >= 0,
              seconds < 60
        else {
            return nil
        }
        return minutes * 60 + seconds
    }

    /// Parses `"Nm"` snooze minute strings (e.g. `"15m"` -> `15`).
    public static func parseSnoozeMinutes(_ compactLabel: String) -> Int? {
        let trimmed = compactLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("m"),
              let mins = Int(trimmed.dropLast()),
              mins > 0
        else {
            return nil
        }
        return mins
    }
}

// MARK: - Direction C Companion Subviews

private struct DirectionCClockGlyph: View {
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.4, dy: 1.4)
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(DirectionCTheme.adaptivePrimaryText),
                lineWidth: 1.5
            )
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            var hand = Path()
            hand.move(to: center)
            hand.addLine(to: CGPoint(x: center.x, y: rect.minY + 1.8))
            context.stroke(
                hand,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
            )
        }
    }
}

private struct SecondaryCompanionButton: View {
    let title: String
    let detail: String
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(DirectionCTheme.body(11.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.adaptivePrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                Spacer(minLength: 4)

                Text(detail)
                    .font(DirectionCTheme.mono(10.5, weight: .medium))
                    .foregroundStyle(DirectionCTheme.adaptiveSecondaryText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(DirectionCTheme.adaptiveSurfaceWell, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(DirectionCTheme.adaptiveHairline, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
    }
}
