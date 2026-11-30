import CaliLockCore
import CaliLockStudio
import SwiftUI

/// The lock as the app shows it: the same layout as the system shield (icon, title, subtitle, Volt button,
/// snooze line) so opening CaliLock from the shield feels like the shield came alive. Also the heads-up.
struct ShieldScreen: View {
    enum Mode: Equatable {
        case headsUp(lockAt: Date)
        case locked
    }

    let mode: Mode
    let kind: SessionKind
    let stage: ProgressionStage
    let dayNumber: Int
    let freeSnoozes: Int
    let debtMinutes: Int
    let maxDebtMinutes: Int
    let now: Date
    var onStart: () -> Void
    var onSnooze: () -> Void
    var onDebtOverride: (String) -> Void

    @State private var showingOverrideReasons = false

    private var isStrictStage: Bool { stage >= .resilience }
    private var isAtDebtCap: Bool { debtMinutes >= maxDebtMinutes }

    var body: some View {
        ZStack {
            StudioBackdrop()
            if case .locked = mode {
                EdgeClock(progress: 1, color: StudioPalette.bone.opacity(0.5), style: .closed, cornerRadius: 56, lineWidth: 2)
                    .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                Spacer()
                CaliFaceIcon(size: 92)
                Text(eyebrow)
                    .studioLabel(11.5, color: StudioPalette.volt)
                    .padding(.top, 30)
                Text(title)
                    .font(StudioType.ui(26, weight: .bold))
                    .foregroundStyle(StudioPalette.bone)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                Text(subtitle)
                    .font(StudioType.ui(17, weight: .regular))
                    .foregroundStyle(StudioPalette.boneLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .padding(.horizontal, 12)
                Spacer()
                Button("Start reset", action: onStart)
                    .buttonStyle(StudioBlockButtonStyle())
                snoozeControl
                    .padding(.top, 10)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 18)
        }
    }

    @ViewBuilder
    private var snoozeControl: some View {
        if isStrictStage {
            if isAtDebtCap {
                Text("Debt at \(maxDebtMinutes)-min cap · complete reset to unlock")
                    .font(StudioType.ui(14, weight: .medium))
                    .foregroundStyle(StudioPalette.boneLabel)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            } else if showingOverrideReasons {
                VStack(spacing: 8) {
                    Text("Log a reason for +2 min debt override")
                        .font(StudioType.ui(12, weight: .medium))
                        .foregroundStyle(StudioPalette.boneSecondary)
                    HStack(spacing: 8) {
                        ForEach(["Call", "Meeting", "Deploy"], id: \.self) { tag in
                            Button(tag) {
                                showingOverrideReasons = false
                                onDebtOverride(tag.lowercased())
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(outlined: true, height: 36))
                        }
                    }
                }
            } else {
                Button("Debt override · +2 min debt") {
                    showingOverrideReasons = true
                }
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneLabel, size: 16))
            }
        } else if freeSnoozes == 0 && isAtDebtCap {
            Text("Debt at \(maxDebtMinutes)-min cap · complete reset to unlock")
                .font(StudioType.ui(14, weight: .medium))
                .foregroundStyle(StudioPalette.boneLabel)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
        } else {
            Button(snoozeLabel, action: onSnooze)
                .buttonStyle(StudioTextButtonStyle(color: StudioPalette.boneLabel, size: 16))
        }
    }

    private var eyebrow: String {
        let minutes = kind == .exerciseSnack ? max(1, stage.snackDurationSeconds / 60) : stage.anchorDurationMinutes
        return "\(stage.displayName) · \(minutes) min"
    }

    private var title: String {
        switch mode {
        case let .headsUp(lockAt):
            let seconds = max(0, Int(lockAt.timeIntervalSince(now)))
            return "Lock in \(clockString(seconds))"
        case .locked:
            return SharedLockState(stage: stage, dayNumber: dayNumber, upcomingKind: kind,
                                   sessionMinutes: stage.anchorDurationMinutes).shieldTitle
        }
    }

    private var subtitle: String {
        if case .headsUp = mode {
            return "Finish the thought. Your phone and Mac lock together."
        }
        return SharedLockState(
            stage: stage,
            dayNumber: dayNumber,
            freeSnoozesRemaining: freeSnoozes,
            debtMinutes: debtMinutes,
            maxDebtMinutes: maxDebtMinutes
        ).shieldSubtitle
    }

    private var snoozeLabel: String {
        freeSnoozes > 0 ? "Snooze 15 min" : "Snooze 15 min · +2 min debt"
    }
}
