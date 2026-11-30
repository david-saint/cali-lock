import CryptoKit
import Foundation

/// Policy engine governing active hours, call/meeting deferral, 2-minute heads-up countdown,
/// anchor vs. warm-up vs. snack cadence, stage-coupled snoozes and debt caps, 1-tap Active Recovery
/// substitutions, and cryptographically signed cross-device completion tokens.
public struct LockPolicyEngine: LockPolicyEvaluating, Sendable {
    /// Mandatory heads-up countdown duration before engaging a lock (`2 minutes`).
    public static let headsUpLeadSeconds: TimeInterval = 120

    /// Whole minutes a heads-up announces with `remainingSeconds` to go: whole minutes rounded down, except that the
    /// last 10 seconds before a minute count as that minute, so a heads-up first seen a tick late (110–119 s) still
    /// says "two minutes". `0` under a minute, which the copy reads as "under a minute".
    public static func headsUpMinutes(remainingSeconds: TimeInterval) -> Int {
        remainingSeconds < 60 ? 0 : Int((remainingSeconds + 10) / 60)
    }

    /// Deferral buffer applied when an active call, mic, camera, or meeting is in progress (`2 minutes`).
    public static let postCallDeferralSeconds: TimeInterval = 120

    /// Standard snooze / debt-override deferral duration in minutes (`15 minutes`).
    public static let snoozeDurationMinutes: Int = 15

    /// Exercise Debt accrued per borrowed snooze or strict debt-only override (`+2 minutes`).
    public static let debtPerBorrowMinutes: Int = 2

    /// Required deliberate hold duration in seconds for a Stage 3/4 debt-only override (`30 seconds`).
    public static let strictOverrideHoldSeconds: Int = 30

    /// Required deliberate hold duration in seconds for an emergency escape (`15 seconds`).
    public static let emergencyEscapeHoldSeconds: Int = 15

    /// Maximum debt-only overrides permitted per day in Stage 3 / Stage 4 (`1/day`).
    public static let strictMaxDailyOverrides: Int = 1

    /// Duration in minutes from active-window start defining the morning wave cutoff for Stage 3 (`3 hours`).
    private static let morningWaveWindowMinutes: Int = 180

    public static let snoozeMarkerPrefix = "snooze:"
    public static let freeSnoozeMarker = "snooze:free"
    public static let debtSnoozeMarker = "snooze:debt"
    public static let emergencyEscapeDefaultReason = "emergency_escape"

    private let progressionEngine: ProgressionEngine
    private let completionCalendar: Calendar

    public init(
        progressionEngine: ProgressionEngine = ProgressionEngine(),
        calendar: Calendar = .current
    ) {
        self.progressionEngine = progressionEngine
        self.completionCalendar = calendar
    }

    // MARK: - Schedule Evaluation

