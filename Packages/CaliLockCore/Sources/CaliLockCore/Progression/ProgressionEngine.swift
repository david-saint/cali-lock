import Foundation

/// Habit and biomechanical progression engine implementing the 4-stage coupled ladder
/// (`ignition` 5m → `momentum` 10m → `resilience` 15m daily wave → `mastery` 15m full circuit),
/// objective readiness gates, 6-week tendon adaptation locking, 48-hour movement-pattern recovery,
/// graceful 3-day regression with re-entry restoration, and every-5th-week −30% deloads.
public struct ProgressionEngine: ProgressionManaging, Sendable {
    /// Minimum rolling completed days out of the last 10 required for Stage 1 → 2 promotion.
    public static let stage1MinCompletedDaysInLast10: Int = 8

    /// Maximum rolling average RPE (when logged) allowed for Stage 1 → 2 promotion.
    public static let stage1MaxAverageRPE: Double = 7.0

    /// Exclusive upper bound on rolling snooze rate (`< 25%`) for Stage 1 → 2 promotion.
    public static let stage1MaxSnoozeRateExclusive: Double = 0.25

    /// Minimum completed 10m+ anchor sessions required for Stage 2 → 3 promotion.
    public static let stage2MinCompletedAnchors: Int = 10

    /// Minimum average form score (`≥ 80%`) required for Stage 2 → 3 promotion.
    public static let stage2MinAverageFormScore: Double = 0.80

    /// Maximum carried exercise debt minutes (`≤ 4 min`) allowed for Stage 2 → 3 promotion.
    public static let stage2MaxDebtMinutes: Int = 4

    /// Minimum completed 15m+ anchor sessions required for Stage 3 → 4 promotion.
    public static let stage3MinCompletedAnchors: Int = 12

    /// Minimum tendon adaptation elapsed days (`6 weeks = 42 days`) before Stage 4 / Tier 4 unlocks.
    public static let minTendonPrepDaysForTier4: Int = 42

    /// Minimum tendon adaptation elapsed weeks (`6 weeks`) before Stage 4 / Tier 4 unlocks.
    public static let minTendonPrepWeeksForTier4: Int = 6

    /// Movement-pattern recovery window in seconds (`48 hours`).
    public static let patternRecoveryWindowSeconds: TimeInterval = 48 * 3_600

    /// Consecutive missed calendar days that trigger graceful 1-stage regression.
    public static let missedDaysForRegression: Int = 3

    /// Number of re-entry workout days spent at the regressed stage before restoring prior stage.
    public static let regressionReentryDays: Int = 3

    /// Training week cadence for automatic deload weeks (Week 5, Week 10, Week 15, …).
    public static let deloadWeekInterval: Int = 5

    /// Volume multiplier applied during deload weeks (`−30%` volume).
    public static let deloadVolumeMultiplier: Double = 0.70

    /// Default duration in seconds for a Stage 3 morning warm-up session (`5 minutes`).
    public static let morningWarmupDurationSeconds: Int = 5 * 60

    /// Default duration in seconds for a gentle verified Active Recovery session (`3 minutes`).
    public static let activeRecoveryDurationSeconds: Int = 3 * 60

    /// Alternating A/B strength splits covering all 5 strength movement patterns with zero overlap.
    private static let splitAPatterns: [MovementPattern] = [.push, .squat]
    private static let splitBPatterns: [MovementPattern] = [.pull, .hinge, .core]

    /// Minimum distinct moves per anchor circuit before a cardio/mobility slot is added.
    public static let minimumCircuitMoves: Int = 3

    public init() {}

    // MARK: - Readiness Evaluation

