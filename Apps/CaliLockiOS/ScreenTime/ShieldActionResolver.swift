import CaliLockCore
import Foundation

/// The result of tapping "Snooze 15 min" on the system shield.
public struct ShieldSnoozeResolution: Equatable, Sendable {
    public let outcome: SnoozeOutcome
    public let profile: UserProgressionProfile
    public let state: SharedLockState
    /// The re-lock slot to monitor, when the snooze was granted.
    public let relock: PlannedLockSlot?

    public var shouldLiftShield: Bool { outcome.granted }
}

/// Pure logic behind the ShieldAction extension, so the extension stays a thin adapter.
///
/// Snoozing from the shield goes through `LockPolicyEngine` exactly like snoozing in the app: free snoozes
/// first, then 2 minutes of Exercise Debt per borrow, denied at the debt cap.
public enum ShieldActionResolver {
    public static func snooze(
        profile: UserProgressionProfile,
        state: SharedLockState,
        now: Date,
        calendar: Calendar,
        policy: LockPolicyEngine = LockPolicyEngine()
    ) -> ShieldSnoozeResolution {
        let (outcome, updated) = policy.handleSnoozeOrOverride(
            request: .freeOrDebtSnooze,
            reasonTag: "shield",
            for: profile,
            now: now,
            calendar: calendar
        )
        var newState = state
        newState.freeSnoozesRemaining = outcome.freeSnoozesRemainingToday
        newState.debtMinutes = updated.exerciseDebtMinutes
        newState.updatedAt = now
        guard outcome.granted else {
            return ShieldSnoozeResolution(outcome: outcome, profile: profile, state: newState, relock: nil)
        }
        let rawUntil = now.addingTimeInterval(TimeInterval(outcome.deferralDurationMinutes * 60))
        // Whole-second floor guarantees the DeviceActivity relock slot (ceiled) never fires before snoozedUntil.
        let until = Date(timeIntervalSinceReferenceDate: floor(rawUntil.timeIntervalSinceReferenceDate))
        newState.snoozedUntil = until
        newState.lockEngagedAt = nil
        let relock = DeviceActivityScheduleBuilder(policy: policy, calendar: calendar).relockSlot(at: until)
        return ShieldSnoozeResolution(outcome: outcome, profile: updated, state: newState, relock: relock)
    }

    /// "Start reset": remember the intent so the app opens straight into Choose.
    public static func startReset(state: SharedLockState, now: Date) -> SharedLockState {
        var newState = state
        newState.pendingStartReset = true
        newState.updatedAt = now
        return newState
    }
}