    public func evaluateSchedule(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        notBefore: Date?,
        isInActiveCallOrMeeting: Bool,
        calendar: Calendar
    ) -> LockScheduleDecision {
        let strictness = profile.currentStage.lockStrictness
        let freeRemaining = freeSnoozesRemainingToday(for: profile, now: now, calendar: calendar)
        let pendingDebt = max(0, profile.exerciseDebtMinutes)

        // 1. Respect configured Active Hours window.
        guard profile.activeHours.isWithinActiveHours(now, calendar: calendar) else {
            let nextWindowStart = profile.activeHours.nextActiveWindowStart(after: now, calendar: calendar)
            return LockScheduleDecision(
                action: .deferred,
                sessionKind: nil,
                nextTriggerDate: nextWindowStart,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: .outsideActiveHours,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Outside your active hours. Locks resume when they start."
            )
        }

        // 2. Respect active snooze deferral.
        // Always report `.snoozed` while `now < snoozedUntil` (even when `notBefore >= snoozedUntil`)
        // so PausePolicy never allows stacking a proactive pause on top of a running snooze, while
        // still honoring `notBefore` as a lower bound on the next trigger.
        if let snoozedUntil, now < snoozedUntil {
            let effectiveTrigger = max(snoozedUntil, notBefore ?? .distantPast)
            let nextKind = determineSessionKind(
                for: profile,
                triggerDate: effectiveTrigger,
                now: now,
                calendar: calendar
            )
            return LockScheduleDecision(
                action: .deferred,
                sessionKind: nextKind,
                nextTriggerDate: effectiveTrigger,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: .snoozed,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Lock snoozed until \(Self.formattedTime(effectiveTrigger, calendar: calendar))."
            )
        }

        // 3. Compute next scheduled trigger date based on stage cadence.
        let intervalSeconds = TimeInterval(profile.effectiveSnackIntervalMinutes * 60)
        let baselineDate = computeScheduleBaseline(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            calendar: calendar
        )
        var scheduledTriggerDate = baselineDate.addingTimeInterval(intervalSeconds)

        // If a snooze has just expired and no session was completed since the snooze target,
        // the snoozed lock is now due immediately.
        if let snoozedUntil, now >= snoozedUntil, calendar.isDate(snoozedUntil, inSameDayAs: now) {
            let completedAfterSnooze = lastSessionEndedAt.map { $0 >= snoozedUntil } ?? false
            if !completedAfterSnooze {
                scheduledTriggerDate = min(scheduledTriggerDate, snoozedUntil)
            }
        }

        // Floor: nothing fires earlier than `notBefore` (launch + interval, pause end + heads-up, heads-up guard).
        if let notBefore {
            scheduledTriggerDate = max(scheduledTriggerDate, notBefore)
        }

        let nextKind = determineSessionKind(
            for: profile,
            triggerDate: scheduledTriggerDate,
            now: now,
            calendar: calendar
        )

        // 4. Respect active call / mic / camera / calendar meeting.
        if isInActiveCallOrMeeting {
            let deferredDate = max(scheduledTriggerDate, now.addingTimeInterval(Self.postCallDeferralSeconds))
            return LockScheduleDecision(
                action: .deferred,
                sessionKind: nextKind,
                nextTriggerDate: deferredDate,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: .activeCallOrCamera,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "You’re on a call or in a meeting. The lock waits."
            )
        }

        // A future trigger outside active hours never heads-up: it moves to the next active window.
        // An overdue trigger (<= now) is never clamped; `now` is already inside active hours (step 1).
        if scheduledTriggerDate > now,
           !profile.activeHours.isWithinActiveHours(scheduledTriggerDate, calendar: calendar) {
            return LockScheduleDecision(
                action: .none,
                sessionKind: nextKind,
                nextTriggerDate: profile.activeHours.nextActiveWindowStart(after: scheduledTriggerDate, calendar: calendar),
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: nil,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Next \(Self.sessionLabel(nextKind, stage: profile.currentStage)) scheduled."
            )
        }

        // 5. Evaluate lock engagement vs. mandatory 2-minute heads-up vs. idle wait.
        let secondsUntilTrigger = scheduledTriggerDate.timeIntervalSince(now)

        if secondsUntilTrigger <= 0 {
            return LockScheduleDecision(
                action: .engageLock,
                sessionKind: nextKind,
                nextTriggerDate: scheduledTriggerDate,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: nil,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Time for your \(Self.sessionLabel(nextKind, stage: profile.currentStage)). Pick Floor or Standing quiet."
            )
        }

        if secondsUntilTrigger <= Self.headsUpLeadSeconds {
            let minutes = Self.headsUpMinutes(remainingSeconds: secondsUntilTrigger)
            return LockScheduleDecision(
                action: .headsUp,
                sessionKind: nextKind,
                nextTriggerDate: scheduledTriggerDate,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: nil,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Heads-up: your \(Self.sessionLabel(nextKind, stage: profile.currentStage)) starts in \(minutes == 0 ? "under a minute" : SpokenNumbers.minutes(minutes))."
            )
        }

        // The trigger is in the future, so the outside-hours check above already clamped it if needed.
        return LockScheduleDecision(
            action: .none,
            sessionKind: nextKind,
            nextTriggerDate: scheduledTriggerDate,
            headsUpLeadSeconds: Self.headsUpLeadSeconds,
            deferralReason: nil,
            strictness: strictness,
            freeSnoozesRemainingToday: freeRemaining,
            pendingDebtMinutes: pendingDebt,
            message: "Next \(Self.sessionLabel(nextKind, stage: profile.currentStage)) scheduled."
        )
    }

    // MARK: - Snooze, Debt Override, Active Recovery Swap & Emergency Escape