    public func evaluateReadiness(
        for profile: UserProgressionProfile,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> ReadinessEvaluation {
        let relevantHistory = profile.history
            .filter { $0.date <= referenceDate }
            .sorted { $0.date < $1.date }

        let elapsedDays = Self.elapsedCalendarDays(from: profile.startedAt, to: referenceDate, calendar: calendar)
        let weeksTendonPrep = elapsedDays / 7
        let tier4Unlocked = elapsedDays >= Self.minTendonPrepDaysForTier4
        let trainingWeekNumber = weeksTendonPrep + 1
        let isDeloadWeek = trainingWeekNumber > 0 && trainingWeekNumber % Self.deloadWeekInterval == 0

        let rollingWindowEntries = Self.entriesInRollingWindow(
            from: relevantHistory,
            days: 10,
            endingOn: referenceDate,
            calendar: calendar
        )
        let completedDaysLast10 = Self.distinctQualifyingDayCount(
            in: rollingWindowEntries,
            calendar: calendar
        )
        let rollingCompletionRate = Double(completedDaysLast10) / 10.0

        let rollingAverageRPE = Self.averageLoggedRPE(in: rollingWindowEntries)
        let rollingSnoozeRate = Self.computeRollingSnoozeRate(
            in: rollingWindowEntries,
            calendar: calendar
        )
        let rollingAverageFormScore = Self.computeRollingAverageFormScore(
            for: profile.currentStage,
            history: relevantHistory,
            rollingWindowEntries: rollingWindowEntries
        )

        let consecutiveMissedDays = Self.computeConsecutiveMissedDays(
            startedAt: profile.startedAt,
            history: relevantHistory,
            asOf: referenceDate,
            calendar: calendar
        )

        // Check active graceful regression / re-entry restoration state first.
        if profile.regressionDaysRemaining > 0 {
            let syncedRemaining = Self.syncedRegressionDaysRemaining(
                profile: profile,
                history: relevantHistory,
                asOf: referenceDate,
                calendar: calendar
            )

            if syncedRemaining == 0, let restoreStage = profile.stageBeforeRegression {
                return ReadinessEvaluation(
                    currentStage: profile.currentStage,
                    recommendedStage: restoreStage,
                    isReadyToAdvance: false,
                    shouldRegress: false,
                    isDeloadWeek: isDeloadWeek,
                    weeksTendonPrepElapsed: weeksTendonPrep,
                    tier4Unlocked: tier4Unlocked,
                    rollingCompletionRate: rollingCompletionRate,
                    rollingAverageFormScore: rollingAverageFormScore,
                    rollingAverageRPE: rollingAverageRPE,
                    rollingSnoozeRate: rollingSnoozeRate,
                    consecutiveMissedDays: consecutiveMissedDays,
                    unmetCriteria: [],
                    summary: "Re-entry complete — restoring \(restoreStage.displayName)."
                )
            }

            return ReadinessEvaluation(
                currentStage: profile.currentStage,
                recommendedStage: profile.currentStage,
                isReadyToAdvance: false,
                shouldRegress: false,
                isDeloadWeek: isDeloadWeek,
                weeksTendonPrepElapsed: weeksTendonPrep,
                tier4Unlocked: tier4Unlocked,
                rollingCompletionRate: rollingCompletionRate,
                rollingAverageFormScore: rollingAverageFormScore,
                rollingAverageRPE: rollingAverageRPE,
                rollingSnoozeRate: rollingSnoozeRate,
                consecutiveMissedDays: consecutiveMissedDays,
                unmetCriteria: ["Complete \(syncedRemaining) remaining re-entry day(s) before advancing."],
                summary: "Re-entry in progress (\(syncedRemaining) day(s) remaining in \(profile.currentStage.displayName))."
            )
        }

        if let restoreStage = profile.stageBeforeRegression {
            return ReadinessEvaluation(
                currentStage: profile.currentStage,
                recommendedStage: restoreStage,
                isReadyToAdvance: false,
                shouldRegress: false,
                isDeloadWeek: isDeloadWeek,
                weeksTendonPrepElapsed: weeksTendonPrep,
                tier4Unlocked: tier4Unlocked,
                rollingCompletionRate: rollingCompletionRate,
                rollingAverageFormScore: rollingAverageFormScore,
                rollingAverageRPE: rollingAverageRPE,
                rollingSnoozeRate: rollingSnoozeRate,
                consecutiveMissedDays: consecutiveMissedDays,
                unmetCriteria: [],
                summary: "Re-entry complete — restoring \(restoreStage.displayName)."
            )
        }

        // Check graceful regression trigger (3+ consecutive missed days).
        if consecutiveMissedDays >= Self.missedDaysForRegression {
            let regressedStage = profile.currentStage.previousStage ?? .ignition
            return ReadinessEvaluation(
                currentStage: profile.currentStage,
                recommendedStage: regressedStage,
                isReadyToAdvance: false,
                shouldRegress: true,
                isDeloadWeek: isDeloadWeek,
                weeksTendonPrepElapsed: weeksTendonPrep,
                tier4Unlocked: tier4Unlocked,
                rollingCompletionRate: rollingCompletionRate,
                rollingAverageFormScore: rollingAverageFormScore,
                rollingAverageRPE: rollingAverageRPE,
                rollingSnoozeRate: rollingSnoozeRate,
                consecutiveMissedDays: consecutiveMissedDays,
                unmetCriteria: ["\(consecutiveMissedDays) consecutive missed days — stepping into 3-day re-entry."],
                summary: "Graceful regression triggered after \(consecutiveMissedDays) missed days: \(Self.regressionReentryDays) re-entry days in \(regressedStage.displayName)."
            )
        }

        // Evaluate stage-specific readiness gate.
        var unmetCriteria: [String] = []
        let isReadyToAdvance: Bool
        let recommendedStage: ProgressionStage
        let summary: String

        switch profile.currentStage {
        case .ignition:
            if completedDaysLast10 < Self.stage1MinCompletedDaysInLast10 {
                unmetCriteria.append(
                    "Complete at least \(Self.stage1MinCompletedDaysInLast10) of the last 10 days (\(completedDaysLast10)/\(Self.stage1MinCompletedDaysInLast10))."
                )
            }
            if let avgRPE = rollingAverageRPE, avgRPE > Self.stage1MaxAverageRPE {
                unmetCriteria.append(
                    "Keep average RPE at or below \(String(format: "%.1f", Self.stage1MaxAverageRPE)) (currently \(String(format: "%.1f", avgRPE)))."
                )
            }
            if rollingSnoozeRate >= Self.stage1MaxSnoozeRateExclusive {
                let pct = Int((rollingSnoozeRate * 100).rounded())
                unmetCriteria.append("Keep rolling snooze rate under 25% (currently \(pct)%).")
            }
            isReadyToAdvance = unmetCriteria.isEmpty
            recommendedStage = isReadyToAdvance ? .momentum : .ignition
            summary = isReadyToAdvance
                ? "Stage 1 readiness met — ready to advance to Stage 2: Momentum (10 min)."
                : "Building habit consistency in Stage 1: Ignition."

        case .momentum:
            let completed10mAnchors = relevantHistory.filter { entry in
                entry.kind == .anchor
                    && entry.completed
                    && !entry.usedEmergencyOverride
                    && entry.durationSeconds >= 10 * 60
            }
            if completed10mAnchors.count < Self.stage2MinCompletedAnchors {
                unmetCriteria.append(
                    "Complete at least \(Self.stage2MinCompletedAnchors) 10m+ anchors (\(completed10mAnchors.count)/\(Self.stage2MinCompletedAnchors))."
                )
            }
            if rollingAverageFormScore < Self.stage2MinAverageFormScore {
                let pct = Int((rollingAverageFormScore * 100).rounded())
                unmetCriteria.append("Reach average form score of at least 80% (currently \(pct)%).")
            }
            if profile.exerciseDebtMinutes > Self.stage2MaxDebtMinutes {
                unmetCriteria.append(
                    "Keep exercise debt at or below \(Self.stage2MaxDebtMinutes) min (currently \(profile.exerciseDebtMinutes) min)."
                )
            }
            isReadyToAdvance = unmetCriteria.isEmpty
            recommendedStage = isReadyToAdvance ? .resilience : .momentum
            summary = isReadyToAdvance
                ? "Stage 2 readiness met — ready to advance to Stage 3: Resilience (15 min daily wave)."
                : "Building 10-minute capacity and form quality in Stage 2: Momentum."

        case .resilience:
            let completed15mAnchors = relevantHistory.filter { entry in
                entry.kind == .anchor
                    && entry.completed
                    && !entry.usedEmergencyOverride
                    && entry.durationSeconds >= 15 * 60
            }
            if completed15mAnchors.count < Self.stage3MinCompletedAnchors {
                unmetCriteria.append(
                    "Complete at least \(Self.stage3MinCompletedAnchors) 15m+ anchors (\(completed15mAnchors.count)/\(Self.stage3MinCompletedAnchors))."
                )
            }
            if elapsedDays < Self.minTendonPrepDaysForTier4 {
                let remainingDays = Self.minTendonPrepDaysForTier4 - elapsedDays
                unmetCriteria.append(
                    "Complete at least 6 weeks (42 days) of tendon prep (\(elapsedDays)/42 days; \(remainingDays) day(s) remaining)."
                )
            }
            isReadyToAdvance = unmetCriteria.isEmpty
            recommendedStage = isReadyToAdvance ? .mastery : .resilience
            summary = isReadyToAdvance
                ? "Stage 3 readiness and 6-week tendon prep met — ready to advance to Stage 4: Mastery."
                : "Building 15-minute endurance and tendon adaptation in Stage 3: Resilience."

        case .mastery:
            isReadyToAdvance = false
            recommendedStage = .mastery
            summary = isDeloadWeek
                ? "Stage 4: Mastery — Week \(trainingWeekNumber) deload (−30% volume for joint recovery)."
                : "Stage 4: Mastery — self-sustaining 15-minute circuits."
        }

        return ReadinessEvaluation(
            currentStage: profile.currentStage,
            recommendedStage: recommendedStage,
            isReadyToAdvance: isReadyToAdvance,
            shouldRegress: false,
            isDeloadWeek: isDeloadWeek,
            weeksTendonPrepElapsed: weeksTendonPrep,
            tier4Unlocked: tier4Unlocked,
            rollingCompletionRate: rollingCompletionRate,
            rollingAverageFormScore: rollingAverageFormScore,
            rollingAverageRPE: rollingAverageRPE,
            rollingSnoozeRate: rollingSnoozeRate,
            consecutiveMissedDays: consecutiveMissedDays,
            unmetCriteria: unmetCriteria,
            summary: summary
        )
    }

    // MARK: - Profile Progression Update

    public func applyProgressionUpdate(
        to profile: UserProgressionProfile,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> UserProgressionProfile {
        var updated = profile
        let relevantHistory = profile.history
            .filter { $0.date <= referenceDate }
            .sorted { $0.date < $1.date }

        // 1. Handle active graceful regression / re-entry restoration.
        if updated.regressionDaysRemaining > 0 {
            let syncedRemaining = Self.syncedRegressionDaysRemaining(
                profile: updated,
                history: relevantHistory,
                asOf: referenceDate,
                calendar: calendar
            )
            updated.regressionDaysRemaining = syncedRemaining
            if syncedRemaining == 0, let restoreStage = updated.stageBeforeRegression {
                updated.currentStage = restoreStage
                updated.stageBeforeRegression = nil
            }
            return updated
        }

        if let restoreStage = updated.stageBeforeRegression {
            updated.currentStage = restoreStage
            updated.stageBeforeRegression = nil
            return updated
        }

        // 2. Evaluate readiness / regression triggers.
        let evaluation = evaluateReadiness(for: updated, asOf: referenceDate, calendar: calendar)

        if evaluation.shouldRegress {
            updated.stageBeforeRegression = updated.currentStage
            updated.currentStage = updated.currentStage.previousStage ?? .ignition
            updated.regressionDaysRemaining = Self.regressionReentryDays
            return updated
        }

        if evaluation.isReadyToAdvance, let nextStage = updated.currentStage.nextStage {
            updated.currentStage = nextStage
        }

        return updated
    }

    // MARK: - 48-Hour Movement-Pattern Recovery

    public func patternsInRecovery(
        for profile: UserProgressionProfile,
        asOf referenceDate: Date
    ) -> Set<MovementPattern> {
        var recovering = Set<MovementPattern>()
        for entry in profile.history {
            guard entry.kind == .anchor,
                  entry.completed,
                  !entry.usedEmergencyOverride
            else {
                continue
            }

            let age = referenceDate.timeIntervalSince(entry.date)
            guard age >= 0, age < Self.patternRecoveryWindowSeconds else {
                continue
            }

            for pattern in entry.patternsWorked where pattern.isStrengthPattern {
                recovering.insert(pattern)
            }
        }
        return recovering
    }

    // MARK: - Workout Plan Assembly

    public func generateWorkoutPlan(
        kind: SessionKind,
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> WorkoutPlan {
        let evaluation = evaluateReadiness(for: profile, asOf: referenceDate, calendar: calendar)
        let stage = profile.currentStage
        let weeksTendonPrep = evaluation.weeksTendonPrepElapsed
        let isDeload = evaluation.isDeloadWeek
        let isRegression = profile.regressionDaysRemaining > 0
        let effectiveMaxTier = min(stage.maxExerciseTier, evaluation.tier4Unlocked ? 4 : 3)
        let effectiveMinTier = min(stage.minExerciseTier, effectiveMaxTier)

        switch kind {
        case .anchor:
            return buildAnchorPlan(
                for: profile,
                catalog: catalog,
                stage: stage,
                minTier: effectiveMinTier,
                maxTier: effectiveMaxTier,
                weeksTendonPrep: weeksTendonPrep,
                isDeload: isDeload,
                isRegression: isRegression,
                asOf: referenceDate
            )

        case .morningWarmup:
            return buildMorningWarmupPlan(
                for: profile,
                catalog: catalog,
                stage: stage,
                maxTier: min(2, effectiveMaxTier),
                weeksTendonPrep: weeksTendonPrep,
                isDeload: isDeload,
                isRegression: isRegression,
                asOf: referenceDate
            )

        case .exerciseSnack:
            return buildExerciseSnackPlan(
                for: profile,
                catalog: catalog,
                stage: stage,
                maxTier: effectiveMaxTier,
                weeksTendonPrep: weeksTendonPrep,
                isRegression: isRegression,
                asOf: referenceDate
            )

        case .activeRecovery:
            return buildActiveRecoveryPlan(
                for: profile,
                catalog: catalog,
                stage: stage,
                weeksTendonPrep: weeksTendonPrep,
                isRegression: isRegression,
                asOf: referenceDate
            )
        }
    }

    // MARK: - Plan Builders

    private func buildAnchorPlan(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        stage: ProgressionStage,
        minTier: Int,
        maxTier: Int,
        weeksTendonPrep: Int,
        isDeload: Bool,
        isRegression: Bool,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        let baseSeconds = stage.anchorDurationMinutes * 60
        let adjustedBaseSeconds = isDeload
            ? Int((Double(baseSeconds) * Self.deloadVolumeMultiplier).rounded())
            : baseSeconds
        let debtMinutes = max(0, min(profile.exerciseDebtMinutes, max(0, profile.maxExerciseDebtMinutes)))
        let targetDurationSeconds = adjustedBaseSeconds + debtMinutes * 60

        let recoveringPatterns = patternsInRecovery(for: profile, asOf: referenceDate)
        let candidatePatterns = selectAnchorPatterns(
            recovering: recoveringPatterns,
            profile: profile,
            catalog: catalog,
            minTier: minTier,
            maxTier: maxTier,
            weeksTendonPrep: weeksTendonPrep,
            asOf: referenceDate
        )

        let lastUsedOrder = Self.lastUsedSequenceByExerciseId(from: profile.history, asOf: referenceDate)

        var candidatesByPattern: [MovementPattern: [ExerciseSpec]] = [:]
        var activePatterns: [MovementPattern] = []
        for pattern in candidatePatterns {
            let exercises = eligibleExercises(
                for: pattern,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true,
                lastUsedOrder: lastUsedOrder
            )
            if !exercises.isEmpty {
                candidatesByPattern[pattern] = exercises
                activePatterns.append(pattern)
            }
        }

        // Circuit Option 1: a split with fewer than 3 strength slots gets a cardio/mobility slot
        // (not a strength pattern, so exempt from 48h recovery).
        if !activePatterns.isEmpty,
           activePatterns.count < Self.minimumCircuitMoves,
           !activePatterns.contains(.cardioMobility) {
            let cardio = eligibleExercises(
                for: .cardioMobility,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true,
                lastUsedOrder: lastUsedOrder
            )
            if !cardio.isEmpty {
                candidatesByPattern[.cardioMobility] = cardio
                activePatterns.append(.cardioMobility)
            }
        }

        // Ignition runs one round of different moves. Early on the split may unlock fewer moves than stations, so top
        // the round up with gentle (active-recovery grade) moves from the other strength patterns. They need no
        // recovery window, so they stay out of `scheduledPatterns` and don't shift the split.
        var topUpPatterns = Set<MovementPattern>()
        if stage == .ignition, !activePatterns.isEmpty {
            let cycle = max(1, stage.workIntervalSeconds + stage.restIntervalSeconds)
            let neededMoves = (targetDurationSeconds + cycle - 1) / cycle
            var poolSize = Set(candidatesByPattern.values.flatMap { $0.map(\.id) }).count
            for pattern in MovementPattern.allCases
            where poolSize < neededMoves && pattern.isStrengthPattern && !activePatterns.contains(pattern) {
                let gentle = eligibleExercises(
                    for: pattern,
                    minTier: minTier,
                    maxTier: maxTier,
                    equipment: profile.equipment,
                    weeksTendonPrep: weeksTendonPrep,
                    catalog: catalog,
                    preferNonActiveRecovery: false,
                    preferLowerTier: true,
                    lastUsedOrder: lastUsedOrder
                ).filter(\.isActiveRecovery)
                guard let move = gentle.first else { continue }
                candidatesByPattern[pattern] = [move]
                activePatterns.append(pattern)
                topUpPatterns.insert(pattern)
                poolSize += 1
            }
        }

        // Last-resort fallback if strength patterns had no eligible entries in a minimal catalog.
        if activePatterns.isEmpty {
            let fallback = eligibleExercises(
                for: .cardioMobility,
                minTier: 1,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: false,
                lastUsedOrder: lastUsedOrder
            )
            if !fallback.isEmpty {
                candidatesByPattern[.cardioMobility] = fallback
                activePatterns = [.cardioMobility]
            }
        }

        guard !activePatterns.isEmpty, targetDurationSeconds > 0 else {
            return WorkoutPlan(
                kind: .anchor,
                stage: stage,
                stations: [],
                totalDurationSeconds: 0,
                debtMinutesIncluded: debtMinutes,
                isDeloadAdjusted: isDeload,
                isRegressionAdjusted: isRegression,
                scheduledPatterns: [],
                framingMessage: "No eligible exercises found for your current equipment settings."
            )
        }

        let workSec = stage.workIntervalSeconds
        let restSec = stage.restIntervalSeconds
        let stations = assembleCircuitStations(
            patterns: activePatterns,
            candidatesByPattern: candidatesByPattern,
            targetDurationSeconds: targetDurationSeconds,
            workSeconds: workSec,
            restSeconds: restSec,
            // Ignition is short enough to run as one round of different moves instead of repeating them.
            prefersSingleRound: stage == .ignition
        )

        let actualTotal = stations.reduce(0) { $0 + $1.totalSeconds }
        let scheduledPatterns = Self.orderedUniquePatterns(from: stations).filter { !topUpPatterns.contains($0) }
        let framingMessage = Self.anchorFramingMessage(
            stage: stage,
            totalDurationSeconds: actualTotal,
            debtMinutes: debtMinutes,
            isDeload: isDeload,
            isRegression: isRegression,
            regressionDaysRemaining: profile.regressionDaysRemaining
        )

        return WorkoutPlan(
            kind: .anchor,
            stage: stage,
            stations: stations,
            totalDurationSeconds: actualTotal,
            debtMinutesIncluded: debtMinutes,
            isDeloadAdjusted: isDeload,
            isRegressionAdjusted: isRegression,
            scheduledPatterns: scheduledPatterns,
            framingMessage: framingMessage
        )
    }

    private func buildMorningWarmupPlan(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        stage: ProgressionStage,
        maxTier: Int,
        weeksTendonPrep: Int,
        isDeload: Bool,
        isRegression: Bool,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        let baseSeconds = Self.morningWarmupDurationSeconds
        let targetDurationSeconds = isDeload
            ? Int((Double(baseSeconds) * Self.deloadVolumeMultiplier).rounded())
            : baseSeconds

        let lastUsedOrder = Self.lastUsedSequenceByExerciseId(from: profile.history, asOf: referenceDate)
        let warmupOrder: [MovementPattern] = [.cardioMobility, .pull, .hinge, .squat]
        var candidatesByPattern: [MovementPattern: [ExerciseSpec]] = [:]
        var activePatterns: [MovementPattern] = []

        for pattern in warmupOrder {
            let exercises = eligibleExercises(
                for: pattern,
                minTier: 1,
                maxTier: max(1, maxTier),
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: false,
                preferLowerTier: true,
                lastUsedOrder: lastUsedOrder
            )
            if !exercises.isEmpty {
                candidatesByPattern[pattern] = exercises
                activePatterns.append(pattern)
            }
        }

        guard !activePatterns.isEmpty else {
            return WorkoutPlan(
                kind: .morningWarmup,
                stage: stage,
                stations: [],
                totalDurationSeconds: 0,
                isDeloadAdjusted: isDeload,
                isRegressionAdjusted: isRegression,
                scheduledPatterns: [],
                framingMessage: "No eligible warm-up exercises available."
            )
        }

        let stations = assembleCircuitStations(
            patterns: activePatterns,
            candidatesByPattern: candidatesByPattern,
            targetDurationSeconds: targetDurationSeconds,
            workSeconds: 30,
            restSeconds: 30
        )
        let actualTotal = stations.reduce(0) { $0 + $1.totalSeconds }

        return WorkoutPlan(
            kind: .morningWarmup,
            stage: stage,
            stations: stations,
            totalDurationSeconds: actualTotal,
            debtMinutesIncluded: 0,
            isDeloadAdjusted: isDeload,
            isRegressionAdjusted: isRegression,
            scheduledPatterns: Self.orderedUniquePatterns(from: stations),
            framingMessage: "Your \(Self.spokenDuration(seconds: actualTotal)) morning warm-up is ready. "
                + "Loosen your joints and prime your posture before the afternoon anchor."
        )
    }

    private func buildExerciseSnackPlan(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        stage: ProgressionStage,
        maxTier: Int,
        weeksTendonPrep: Int,
        isRegression: Bool,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        let targetDurationSeconds = stage.snackDurationSeconds
        let snackOrder: [MovementPattern] = [.cardioMobility, .pull, .squat, .hinge, .push, .core]
        var candidatesByPattern: [MovementPattern: [ExerciseSpec]] = [:]
        var activePatterns: [MovementPattern] = []

        for pattern in snackOrder {
            let exercises = eligibleExercises(
                for: pattern,
                minTier: 1,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: false,
                preferLowerTier: stage <= .momentum
            )
            if !exercises.isEmpty {
                candidatesByPattern[pattern] = exercises
                activePatterns.append(pattern)
            }
        }

        let maxDepth = activePatterns.map { candidatesByPattern[$0]?.count ?? 0 }.max() ?? 0
        var pool: [ExerciseSpec] = []
        var seenIds = Set<String>()
        for depth in 0..<maxDepth {
            for pattern in activePatterns {
                guard let candidates = candidatesByPattern[pattern], depth < candidates.count else { continue }
                let exercise = candidates[depth]
                if seenIds.insert(exercise.id).inserted {
                    pool.append(exercise)
                }
            }
        }

        guard !pool.isEmpty else {
            return WorkoutPlan(
                kind: .exerciseSnack,
                stage: stage,
                stations: [],
                totalDurationSeconds: 0,
                isRegressionAdjusted: isRegression,
                scheduledPatterns: [],
                framingMessage: "No eligible snack exercises available."
            )
        }

        let ranked = Self.rankSnackPoolByRecency(pool, history: profile.history, asOf: referenceDate)

        let stations: [WorkoutStation]
        if targetDurationSeconds <= 60 {
            let exercise = ranked[0]
            stations = [
                WorkoutStation(
                    exerciseId: exercise.id,
                    exerciseName: exercise.name,
                    pattern: exercise.pattern,
                    tier: exercise.tier,
                    workSeconds: targetDurationSeconds,
                    restSeconds: 0,
                    roundIndex: 1
                )
            ]
        } else {
            // Split 75s or 90s into two brisk movement stations summing exactly to targetDurationSeconds; the
            // session ends with the last work interval, so the last station has no rest.
            let firstTotal = targetDurationSeconds / 2
            let secondTotal = targetDurationSeconds - firstTotal
            let exA = ranked[0]
            let exB = ranked.dropFirst().first { $0.pattern != exA.pattern }
                ?? (ranked.count > 1 ? ranked[1] : exA)
            let restA = min(10, max(0, firstTotal - 20))
            stations = [
                WorkoutStation(
                    exerciseId: exA.id,
                    exerciseName: exA.name,
                    pattern: exA.pattern,
                    tier: exA.tier,
                    workSeconds: firstTotal - restA,
                    restSeconds: restA,
                    roundIndex: 1
                ),
                WorkoutStation(
                    exerciseId: exB.id,
                    exerciseName: exB.name,
                    pattern: exB.pattern,
                    tier: exB.tier,
                    workSeconds: secondTotal,
                    restSeconds: 0,
                    roundIndex: 1
                )
            ]
        }

        let actualTotal = stations.reduce(0) { $0 + $1.totalSeconds }
        return WorkoutPlan(
            kind: .exerciseSnack,
            stage: stage,
            stations: stations,
            totalDurationSeconds: actualTotal,
            debtMinutesIncluded: 0,
            isDeloadAdjusted: false,
            isRegressionAdjusted: isRegression,
            scheduledPatterns: Self.orderedUniquePatterns(from: stations),
            framingMessage: "Time for a quick \(actualTotal)-second break from sitting. Reset your posture and get the blood moving."
        )
    }

    private func buildActiveRecoveryPlan(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        stage: ProgressionStage,
        weeksTendonPrep: Int,
        isRegression: Bool,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        let lastUsedOrder = Self.lastUsedSequenceByExerciseId(from: profile.history, asOf: referenceDate)
        func sortRecoveryCandidates(_ candidates: [ExerciseSpec]) -> [ExerciseSpec] {
            candidates.sorted { lhs, rhs in
                if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
                let lhsOrder = lastUsedOrder[lhs.id] ?? 0
                let rhsOrder = lastUsedOrder[rhs.id] ?? 0
                if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
                return lhs.id < rhs.id
            }
        }

        var recoveryCandidates = sortRecoveryCandidates(
            catalog.activeRecoveryExercises
                .filter { $0.isEligible(for: profile.equipment, weeksTendonPrep: weeksTendonPrep) }
        )

        if recoveryCandidates.isEmpty {
            recoveryCandidates = sortRecoveryCandidates(
                catalog.eligibleExercises(
                    pattern: .cardioMobility,
                    minTier: 1,
                    maxTier: 2,
                    equipment: profile.equipment,
                    weeksTendonPrep: weeksTendonPrep
                )
            )
        }

        if recoveryCandidates.isEmpty {
            recoveryCandidates = sortRecoveryCandidates(
                catalog.eligibleExercises(
                    minTier: 1,
                    maxTier: 1,
                    equipment: profile.equipment,
                    weeksTendonPrep: weeksTendonPrep
                )
            )
        }

        guard !recoveryCandidates.isEmpty else {
            return WorkoutPlan(
                kind: .activeRecovery,
                stage: stage,
                stations: [],
                totalDurationSeconds: 0,
                isRegressionAdjusted: isRegression,
                scheduledPatterns: [],
                framingMessage: "No Active Recovery moves fit your current settings."
            )
        }

        let stationCount = Self.activeRecoveryDurationSeconds / 60
        var stations: [WorkoutStation] = []
        stations.reserveCapacity(stationCount)

        for idx in 0..<stationCount {
            let exercise = recoveryCandidates[idx % recoveryCandidates.count]
            stations.append(
                WorkoutStation(
                    exerciseId: exercise.id,
                    exerciseName: exercise.name,
                    pattern: exercise.pattern,
                    tier: exercise.tier,
                    workSeconds: 40,
                    restSeconds: 20,
                    roundIndex: (idx / recoveryCandidates.count) + 1
                )
            )
        }

        let actualTotal = stations.reduce(0) { $0 + $1.totalSeconds }
        return WorkoutPlan(
            kind: .activeRecovery,
            stage: stage,
            stations: stations,
            totalDurationSeconds: actualTotal,
            debtMinutesIncluded: 0,
            isDeloadAdjusted: false,
            isRegressionAdjusted: isRegression,
            scheduledPatterns: Self.orderedUniquePatterns(from: stations),
            framingMessage: "Your \(Self.spokenDuration(seconds: actualTotal)) Active Recovery session is ready. "
                + "Gentle, verified mobility keeps the blood flowing while your body recovers."
        )
    }

    // MARK: - Pattern Selection & Station Assembly Helpers

    private func selectAnchorPatterns(
        recovering: Set<MovementPattern>,
        profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        minTier: Int,
        maxTier: Int,
        weeksTendonPrep: Int,
        asOf referenceDate: Date
    ) -> [MovementPattern] {
        let splitAReady = Self.splitAPatterns.filter { !recovering.contains($0) }
        let splitBReady = Self.splitBPatterns.filter { !recovering.contains($0) }

        let splitAEligible = splitAReady.filter {
            !eligibleExercises(
                for: $0,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true
            ).isEmpty
        }
        let splitBEligible = splitBReady.filter {
            !eligibleExercises(
                for: $0,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true
            ).isEmpty
        }

        // If both splits are fully recovered (e.g., Day 0 or after a 48h+ rest), alternate
        // deterministically opposite the most recent completed anchor split.
        if !splitAEligible.isEmpty && !splitBEligible.isEmpty {
            if let lastAnchor = profile.history
                .filter({ $0.date <= referenceDate && $0.kind == .anchor && $0.completed && !$0.usedEmergencyOverride })
                .max(by: { $0.date < $1.date }) {
                let lastPatterns = Set(lastAnchor.patternsWorked)
                let lastOverlapA = lastPatterns.intersection(Self.splitAPatterns).count
                let lastOverlapB = lastPatterns.intersection(Self.splitBPatterns).count
                if lastOverlapA > lastOverlapB {
                    return splitBEligible
                }
            }
            return splitAEligible
        }

        if !splitAEligible.isEmpty {
            return splitAEligible
        }
        if !splitBEligible.isEmpty {
            return splitBEligible
        }

        // Edge case: all strength patterns were worked within 48h (e.g., 47h turnaround).
        // Pick whichever split was worked least recently so consecutive days still alternate.
        let lastWorkedByPattern = Self.lastWorkedAnchorDateByPattern(
            history: profile.history,
            asOf: referenceDate
        )
        let splitALatest = Self.splitAPatterns.compactMap { lastWorkedByPattern[$0] }.max() ?? .distantPast
        let splitBLatest = Self.splitBPatterns.compactMap { lastWorkedByPattern[$0] }.max() ?? .distantPast

        let preferredFallbackSplit = splitALatest <= splitBLatest ? Self.splitAPatterns : Self.splitBPatterns
        let secondaryFallbackSplit = splitALatest <= splitBLatest ? Self.splitBPatterns : Self.splitAPatterns

        let filteredPreferred = preferredFallbackSplit.filter {
            !eligibleExercises(
                for: $0,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true
            ).isEmpty
        }
        if !filteredPreferred.isEmpty {
            return filteredPreferred
        }

        let filteredSecondary = secondaryFallbackSplit.filter {
            !eligibleExercises(
                for: $0,
                minTier: minTier,
                maxTier: maxTier,
                equipment: profile.equipment,
                weeksTendonPrep: weeksTendonPrep,
                catalog: catalog,
                preferNonActiveRecovery: true
            ).isEmpty
        }
        return filteredSecondary
    }

    private func eligibleExercises(
        for pattern: MovementPattern,
        minTier: Int,
        maxTier: Int,
        equipment: UserEquipmentConfig,
        weeksTendonPrep: Int,
        catalog: CalisthenicsCatalog,
        preferNonActiveRecovery: Bool,
        preferLowerTier: Bool = false,
        lastUsedOrder: [String: Int] = [:]
    ) -> [ExerciseSpec] {
        var matches = catalog.eligibleExercises(
            pattern: pattern,
            minTier: minTier,
            maxTier: maxTier,
            equipment: equipment,
            weeksTendonPrep: weeksTendonPrep
        )

        // If the stage's preferred tier band has no matches under current equipment/mat flags,
        // widen downward to Tier 1...maxTier while still honoring all safety/gear/tendon gates.
        if matches.isEmpty && minTier > 1 {
            matches = catalog.eligibleExercises(
                pattern: pattern,
                minTier: 1,
                maxTier: maxTier,
                equipment: equipment,
                weeksTendonPrep: weeksTendonPrep
            )
        }

        return matches.sorted { lhs, rhs in
            if preferNonActiveRecovery, lhs.isActiveRecovery != rhs.isActiveRecovery {
                return !lhs.isActiveRecovery
            }
            if lhs.tier != rhs.tier {
                return preferLowerTier ? lhs.tier < rhs.tier : lhs.tier > rhs.tier
            }
            if lhs.requiresOptionalGear != rhs.requiresOptionalGear {
                return lhs.requiresOptionalGear && !rhs.requiresOptionalGear
            }
            let lhsOrder = lastUsedOrder[lhs.id] ?? 0
            let rhsOrder = lastUsedOrder[rhs.id] ?? 0
            if lhsOrder != rhsOrder {
                return lhsOrder < rhsOrder
            }
            return lhs.id < rhs.id
        }
    }

    /// Builds a timed circuit (anchor or warm-up) as `distinct moves x rounds`: picks distinct moves round-robin across
    /// slots (one candidate depth at a time), aiming for ~2 rounds, then repeats the move list in order. Every round is
    /// at least half the first and every station works at least half an interval: a short partial station folds into
    /// the last round; a short final round takes more moves when the catalog has them (7 stations: 4 + 3), or fewer at
    /// the same round count (15: 5 x 3), otherwise it folds into the round before it (7 stations, 3 moves: 3 + 3, a
    /// little longer each). Totals never change. `prefersSingleRound` asks for a different move at every station
    /// (Ignition); a catalog with too few eligible moves still falls back to rounds.
    private func assembleCircuitStations(
        patterns: [MovementPattern],
        candidatesByPattern: [MovementPattern: [ExerciseSpec]],
        targetDurationSeconds: Int,
        workSeconds: Int,
        restSeconds: Int,
        prefersSingleRound: Bool = false
    ) -> [WorkoutStation] {
        let cycle = max(1, workSeconds + restSeconds)
        let workRatio = Double(workSeconds) / Double(cycle)
        let fullCount = targetDurationSeconds / cycle
        let remainder = targetDurationSeconds % cycle
        let partialWork = min(max(1, Int((Double(remainder) * workRatio).rounded())), remainder)
        var foldedSeconds = 0
        var stationCount = fullCount
        var hasPartial = false
        if remainder > 0 {
            if fullCount > 0, partialWork * 2 < workSeconds {
                foldedSeconds = remainder
            } else {
                stationCount += 1
                hasPartial = true
            }
        }
        guard stationCount > 0, !patterns.isEmpty else { return [] }

        let desiredMoves = prefersSingleRound
            ? stationCount
            : min(stationCount, max(patterns.count, (stationCount + 1) / 2))
        let maxDepth = patterns.map { candidatesByPattern[$0]?.count ?? 0 }.max() ?? 0
        var pool: [ExerciseSpec] = []
        var used = Set<String>()
        for depth in 0..<maxDepth {
            for pattern in patterns {
                guard let candidates = candidatesByPattern[pattern], depth < candidates.count else { continue }
                if used.insert(candidates[depth].id).inserted {
                    pool.append(candidates[depth])
                }
            }
        }
        guard !pool.isEmpty else { return [] }

        func isEven(_ count: Int, _ moves: Int) -> Bool { count % moves == 0 || (count % moves) * 2 >= moves }
        var moveCount = min(desiredMoves, pool.count)
        if stationCount > moveCount, !isEven(stationCount, moveCount),
           let wider = (moveCount...min(pool.count, stationCount)).first(where: { isEven(stationCount, $0) }) {
            moveCount = wider
        }
        if !prefersSingleRound, stationCount > moveCount, !isEven(stationCount, moveCount) {
            // Fewer moves, same rounds, when that evens them and keeps the circuit's three moves (15: 7 + 7 + 1 -> 5 x 3).
            let rounds = (stationCount + moveCount - 1) / moveCount
            let balanced = (stationCount + rounds - 1) / rounds
            if balanced >= min(Self.minimumCircuitMoves, moveCount), isEven(stationCount, balanced) {
                moveCount = balanced
            }
        }
        let tail = stationCount % moveCount
        if stationCount > moveCount, !isEven(stationCount, moveCount) {
            foldedSeconds += (tail - 1) * cycle + (hasPartial ? remainder : cycle)
            stationCount -= tail
            hasPartial = false
        }
        let moves = Array(pool.prefix(moveCount))
        let lastRoundStart = stationCount - min(moves.count, stationCount)

        var stations: [WorkoutStation] = []
        stations.reserveCapacity(stationCount)
        for idx in 0..<stationCount {
            let move = moves[idx % moves.count]
            let isPartial = hasPartial && idx == stationCount - 1
            var work = workSeconds
            var rest = restSeconds
            if isPartial {
                work = min(max(1, Int((Double(remainder) * workRatio).rounded())), remainder)
                rest = remainder - work
            } else if foldedSeconds > 0, idx >= lastRoundStart {
                // Spread the folded partial over the last round; the final station takes the rounding.
                let share = stationCount - lastRoundStart
                let extra = idx == stationCount - 1
                    ? foldedSeconds - (share - 1) * (foldedSeconds / share)
                    : foldedSeconds / share
                let extraWork = Int((Double(extra) * workRatio).rounded())
                work += extraWork
                rest += extra - extraWork
            }
            stations.append(
                WorkoutStation(
                    exerciseId: move.id,
                    exerciseName: move.name,
                    pattern: move.pattern,
                    tier: move.tier,
                    workSeconds: work,
                    restSeconds: rest,
                    roundIndex: idx / moves.count + 1
                )
            )
        }
        return stations
    }

    // MARK: - Internal / Static Calculation Helpers

    static func elapsedCalendarDays(
        from startDate: Date,
        to referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        guard referenceDate >= startDate else { return 0 }
        return max(0, calendar.dateComponents([.day], from: startDate, to: referenceDate).day ?? 0)
    }

    static func isDeloadWeek(
        startedAt: Date,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> Bool {
        let elapsedDays = elapsedCalendarDays(from: startedAt, to: referenceDate, calendar: calendar)
        let trainingWeekNumber = (elapsedDays / 7) + 1
        return trainingWeekNumber > 0 && trainingWeekNumber % deloadWeekInterval == 0
    }

    public static func isQualifyingCompletion(_ entry: SessionLogEntry) -> Bool {
        entry.completed
            && !entry.usedEmergencyOverride
            && (entry.kind == .anchor || entry.kind == .activeRecovery)
    }

    private static func entriesInRollingWindow(
        from sortedHistory: [SessionLogEntry],
        days: Int,
        endingOn referenceDate: Date,
        calendar: Calendar
    ) -> [SessionLogEntry] {
        let refDayStart = calendar.startOfDay(for: referenceDate)
        guard let windowStart = calendar.date(byAdding: .day, value: -(days - 1), to: refDayStart) else {
            return sortedHistory
        }
        return sortedHistory.filter { $0.date >= windowStart && $0.date <= referenceDate }
    }

    private static func distinctQualifyingDayCount(
        in entries: [SessionLogEntry],
        calendar: Calendar
    ) -> Int {
        var days = Set<Date>()
        for entry in entries where isQualifyingCompletion(entry) {
            days.insert(calendar.startOfDay(for: entry.date))
        }
        return days.count
    }

    private static func averageLoggedRPE(in entries: [SessionLogEntry]) -> Double? {
        let rpeValues = entries.compactMap { entry -> Double? in
            guard entry.completed, !entry.usedEmergencyOverride, let rpe = entry.reportedRPE else {
                return nil
            }
            return Double(rpe)
        }
        guard !rpeValues.isEmpty else { return nil }
        return rpeValues.reduce(0, +) / Double(rpeValues.count)
    }

    private static func computeRollingSnoozeRate(
        in entries: [SessionLogEntry],
        calendar: Calendar
    ) -> Double {
        let primaryCompletions = entries.filter(isQualifyingCompletion).count

        // Group by calendar day to prevent double-counting when both handleSnoozeOrOverride
        // and SessionLogEntry.snoozeCountBeforeCompletion record the same day's snoozes.
        var incompleteSnoozesByDay: [Date: Int] = [:]
        var completedSnoozesByDay: [Date: Int] = [:]

        for entry in entries where !entry.usedEmergencyOverride {
            let day = calendar.startOfDay(for: entry.date)
            if entry.completed {
                completedSnoozesByDay[day, default: 0] += max(0, entry.snoozeCountBeforeCompletion)
            } else if entry.snoozeCountBeforeCompletion > 0 {
                incompleteSnoozesByDay[day, default: 0] += entry.snoozeCountBeforeCompletion
            }
        }

        let allDays = Set(incompleteSnoozesByDay.keys).union(completedSnoozesByDay.keys)
        var totalSnoozes = 0
        for day in allDays {
            totalSnoozes += max(incompleteSnoozesByDay[day, default: 0], completedSnoozesByDay[day, default: 0])
        }

        if primaryCompletions == 0 {
            return totalSnoozes > 0 ? 1.0 : 0.0
        }
        return min(1.0, Double(totalSnoozes) / Double(primaryCompletions))
    }

    private static func computeRollingAverageFormScore(
        for stage: ProgressionStage,
        history: [SessionLogEntry],
        rollingWindowEntries: [SessionLogEntry]
    ) -> Double {
        // Timer-run sessions never measured form; keep them out of the form gate.
        let measuredHistory = history.filter { $0.formMeasured != false }
        let measuredWindow = rollingWindowEntries.filter { $0.formMeasured != false }
        let targetSessions: [SessionLogEntry]
        if stage == .momentum {
            let tenMinAnchors = measuredHistory.filter {
                $0.kind == .anchor
                    && $0.completed
                    && !$0.usedEmergencyOverride
                    && $0.durationSeconds >= 10 * 60
            }
            if !tenMinAnchors.isEmpty {
                targetSessions = Array(tenMinAnchors.suffix(10))
            } else {
                targetSessions = Array(measuredWindow.filter(isQualifyingCompletion).suffix(10))
            }
        } else {
            let anchors = measuredHistory.filter {
                $0.kind == .anchor && $0.completed && !$0.usedEmergencyOverride
            }
            if !anchors.isEmpty {
                targetSessions = Array(anchors.suffix(10))
            } else {
                targetSessions = Array(measuredWindow.filter(isQualifyingCompletion).suffix(10))
            }
        }

        guard !targetSessions.isEmpty else { return 0.0 }
        let sum = targetSessions.reduce(0.0) { $0 + $1.averageFormScore }
        return sum / Double(targetSessions.count)
    }

    private static func computeConsecutiveMissedDays(
        startedAt: Date,
        history: [SessionLogEntry],
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        let startDay = calendar.startOfDay(for: startedAt)
        let refDay = calendar.startOfDay(for: referenceDate)
        guard refDay > startDay else { return 0 }

        var completedDays = Set<Date>()
        for entry in history where isQualifyingCompletion(entry) {
            completedDays.insert(calendar.startOfDay(for: entry.date))
        }

        // If today already has a qualifying completion, there is no active missed-day streak.
        if completedDays.contains(refDay) {
            return 0
        }

        var missed = 0
        var cursor = calendar.date(byAdding: .day, value: -1, to: refDay)

        while let day = cursor, day >= startDay {
            if completedDays.contains(day) {
                break
            }
            missed += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }

        return missed
    }

    /// Synchronizes `regressionDaysRemaining` when a caller appends completed entries
    /// directly to `profile.history` without going through `LockPolicyEngine.recordCompletion`,
    /// while remaining idempotent (never double-decrementing) when `recordCompletion` was used.
    private static func syncedRegressionDaysRemaining(
        profile: UserProgressionProfile,
        history: [SessionLogEntry],
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        guard profile.regressionDaysRemaining > 0 else { return 0 }

        let startDay = calendar.startOfDay(for: profile.startedAt)
        let refDay = calendar.startOfDay(for: referenceDate)
        let completedDays = Array(
            Set(history.filter(isQualifyingCompletion).map { calendar.startOfDay(for: $0.date) })
        ).sorted()

        guard !completedDays.isEmpty else {
            return profile.regressionDaysRemaining
        }

        // Find the most recent gap of >= 3 consecutive missed days (either from startedAt or between completions).
        var lastGapEndIndex: Int? = nil

        if let firstDay = completedDays.first {
            let initialGap = calendar.dateComponents([.day], from: startDay, to: firstDay).day ?? 0
            if initialGap >= Self.missedDaysForRegression {
                lastGapEndIndex = 0
            }
        }

        if completedDays.count >= 2 {
            for idx in 1..<completedDays.count {
                let prev = completedDays[idx - 1]
                let curr = completedDays[idx]
                let dayDelta = calendar.dateComponents([.day], from: prev, to: curr).day ?? 0
                let missedBetween = dayDelta - 1
                if missedBetween >= Self.missedDaysForRegression {
                    lastGapEndIndex = idx
                }
            }
        }

        guard let reentryStartIndex = lastGapEndIndex else {
            return profile.regressionDaysRemaining
        }

        let reentryCompletedCount = completedDays[reentryStartIndex...]
            .filter { $0 <= refDay }
            .count

        let derivedRemaining = max(0, Self.regressionReentryDays - reentryCompletedCount)
        return min(profile.regressionDaysRemaining, derivedRemaining)
    }

    private static func lastWorkedAnchorDateByPattern(
        history: [SessionLogEntry],
        asOf referenceDate: Date
    ) -> [MovementPattern: Date] {
        var latest: [MovementPattern: Date] = [:]
        for entry in history where entry.date <= referenceDate
            && entry.kind == .anchor
            && entry.completed
            && !entry.usedEmergencyOverride {
            for pattern in entry.patternsWorked where pattern.isStrengthPattern {
                if let existing = latest[pattern] {
                    if entry.date > existing {
                        latest[pattern] = entry.date
                    }
                } else {
                    latest[pattern] = entry.date
                }
            }
        }
        return latest
    }

    private static func lastUsedSequenceByExerciseId(
        from history: [SessionLogEntry],
        kinds: Set<SessionKind>? = nil,
        asOf referenceDate: Date
    ) -> [String: Int] {
        let completedEntries = history
            .enumerated()
            .filter { _, entry in
                if let kinds, !kinds.contains(entry.kind) {
                    return false
                }
                return entry.completed
                    && !entry.usedEmergencyOverride
                    && entry.date <= referenceDate
            }
            .sorted { lhs, rhs in
                if lhs.element.date != rhs.element.date {
                    return lhs.element.date < rhs.element.date
                }
                return lhs.offset < rhs.offset
            }

        var lastUsedSequence: [String: Int] = [:]
        var sequence = 0
        for (_, entry) in completedEntries {
            for exerciseId in entry.exerciseIds {
                sequence += 1
                lastUsedSequence[exerciseId] = sequence
            }
        }
        return lastUsedSequence
    }

    private static func rankSnackPoolByRecency(
        _ pool: [ExerciseSpec],
        history: [SessionLogEntry],
        asOf referenceDate: Date
    ) -> [ExerciseSpec] {
        let lastUsedSequenceByExerciseId = lastUsedSequenceByExerciseId(
            from: history,
            kinds: [.exerciseSnack],
            asOf: referenceDate
        )

        guard !lastUsedSequenceByExerciseId.isEmpty else {
            return pool
        }

        return pool.enumerated()
            .sorted { lhs, rhs in
                let lhsOrder = lastUsedSequenceByExerciseId[lhs.element.id] ?? 0
                let rhsOrder = lastUsedSequenceByExerciseId[rhs.element.id] ?? 0
                if lhsOrder != rhsOrder {
                    return lhsOrder < rhsOrder
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func orderedUniquePatterns(from stations: [WorkoutStation]) -> [MovementPattern] {
        var seen = Set<MovementPattern>()
        var result: [MovementPattern] = []
        for station in stations {
            if seen.insert(station.pattern).inserted {
                result.append(station.pattern)
            }
        }
        return result
    }

    private static func anchorFramingMessage(
        stage: ProgressionStage,
        totalDurationSeconds: Int,
        debtMinutes: Int,
        isDeload: Bool,
        isRegression: Bool,
        regressionDaysRemaining: Int
    ) -> String {
        // Two short, calm sentences in the coach voice; the lock screen shows one per line. Exercise debt always
        // goes in the second sentence.
        let duration = Self.spokenDuration(seconds: totalDurationSeconds)
        let debtSentence = debtMinutes > 0
            ? "\(SpokenNumbers.sentenceStartWord(debtMinutes)) of those minutes \(debtMinutes == 1 ? "is" : "are") exercise debt."
            : nil

        if isRegression {
            let days = max(1, regressionDaysRemaining)
            let debtClause = debtMinutes > 0
                ? "; \(SpokenNumbers.minutes(debtMinutes)) \(debtMinutes == 1 ? "is" : "are") exercise debt"
                : ""
            return "Your gentle \(duration) \(stage.displayName) re-entry is ready. "
                + "\(SpokenNumbers.sentenceStartWord(days)) re-entry \(days == 1 ? "day" : "days") left\(debtClause)."
        }
        if isDeload {
            let lighterPercent = Int(((1 - Self.deloadVolumeMultiplier) * 100).rounded())
            return "Your lighter \(duration) \(stage.displayName) reset is ready. "
                + (debtSentence ?? "Deload week: \(lighterPercent)% less volume while your joints recover.")
        }
        return "Your \(duration) \(stage.displayName) reset is ready. " + (debtSentence ?? "Move the way your body wants today.")
    }

    /// "five-minute" for a plan's total seconds, rounded to whole minutes (at least one).
    private static func spokenDuration(seconds: Int) -> String {
        SpokenNumbers.minuteAdjective(max(1, Int((Double(seconds) / 60.0).rounded())))
    }
}
