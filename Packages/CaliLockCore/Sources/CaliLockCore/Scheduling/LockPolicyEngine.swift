import CryptoKit
import Foundation

/// Policy engine governing active hours, call/meeting deferral, 2-minute heads-up countdown,
/// anchor vs. warm-up vs. snack cadence, stage-coupled snoozes and debt caps, 1-tap Active Recovery
/// substitutions, and cryptographically signed cross-device completion tokens.
public struct LockPolicyEngine: LockPolicyEvaluating, Sendable {
    /// Mandatory heads-up countdown duration before engaging a lock (`2 minutes`).
    public static let headsUpLeadSeconds: TimeInterval = 120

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

    private static let freeSnoozeMarker = "snooze:free"
    private static let debtSnoozeMarker = "snooze:debt"
    private static let emergencyEscapeDefaultReason = "emergency_escape"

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
                message: "Outside configured active hours — locks resume at your next active window."
            )
        }

        // 2. Respect active snooze deferral.
        if let snoozedUntil, now < snoozedUntil {
            let nextKind = determineSessionKind(
                for: profile,
                triggerDate: snoozedUntil,
                now: now,
                calendar: calendar
            )
            return LockScheduleDecision(
                action: .deferred,
                sessionKind: nextKind,
                nextTriggerDate: snoozedUntil,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: .snoozed,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Lock snoozed until \(Self.formattedTime(snoozedUntil, calendar: calendar))."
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
        if let snoozedUntil, now >= snoozedUntil {
            let completedAfterSnooze = lastSessionEndedAt.map { $0 >= snoozedUntil } ?? false
            if !completedAfterSnooze {
                scheduledTriggerDate = min(scheduledTriggerDate, snoozedUntil)
            }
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
                message: "Active call or meeting detected — lock automatically deferred."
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
                message: "Time for your \(Self.sessionLabel(nextKind, stage: profile.currentStage)) — pick Floor or Standing Quiet."
            )
        }

        if secondsUntilTrigger <= Self.headsUpLeadSeconds {
            let remainingSec = max(1, Int(ceil(secondsUntilTrigger)))
            return LockScheduleDecision(
                action: .headsUp,
                sessionKind: nextKind,
                nextTriggerDate: scheduledTriggerDate,
                headsUpLeadSeconds: Self.headsUpLeadSeconds,
                deferralReason: nil,
                strictness: strictness,
                freeSnoozesRemainingToday: freeRemaining,
                pendingDebtMinutes: pendingDebt,
                message: "Heads-up: your \(Self.sessionLabel(nextKind, stage: profile.currentStage)) starts in \(remainingSec)s."
            )
        }

        let clampedTrigger: Date?
        if profile.activeHours.isWithinActiveHours(scheduledTriggerDate, calendar: calendar) {
            clampedTrigger = scheduledTriggerDate
        } else {
            clampedTrigger = profile.activeHours.nextActiveWindowStart(after: scheduledTriggerDate, calendar: calendar)
        }

        return LockScheduleDecision(
            action: .none,
            sessionKind: nextKind,
            nextTriggerDate: clampedTrigger,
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
                message: "Swapped to a gentle Active Recovery mobility session — no debt added."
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
                    denialReason: "Free snoozes are unavailable in \(stage.displayName). Use a debt-only override with a reason tag (max 1/day) or swap to Active Recovery.",
                    message: "Snooze denied in \(stage.displayName): 0 free snoozes available."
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
                    message: "Snoozed for \(Self.snoozeDurationMinutes) minutes (\(nextFreeRemaining) free snooze(s) remaining today)."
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
                    denialReason: "Exercise Debt cap (\(maxDebt) min) reached — complete your anchor or swap to Active Recovery.",
                    message: "Cannot borrow more Exercise Debt (at \(currentDebt)/\(maxDebt) min cap)."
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
                message: "Snoozed for \(Self.snoozeDurationMinutes) minutes (+\(addedDebt)m Exercise Debt; total \(updated.exerciseDebtMinutes)m)."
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
                    denialReason: "A non-empty reason tag is required for a debt-only override.",
                    message: "Override denied: please provide a brief reason tag."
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
                    denialReason: "Daily limit reached: at most \(Self.strictMaxDailyOverrides) debt-only override is permitted per day.",
                    message: "Override denied: daily debt-only override limit reached."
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
                    denialReason: "Exercise Debt cap (\(maxDebt) min) reached — complete your anchor or swap to Active Recovery.",
                    message: "Override denied: Exercise Debt cap reached (\(currentDebt)/\(maxDebt) min)."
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
                message: "Debt-only override granted for \(Self.snoozeDurationMinutes) minutes (+\(addedDebt)m debt; total \(updated.exerciseDebtMinutes)m)."
            )
            return (outcome, updated)
        }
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
                  !reason.hasPrefix("snooze:")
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
            return calendar.date(byAdding: .minute, value: startMinute, to: startOfToday) ?? startOfToday
        } else {
            let comps = calendar.dateComponents([.hour, .minute], from: date)
            let minuteOfDay = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            let baseDay = minuteOfDay < endMinute
                ? (calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday)
                : startOfToday
            return calendar.date(byAdding: .minute, value: startMinute, to: baseDay) ?? baseDay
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

    private static func sessionLabel(_ kind: SessionKind, stage: ProgressionStage) -> String {
        switch kind {
        case .anchor: "\(stage.anchorDurationMinutes)-min \(stage.displayName) anchor"
        case .morningWarmup: "5-min morning warm-up"
        case .exerciseSnack: "\(stage.snackDurationSeconds)s exercise snack"
        case .activeRecovery: "Active Recovery mobility session"
        }
    }

    private static func formattedTime(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        return String(format: "%02d:%02d", hour, minute)
    }
}