    public func handleSnoozeOrOverride(
        request: SnoozeRequestKind,
        reasonTag: String?,
        for profile: UserProgressionProfile,
        now: Date,
        calendar: Calendar
    ) -> (outcome: SnoozeOutcome, updatedProfile: UserProgressionProfile) {
        var updated = profile
        let stage = profile.currentStage
        let maxDebt = max(0, profile.maxExerciseDebtMinutes)
        let currentDebt = max(0, profile.exerciseDebtMinutes)
        let trimmedReason = reasonTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let freeRemaining = freeSnoozesRemainingToday(for: profile, now: now, calendar: calendar)

        switch request {
        case .activeRecoverySwap:
            let outcome = SnoozeOutcome(
                granted: true,
                deferralDurationMinutes: 0,
                usedFreeSnooze: false,
                addedDebtMinutes: 0,
                newTotalDebtMinutes: currentDebt,
                freeSnoozesRemainingToday: freeRemaining,
                requiresHoldSeconds: 0,
                requiresReasonTag: false,
                swappedToActiveRecovery: true,
                denialReason: nil,
                message: "Swapped to a gentle Active Recovery session. No debt added."
            )
            return (outcome, updated)

        case .emergencyEscape:
            let escapeEntry = SessionLogEntry(
                date: now,
                kind: .anchor,
                stageAtSession: stage,
                exerciseIds: [],
                patternsWorked: [],
                durationSeconds: 0,
                completed: false,
                averageFormScore: 0,
                averageFusedScore: 0,
                reportedRPE: nil,
                snoozeCountBeforeCompletion: 0,
                usedActiveRecoverySwap: false,
                usedEmergencyOverride: true,
                overrideReason: (trimmedReason?.isEmpty == false) ? trimmedReason : Self.emergencyEscapeDefaultReason
            )
            updated.history.append(escapeEntry)

            let outcome = SnoozeOutcome(
                granted: true,
                deferralDurationMinutes: Self.snoozeDurationMinutes,
                usedFreeSnooze: false,
                addedDebtMinutes: 0,
                newTotalDebtMinutes: currentDebt,
                freeSnoozesRemainingToday: freeRemaining,
                requiresHoldSeconds: Self.emergencyEscapeHoldSeconds,
                requiresReasonTag: false,
                swappedToActiveRecovery: false,
                denialReason: nil,
                message: "Emergency escape logged cleanly. Lock released safely."
            )
            return (outcome, updated)

        case .freeOrDebtSnooze:
            // Stage 3 & Stage 4 (Strict): 0 free snoozes; must use debtOnlyOverride with reason tag.
            if stage >= .resilience {
                let outcome = SnoozeOutcome(
                    granted: false,
                    deferralDurationMinutes: 0,
                    usedFreeSnooze: false,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: 0,
                    requiresHoldSeconds: Self.strictOverrideHoldSeconds,
                    requiresReasonTag: true,
                    swappedToActiveRecovery: false,
                    denialReason: "\(stage.displayName) has no free snoozes. Use a debt override or swap to Active Recovery.",
                    message: "No free snoozes in \(stage.displayName)."
                )
                return (outcome, updated)
            }

            // Stage 1 (2 free/day) and Stage 2 (1 free/day): consume free allowance first.
            if freeRemaining > 0 {
                let snoozeEntry = SessionLogEntry(
                    date: now,
                    kind: .anchor,
                    stageAtSession: stage,
                    exerciseIds: [],
                    patternsWorked: [],
                    durationSeconds: 0,
                    completed: false,
                    averageFormScore: 0,
                    averageFusedScore: 0,
                    reportedRPE: nil,
                    snoozeCountBeforeCompletion: 1,
                    usedActiveRecoverySwap: false,
                    usedEmergencyOverride: false,
                    overrideReason: Self.freeSnoozeMarker
                )
                updated.history.append(snoozeEntry)

                let nextFreeRemaining = max(0, freeRemaining - 1)
                let outcome = SnoozeOutcome(
                    granted: true,
                    deferralDurationMinutes: Self.snoozeDurationMinutes,
                    usedFreeSnooze: true,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: nextFreeRemaining,
                    requiresHoldSeconds: 0,
                    requiresReasonTag: false,
                    swappedToActiveRecovery: false,
                    denialReason: nil,
                    message: "Snoozed for \(SpokenNumbers.minutes(Self.snoozeDurationMinutes)). " + (nextFreeRemaining == 0
                        ? "No free snoozes left today."
                        : "\(SpokenNumbers.sentenceStartWord(nextFreeRemaining)) free \(nextFreeRemaining == 1 ? "snooze" : "snoozes") left today.")
                )
                return (outcome, updated)
            }

            // Free snoozes exhausted in Stage 1/2 -> borrow +2 min Exercise Debt up to cap.
            guard currentDebt < maxDebt else {
                let outcome = SnoozeOutcome(
                    granted: false,
                    deferralDurationMinutes: 0,
                    usedFreeSnooze: false,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: 0,
                    requiresHoldSeconds: 0,
                    requiresReasonTag: false,
                    swappedToActiveRecovery: false,
                    denialReason: Self.debtCapReason(maxDebt),
                    message: "You can’t borrow more. Your debt is at its \(SpokenNumbers.minuteAdjective(maxDebt)) limit."
                )
                return (outcome, updated)
            }

            let addedDebt = min(Self.debtPerBorrowMinutes, maxDebt - currentDebt)
            updated.exerciseDebtMinutes = currentDebt + addedDebt

            let debtReason: String
            if let trimmedReason, !trimmedReason.isEmpty {
                debtReason = "\(Self.debtSnoozeMarker):\(trimmedReason)"
            } else {
                debtReason = Self.debtSnoozeMarker
            }

            let debtEntry = SessionLogEntry(
                date: now,
                kind: .anchor,
                stageAtSession: stage,
                exerciseIds: [],
                patternsWorked: [],
                durationSeconds: 0,
                completed: false,
                averageFormScore: 0,
                averageFusedScore: 0,
                reportedRPE: nil,
                snoozeCountBeforeCompletion: 1,
                usedActiveRecoverySwap: false,
                usedEmergencyOverride: false,
                overrideReason: debtReason
            )
            updated.history.append(debtEntry)

            let outcome = SnoozeOutcome(
                granted: true,
                deferralDurationMinutes: Self.snoozeDurationMinutes,
                usedFreeSnooze: false,
                addedDebtMinutes: addedDebt,
                newTotalDebtMinutes: updated.exerciseDebtMinutes,
                freeSnoozesRemainingToday: 0,
                requiresHoldSeconds: 0,
                requiresReasonTag: false,
                swappedToActiveRecovery: false,
                denialReason: nil,
                message: "Snoozed for \(SpokenNumbers.minutes(Self.snoozeDurationMinutes)). "
                    + Self.debtAddedSentence(added: addedDebt, total: updated.exerciseDebtMinutes)
            )
            return (outcome, updated)

        case .debtOnlyOverride:
            guard let reason = trimmedReason, !reason.isEmpty else {
                let outcome = SnoozeOutcome(
                    granted: false,
                    deferralDurationMinutes: 0,
                    usedFreeSnooze: false,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: freeRemaining,
                    requiresHoldSeconds: Self.strictOverrideHoldSeconds,
                    requiresReasonTag: true,
                    swappedToActiveRecovery: false,
                    denialReason: "Add a short reason to use a debt override.",
                    message: "Add a short reason to use a debt override."
                )
                return (outcome, updated)
            }

            let overridesUsedToday = debtOverridesUsedToday(for: profile, now: now, calendar: calendar)
            guard overridesUsedToday < Self.strictMaxDailyOverrides else {
                let outcome = SnoozeOutcome(
                    granted: false,
                    deferralDurationMinutes: 0,
                    usedFreeSnooze: false,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: freeRemaining,
                    requiresHoldSeconds: Self.strictOverrideHoldSeconds,
                    requiresReasonTag: true,
                    swappedToActiveRecovery: false,
                    denialReason: "You’ve used today’s debt override. One a day.",
                    message: "You’ve used today’s debt override. One a day."
                )
                return (outcome, updated)
            }

            guard currentDebt < maxDebt else {
                let outcome = SnoozeOutcome(
                    granted: false,
                    deferralDurationMinutes: 0,
                    usedFreeSnooze: false,
                    addedDebtMinutes: 0,
                    newTotalDebtMinutes: currentDebt,
                    freeSnoozesRemainingToday: freeRemaining,
                    requiresHoldSeconds: Self.strictOverrideHoldSeconds,
                    requiresReasonTag: true,
                    swappedToActiveRecovery: false,
                    denialReason: Self.debtCapReason(maxDebt),
                    message: "Override not available. Your debt is at its \(SpokenNumbers.minuteAdjective(maxDebt)) limit."
                )
                return (outcome, updated)
            }

            let addedDebt = min(Self.debtPerBorrowMinutes, maxDebt - currentDebt)
            updated.exerciseDebtMinutes = currentDebt + addedDebt

            let overrideEntry = SessionLogEntry(
                date: now,
                kind: .anchor,
                stageAtSession: stage,
                exerciseIds: [],
                patternsWorked: [],
                durationSeconds: 0,
                completed: false,
                averageFormScore: 0,
                averageFusedScore: 0,
                reportedRPE: nil,
                snoozeCountBeforeCompletion: 1,
                usedActiveRecoverySwap: false,
                usedEmergencyOverride: false,
                overrideReason: reason
            )
            updated.history.append(overrideEntry)

            let outcome = SnoozeOutcome(
                granted: true,
                deferralDurationMinutes: Self.snoozeDurationMinutes,
                usedFreeSnooze: false,
                addedDebtMinutes: addedDebt,
                newTotalDebtMinutes: updated.exerciseDebtMinutes,
                freeSnoozesRemainingToday: freeRemaining,
                requiresHoldSeconds: Self.strictOverrideHoldSeconds,
                requiresReasonTag: true,
                swappedToActiveRecovery: false,
                denialReason: nil,
                message: "Override granted for \(SpokenNumbers.minutes(Self.snoozeDurationMinutes)). "
                    + Self.debtAddedSentence(added: addedDebt, total: updated.exerciseDebtMinutes)
            )
            return (outcome, updated)
        }
    }

    private static func debtCapReason(_ maxDebt: Int) -> String {
        "Your exercise debt is at its \(SpokenNumbers.minuteAdjective(maxDebt)) limit. Finish your anchor or swap to Active Recovery."
    }

    /// "Two more minutes of exercise debt, four minutes in total."
    private static func debtAddedSentence(added: Int, total: Int) -> String {
        "\(SpokenNumbers.sentenceStartWord(added)) more \(added == 1 ? "minute" : "minutes") of exercise debt, "
            + "\(SpokenNumbers.minutes(total)) in total."
    }

    // MARK: - Active Recovery Substitution

    public func activeRecoverySubstitution(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> WorkoutPlan {
        progressionEngine.generateWorkoutPlan(
            kind: .activeRecovery,
            for: profile,
            catalog: catalog,
            asOf: referenceDate,
            calendar: calendar
        )
    }

    // MARK: - Completion Recording & Token Signing

    public func recordCompletion(
        entry: SessionLogEntry,
        for profile: UserProgressionProfile,
        sourceDeviceName: String,
        sensorMode: SensorMode,
        now: Date
    ) -> (token: WorkoutCompletionToken, updatedProfile: UserProgressionProfile) {
        var updated = profile

        let alreadyCreditedToday = profile.history.contains { existing in
            ProgressionEngine.isQualifyingCompletion(existing)
                && completionCalendar.isDate(existing.date, inSameDayAs: entry.date)
        }

        updated.history.append(entry)

        // 1. Pay down applied Exercise Debt upon completed anchor session.
        if entry.kind == .anchor,
           entry.completed,
           !entry.usedEmergencyOverride,
           updated.exerciseDebtMinutes > 0 {
            let isDeload = ProgressionEngine.isDeloadWeek(
                startedAt: profile.startedAt,
                asOf: entry.date,
                calendar: completionCalendar
            )
            let baseSeconds = entry.stageAtSession.anchorDurationMinutes * 60
            let expectedBaseSeconds = isDeload
                ? Int((Double(baseSeconds) * ProgressionEngine.deloadVolumeMultiplier).rounded())
                : baseSeconds
            let extraSeconds = entry.durationSeconds - expectedBaseSeconds
            if extraSeconds >= 60 {
                let paidDownMinutes = extraSeconds / 60
                updated.exerciseDebtMinutes = max(0, updated.exerciseDebtMinutes - paidDownMinutes)
            }
        }

        // 2. Advance graceful regression re-entry countdown (at most once per calendar day).
        if updated.regressionDaysRemaining > 0,
           ProgressionEngine.isQualifyingCompletion(entry),
           !alreadyCreditedToday {
            updated.regressionDaysRemaining = max(0, updated.regressionDaysRemaining - 1)
            if updated.regressionDaysRemaining == 0, let priorStage = updated.stageBeforeRegression {
                updated.currentStage = priorStage
                updated.stageBeforeRegression = nil
            }
        }

        // 3. Issue deterministic SHA-256 signed WorkoutCompletionToken.
        let validUntil = now.addingTimeInterval(TimeInterval(updated.effectiveSnackIntervalMinutes * 60))
        let signature = Self.computeTokenSignature(
            sessionId: entry.id,
            kind: entry.kind,
            stage: entry.stageAtSession,
            completedAt: now,
            validUntil: validUntil,
            sourceDeviceName: sourceDeviceName,
            verifiedDurationSeconds: entry.durationSeconds,
            averageFusedScore: entry.averageFusedScore,
            sensorMode: sensorMode
        )

        let token = WorkoutCompletionToken(
            sessionId: entry.id,
            kind: entry.kind,
            stage: entry.stageAtSession,
            completedAt: now,
            validUntil: validUntil,
            sourceDeviceName: sourceDeviceName,
            verifiedDurationSeconds: entry.durationSeconds,
            averageFusedScore: entry.averageFusedScore,
            sensorMode: sensorMode,
            signature: signature
        )

        return (token, updated)
    }

    // MARK: - Token Verification Helpers

    /// Computes the deterministic SHA-256 signature for a `WorkoutCompletionToken` payload.
    public static func computeTokenSignature(
        sessionId: UUID,
        kind: SessionKind,
        stage: ProgressionStage,
        completedAt: Date,
        validUntil: Date,
        sourceDeviceName: String,
        verifiedDurationSeconds: Int,
        averageFusedScore: Double,
        sensorMode: SensorMode
    ) -> String {
        let canonicalPayload = [
            "calilock-token-v1",
            sessionId.uuidString,
            kind.rawValue,
            String(stage.rawValue),
            String(Int64(completedAt.timeIntervalSince1970.rounded())),
            String(Int64(validUntil.timeIntervalSince1970.rounded())),
            sourceDeviceName,
            String(verifiedDurationSeconds),
            String(Int((averageFusedScore * 10_000).rounded())),
            sensorMode.rawValue
        ].joined(separator: "|")

        let digest = SHA256.hash(data: Data(canonicalPayload.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "sha256:\(hex)"
    }

    /// Verifies that `token.signature` matches its canonical payload digest.
    public static func verifyToken(_ token: WorkoutCompletionToken) -> Bool {
        let expected = computeTokenSignature(
            sessionId: token.sessionId,
            kind: token.kind,
            stage: token.stage,
            completedAt: token.completedAt,
            validUntil: token.validUntil,
            sourceDeviceName: token.sourceDeviceName,
            verifiedDurationSeconds: token.verifiedDurationSeconds,
            averageFusedScore: token.averageFusedScore,
            sensorMode: token.sensorMode
        )
        return token.signature == expected
    }

    // MARK: - Private Helpers

    private func freeSnoozesRemainingToday(
        for profile: UserProgressionProfile,
        now: Date,
        calendar: Calendar
    ) -> Int {
        let allowance = profile.currentStage.dailyFreeSnoozes
        guard allowance > 0 else { return 0 }

        var incompleteSnoozes = 0
        var completedSnoozes = 0

        for entry in profile.history where !entry.usedEmergencyOverride
            && calendar.isDate(entry.date, inSameDayAs: now) {
            if entry.completed {
                completedSnoozes += max(0, entry.snoozeCountBeforeCompletion)
            } else if entry.snoozeCountBeforeCompletion > 0 {
                incompleteSnoozes += entry.snoozeCountBeforeCompletion
            }
        }

        let usedToday = max(incompleteSnoozes, completedSnoozes)
        return max(0, allowance - usedToday)
    }

    private func debtOverridesUsedToday(
        for profile: UserProgressionProfile,
        now: Date,
        calendar: Calendar
    ) -> Int {
        profile.history.filter { entry in
            guard !entry.completed,
                  !entry.usedEmergencyOverride,
                  entry.snoozeCountBeforeCompletion > 0,
                  let reason = entry.overrideReason,
                  !reason.hasPrefix(Self.snoozeMarkerPrefix)
            else {
                return false
            }
            return calendar.isDate(entry.date, inSameDayAs: now)
        }.count
    }

    private func computeScheduleBaseline(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        calendar: Calendar
    ) -> Date {
        if let lastSessionEndedAt, calendar.isDate(lastSessionEndedAt, inSameDayAs: now) {
            return lastSessionEndedAt
        }

        if let latestToday = profile.history
            .filter({ $0.completed && !$0.usedEmergencyOverride && calendar.isDate($0.date, inSameDayAs: now) && $0.date <= now })
            .max(by: { $0.date < $1.date }) {
            return latestToday.date
        }

        return currentActiveWindowStart(for: profile.activeHours, containing: now, calendar: calendar)
    }

    private func currentActiveWindowStart(
        for schedule: ActiveHoursSchedule,
        containing date: Date,
        calendar: Calendar
    ) -> Date {
        let isWeekend = calendar.isDateInWeekend(date)
        let startMinute = isWeekend ? schedule.weekendStartMinute : schedule.weekdayStartMinute
        let endMinute = isWeekend ? schedule.weekendEndMinute : schedule.weekdayEndMinute
        let startOfToday = calendar.startOfDay(for: date)

        if startMinute < endMinute {
            return ActiveHoursSchedule.wallClock(minute: startMinute, onDayOf: startOfToday, calendar: calendar) ?? startOfToday
        } else {
            let comps = calendar.dateComponents([.hour, .minute], from: date)
            let minuteOfDay = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            let baseDay = minuteOfDay < endMinute
                ? (calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday)
                : startOfToday
            return ActiveHoursSchedule.wallClock(minute: startMinute, onDayOf: baseDay, calendar: calendar) ?? baseDay
        }
    }

    private func determineSessionKind(
        for profile: UserProgressionProfile,
        triggerDate: Date,
        now: Date,
        calendar: Calendar
    ) -> SessionKind {
        let todayCompleted = profile.history.filter {
            $0.completed && !$0.usedEmergencyOverride && calendar.isDate($0.date, inSameDayAs: now)
        }
        let completedWarmupToday = todayCompleted.contains { $0.kind == .morningWarmup }
        let completedAnchorToday = todayCompleted.contains { $0.kind == .anchor || $0.kind == .activeRecovery }

        if profile.currentStage.includesMorningWarmup {
            let windowStart = currentActiveWindowStart(for: profile.activeHours, containing: now, calendar: calendar)
            let morningCutoff = windowStart.addingTimeInterval(TimeInterval(Self.morningWaveWindowMinutes * 60))
            let effectiveTime = max(now, triggerDate)

            if !completedWarmupToday && !completedAnchorToday && effectiveTime < morningCutoff {
                return .morningWarmup
            }
            if !completedAnchorToday && effectiveTime >= morningCutoff {
                return .anchor
            }
            return .exerciseSnack
        }

        return completedAnchorToday ? .exerciseSnack : .anchor
    }

    /// The session name inside the schedule messages, in the coach's prose: "five-minute Ignition anchor",
    /// "five-minute morning warm-up", "60-second exercise snack", "Active Recovery session" (the feature's name
    /// keeps its capitals).
    private static func sessionLabel(_ kind: SessionKind, stage: ProgressionStage) -> String {
        switch kind {
        case .anchor:
            "\(SpokenNumbers.minuteAdjective(stage.anchorDurationMinutes)) \(stage.displayName) anchor"
        case .morningWarmup:
            "\(SpokenNumbers.minuteAdjective(stage.morningWarmupDurationMinutes > 0 ? stage.morningWarmupDurationMinutes : 5)) morning warm-up"
        case .exerciseSnack:
            "\(stage.snackDurationSeconds)-second exercise snack"
        case .activeRecovery:
            "Active Recovery session"
        }
    }

    private static func formattedTime(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        return String(format: "%02d:%02d", hour, minute)
    }
}
