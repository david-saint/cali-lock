import AppKit
import AVFoundation
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// MARK: - AppSessionCoordinator Test Suite

@Suite("AppSessionCoordinator Deterministic Lifecycle Tests")
@MainActor
struct AppCoordinatorTests {
    @Test("Manual anchor launch engages kiosk, starts sensors, and announces first exercise")
    func manualLockEngagement() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()

        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
        #expect(fixture.watch.startCallCount == 1)
        #expect(fixture.vision.isRunning == true)
        #expect(fixture.vision.startCallCount >= 1)
        #expect(fixture.coordinator.activePlan?.kind == .anchor)
        #expect(fixture.coordinator.currentStation != nil)
        #expect(fixture.audio.announcedTransitions.count == 1)
    }

    @Test("Scheduled heads-up fires voice warning once, then engages lock at trigger time")
    func scheduledHeadsUpAndLockEngagement() async throws {
        // Stage 1: active window starts 09:00, 120m interval -> trigger at 11:00.
        let headsUpTime = at(10, 58, 30)
        let fixture = try CoordinatorFixture.make(now: headsUpTime.addingTimeInterval(-30))
        defer { fixture.cleanup() }

        // Heads-up seen at its full 2-minute lead, then 90s before trigger -> headsUp + single voice cue, not locked.
        await fixture.coordinator.evaluateSchedulerTick()
        fixture.clock.now = headsUpTime
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .headsUp)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)
        #expect(fixture.audio.announcedTransitions.count == 1)

        // Second heads-up tick 1s later: must NOT spam another heads-up announcement.
        fixture.clock.now = headsUpTime.addingTimeInterval(1)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .headsUp)
        #expect(fixture.audio.announcedTransitions.count == 1)

        // Advance to exact trigger timestamp 11:00:00 -> engages lock automatically.
        fixture.clock.now = utc.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 11, minute: 0, second: 0))!
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
    }

    @Test("No next trigger clears the countdown start")
    func noTriggerClearsCountdownStart() throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }
        #expect(fixture.coordinator.countdownStartedAt != nil)

        // Empty windows every day: nothing is ever scheduled.
        fixture.coordinator.updateActiveHours(ActiveHoursSchedule(
            weekdayStartMinute: 600, weekdayEndMinute: 600, weekendStartMinute: 600, weekendEndMinute: 600
        ))
        #expect(fixture.coordinator.scheduleDecision.nextTriggerDate == nil)
        #expect(fixture.coordinator.countdownStartedAt == nil)
    }

    @Test("Active call and 2-minute post-call cooldown block scheduled lock engagement")
    func activeCallDeferralBlocksLockEngagement() async throws {
        let triggerTime = at(11, 0)
        let fixture = try CoordinatorFixture.make(now: triggerTime)
        defer { fixture.cleanup() }

        // Active microphone call at exact trigger time -> must defer and stay unlocked.
        fixture.callDetector.status = ActiveCallStatus(
            isMicrophoneActive: true,
            postCallCooldownSeconds: 120
        )
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.scheduleDecision.deferralReason == .activeCallOrCamera)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)
        // The call deferral slides its trigger every tick; the countdown keeps the start it had.
        let countdownStart = try #require(fixture.coordinator.countdownStartedAt)

        // Call ended (hang-up at triggerTime) 60s ago -> still inside the default post-call cooldown,
        // which is the constant the menu bar's held copy counts with.
        fixture.callDetector.status = ActiveCallStatus(isMicrophoneActive: false, lastCallEndedAt: triggerTime)
        let cooldown = fixture.callDetector.status.postCallCooldownSeconds
        #expect(cooldown == LockPolicyEngine.postCallDeferralSeconds)
        fixture.clock.now = triggerTime.addingTimeInterval(60)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.countdownStartedAt == countdownStart)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)

        // First tick after the cooldown -> the overdue lock first gets its full heads-up.
        fixture.clock.now = triggerTime.addingTimeInterval(cooldown + 1)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .headsUp)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.audio.announcedTransitions.filter { $0.hasPrefix("Heads up") }.count == 1)

        // The lock lands at hang-up + cooldown + heads-up lead (+1 s tick), not a second earlier.
        let lockAt = triggerTime.addingTimeInterval(cooldown + LockPolicyEngine.headsUpLeadSeconds + 1)
        fixture.clock.now = lockAt.addingTimeInterval(-1)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.isLocked == false)
        fixture.clock.now = lockAt
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
    }

    @Test("Outside active hours defers scheduled lock without locking kiosk")
    func outsideActiveHoursDefersLock() async throws {
        let lateNight = at(22, 15)
        let fixture = try CoordinatorFixture.make(now: lateNight)
        defer { fixture.cleanup() }

        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.scheduleDecision.deferralReason == .outsideActiveHours)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)
    }

    @Test("1-tap Active Recovery swap rebuilds stations to gentle mobility while keeping kiosk locked")
    func activeRecoverySwap() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.activePlan?.kind == .anchor)

        let outcome = fixture.coordinator.swapToActiveRecovery()
        #expect(outcome?.granted == true)
        #expect(outcome?.swappedToActiveRecovery == true)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.coordinator.activePlan?.kind == .activeRecovery)
        #expect(fixture.coordinator.usedActiveRecoverySwapInCurrentSession == true)
        #expect(fixture.coordinator.profile.exerciseDebtMinutes == 0)
        #expect(fixture.vision.resetEvaluatorCallCount >= 1)
        #expect(fixture.vision.updateSpecCallCount >= 1)
    }

    @Test("Floor vs Standing Quiet toggle immediately rebuilds stations without floor-mat exercises")
    func floorVsStandingQuietRebuild() async throws {
        let now = at(10, 30)

        // Recent Push+Squat anchor forces Split B (Pull, Hinge, Core -> includes Dead Bug / Glute Bridge on Floor).
        let recentSplitA = SessionLogEntry(
            date: now.addingTimeInterval(-12 * 3600),
            kind: .anchor,
            stageAtSession: .momentum,
            exerciseIds: ["pushup_incline_t2", "squat_bodyweight_t2"],
            patternsWorked: [.push, .squat],
            durationSeconds: 600,
            completed: true
        )
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: utc.date(byAdding: .day, value: -20, to: now)!,
            equipment: UserEquipmentConfig(hasFloorMat: true, quietApartmentOnly: true),
            history: [recentSplitA]
        )

        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.environmentMode == .floor)
        let floorStations = try #require(fixture.coordinator.activePlan?.stations)
        let hasFloorExercise = floorStations.contains { station in
            fixture.coordinator.catalog.exercise(withID: station.exerciseId)?.requiresFloorMat == true
        }
        #expect(hasFloorExercise == true)

        // Toggle to Standing Quiet -> every rebuilt station must be floor-mat-free & apartment-quiet.
        fixture.coordinator.selectEnvironmentMode(.standingQuiet)
        #expect(fixture.coordinator.environmentMode == .standingQuiet)
        let standingStations = try #require(fixture.coordinator.activePlan?.stations)
        #expect(!standingStations.isEmpty)
        for station in standingStations {
            let spec = try #require(fixture.coordinator.catalog.exercise(withID: station.exerciseId))
            #expect(spec.requiresFloorMat == false)
            #expect(spec.quietApartmentSafe == true)
        }
        #expect(fixture.vision.updateSpecCallCount >= 1)
    }

    @Test("Free snooze and Exercise Debt borrow release kiosk and persist debt")
    func freeSnoozeAndDebtBorrowPersist() async throws {
        let now = at(10, 30)

        // Stage 2 (Momentum): 1 free snooze/day, 2nd snooze borrows +2m Exercise Debt.
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: utc.date(byAdding: .day, value: -18, to: now)!
        )
        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        // 1st snooze consumes the 1 free daily allowance.
        fixture.coordinator.startSession(kind: .anchor)
        let firstOutcome = fixture.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(firstOutcome.granted == true)
        #expect(firstOutcome.usedFreeSnooze == true)
        #expect(firstOutcome.addedDebtMinutes == 0)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.coordinator.snoozedUntil == now.addingTimeInterval(15 * 60))

        // 2nd snooze after snooze expires borrows +2m Exercise Debt and persists it to disk.
        fixture.clock.now = now.addingTimeInterval(16 * 60)
        fixture.coordinator.startSession(kind: .anchor)
        let secondOutcome = fixture.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(secondOutcome.granted == true)
        #expect(secondOutcome.usedFreeSnooze == false)
        #expect(secondOutcome.addedDebtMinutes == 2)
        #expect(secondOutcome.newTotalDebtMinutes == 2)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        let persisted = fixture.store.loadState()
        #expect(persisted.profile.exerciseDebtMinutes == 2)
        #expect(persisted.snoozedUntil == fixture.clock.now.addingTimeInterval(15 * 60))
    }

    @Test("Stage 3 strict debt-only override enforces non-empty reason tag before unlocking")
    func stage3StrictOverrideRequiresReasonTag() async throws {
        let now = at(13, 0)
        let profile = UserProgressionProfile(
            currentStage: .resilience,
            startedAt: utc.date(byAdding: .day, value: -35, to: now)!
        )
        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)

        // Blank reason is rejected and keeps kiosk locked.
        let denied = fixture.coordinator.requestSnooze(request: .debtOnlyOverride, reasonTag: "   ")
        #expect(denied.granted == false)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)

        // Valid reason grants 15m deferral with +2m debt and releases lock.
        let granted = fixture.coordinator.requestSnooze(request: .debtOnlyOverride, reasonTag: "Urgent deploy")
        #expect(granted.granted == true)
        #expect(granted.addedDebtMinutes == 2)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.store.loadProfile().exerciseDebtMinutes == 2)
    }

    @Test("15-second Ctrl+Opt+Cmd+Esc hold logs emergency override and unlocks kiosk")
    func emergencyEscape15SecondHold() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.isLocked == true)

        fixture.kiosk.simulate15SecondHoldTrigger()

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.vision.stopCallCount >= 1)
        #expect(fixture.watch.stopCallCount >= 1)
        #expect(fixture.audio.stopSpeakingCallCount >= 1)

        let persistedProfile = fixture.store.loadProfile()
        let overrideEntries = persistedProfile.history.filter(\.usedEmergencyOverride)
        #expect(overrideEntries.count == 1)
        #expect(overrideEntries.first?.completed == false)
        #expect(overrideEntries.first?.overrideReason == KioskLockController.emergencyHoldEscapeReason)
    }

    @Test("32-character recovery phrase rejects invalid input and logs single override on valid match")
    func recoveryPhraseValidationAndUnlock() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        let validPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase
        #expect(validPhrase.count == 32)

        fixture.coordinator.startSession(kind: .anchor)

        // Invalid phrase stays locked and sets error message.
        let rejected = fixture.coordinator.submitRecoveryPhrase("CL-WRONG-PHRASE")
        #expect(rejected == false)
        #expect(fixture.coordinator.recoveryPhraseError != nil)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)

        // Exact 32-char phrase unlocks cleanly and logs exactly ONE emergency override (no double-log).
        let accepted = fixture.coordinator.submitRecoveryPhrase(validPhrase)
        #expect(accepted == true)
        #expect(fixture.coordinator.recoveryPhraseError == nil)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        let persistedProfile = fixture.store.loadProfile()
        let overrideEntries = persistedProfile.history.filter(\.usedEmergencyOverride)
        #expect(overrideEntries.count == 1)
        #expect(overrideEntries.first?.overrideReason == KioskLockController.recoveryPhraseEscapeReason)
    }

    @Test("Verified sensor completion unlocks kiosk, speaks completion cue, and persists SessionLogEntry")
    func verifiedWorkoutCompletionUnlocksAndPersists() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        // Stage 1 Exercise Snack: single station (45s work, 15s rest) -> completing work completes the session.
        fixture.coordinator.startSession(kind: .exerciseSnack)
        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(plan.stations.count == 1)
        #expect(fixture.coordinator.isLocked == true)

        let sampleFault = FormFault(id: "posture", measuredAngleDeg: 140, faultCue: "Keep chest tall")

        // Stream verified 1 Hz Vision + Watch telemetry across full station work duration.
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts

            let repIncremented = (second > 0 && second % 5 == 0)
            let repCount = second / 5
            let faults = (second == 6) ? [sampleFault] : []

            let poseFrame = PoseFrame(
                timestamp: ts,
                joints: [
                    .leftShoulder: JointPoint(x: 0.45, y: 0.72),
                    .leftElbow: JointPoint(x: 0.50, y: 0.52),
                    .leftWrist: JointPoint(x: 0.54, y: 0.35)
                ]
            )
            let poseResult = PoseFrameResult(
                timestamp: ts,
                trackingMode: .isotonicRep,
                primaryAngleDeg: 110,
                phase: .descending,
                repCount: repCount,
                repIncremented: repIncremented,
                validHoldSeconds: ts,
                cadenceCyclesPerMinute: 48,
                activeFaults: faults,
                frameQualityScore: 0.94,
                isPoseVisible: true,
                averageConfidence: 0.92
            )
            let overlay = VisionOverlayFrame(
                poseFrame: poseFrame,
                poseResult: poseResult,
                primaryTripletPoints: [
                    JointPoint(x: 0.45, y: 0.72),
                    JointPoint(x: 0.50, y: 0.52),
                    JointPoint(x: 0.54, y: 0.35)
                ],
                primaryAngleDeg: 110,
                activeFaults: faults,
                currentFPS: 12.0,
                thermalMode: .nominal12FPS,
                activeCameraName: "Mock FaceTime HD Camera"
            )
            fixture.coordinator.ingestVisionFrame(overlay)

            if fixture.coordinator.isLocked {
                let watchSample = WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 108,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.32,
                    activeKcal: Double(second) * 0.1
                )
                fixture.coordinator.ingestWatchSample(watchSample)
            }
        }

        // Kiosk released, sensors stopped, completion cue spoken without interruption.
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount == 1)
        #expect(fixture.vision.stopCallCount == 1)
        #expect(fixture.watch.stopCallCount == 1)
        #expect(fixture.audio.announcedReps.isEmpty == false)
        #expect(fixture.audio.announcedFaults.count == 1)
        #expect(fixture.audio.announcedCountdowns.contains(3))
        #expect(fixture.audio.announcedCountdowns.contains(1))
        #expect(fixture.audio.immediateUtterances.count == 1)
        #expect(fixture.audio.stopSpeakingCallCount == 0)

        // Signed completion token verified.
        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(LockPolicyEngine.verifyToken(token) == true)
        #expect(token.kind == .exerciseSnack)

        // Persisted SessionLogEntry verified on disk.
        let persistedState = fixture.store.loadState()
        #expect(persistedState.lastSessionEndedAt == fixture.clock.now)
        let entry = try #require(persistedState.profile.history.last)
        #expect(entry.completed == true)
        #expect(entry.kind == .exerciseSnack)
        #expect(entry.usedEmergencyOverride == false)
        #expect(entry.averageFusedScore >= 0.72)
        #expect(entry.durationSeconds >= plan.totalDurationSeconds)
    }

    @Test("Multi-station rest timer announces 3-2-1 countdown and advances stations; termination unlocks safely")
    func restCountdownTransitionAndTerminationBackstop() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        // Stage 1 Anchor has multiple stations (30s work / 30s rest).
        fixture.coordinator.startSession(kind: .anchor)
        let plan = try #require(fixture.coordinator.activePlan)
        #expect(plan.stations.count >= 2)
        let firstWorkSeconds = plan.stations[0].workSeconds
        let firstRestSeconds = plan.stations[0].restSeconds

        // Complete station 0 work via verified pose frames.
        for second in 0...(firstWorkSeconds + 1) {
            guard fixture.coordinator.stationPhase == .work && fixture.coordinator.currentStationIndex == 0 else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts
            let frame = VisionOverlayFrame(
                poseFrame: PoseFrame(timestamp: ts, joints: [:]),
                poseResult: PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .isotonicRep,
                    primaryAngleDeg: 100,
                    phase: .bottom,
                    frameQualityScore: 0.95,
                    isPoseVisible: true
                )
            )
            fixture.coordinator.ingestVisionFrame(frame)
        }

        #expect(fixture.coordinator.stationPhase == .rest)
        #expect(fixture.coordinator.currentStationIndex == 0)
        #expect(fixture.coordinator.phaseRemainingSeconds == firstRestSeconds)

        // Advance through rest seconds -> should announce 3, 2, 1 and move to station index 1.
        fixture.audio.announcedCountdowns = []
        for _ in 0..<firstRestSeconds {
            fixture.coordinator.advanceWorkoutTick()
        }

        #expect(fixture.audio.announcedCountdowns == [3, 2, 1])
        #expect(fixture.coordinator.currentStationIndex == 1)
        #expect(fixture.coordinator.stationPhase == .work)
        #expect(fixture.vision.resetEvaluatorCallCount >= 1)
        #expect(fixture.vision.updateSpecCallCount >= 1)

        // Hard termination safety backstop releases kiosk and stops all hardware services.
        fixture.coordinator.shutdownForTermination()
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount >= 1)
        #expect(fixture.vision.stopCallCount >= 1)
        #expect(fixture.watch.stopCallCount >= 1)
        #expect(fixture.audio.stopSpeakingCallCount >= 1)
    }

    @Test("Preferences updates, LaunchAgent toggle, and phrase regeneration persist atomically")
    func preferencesAndLaunchAgentPersist() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.updateActiveHours(
            ActiveHoursSchedule(
                weekdayStartMinute: 8 * 60,
                weekdayEndMinute: 20 * 60,
                weekendStartMinute: 10 * 60,
                weekendEndMinute: 18 * 60,
                enableWeekendLocks: false
            )
        )
        fixture.coordinator.updateEquipment { config in
            config.hasPullUpBar = true
            config.hasParallettes = true
        }
        fixture.coordinator.updateAudioCoachConfiguration { config in
            config.speechRate = 0.48
            config.announceRepCounts = false
        }
        fixture.coordinator.setRestingHeartRateBPM(58)
        fixture.coordinator.setPreferContinuityCamera(true)
        fixture.coordinator.setShowSkeletonOverlay(false)
        fixture.coordinator.setLaunchAtLogin(true, executablePath: "/Applications/CaliLock.app/Contents/MacOS/CaliLockMac")

        let originalPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase
        fixture.coordinator.regenerateRecoveryPhrase()
        let newPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase

        #expect(newPhrase.count == 32)
        #expect(newPhrase != originalPhrase)
        #expect(fixture.audio.configuration.speechRate == 0.48)
        #expect(fixture.audio.configuration.announceRepCounts == false)
        #expect(fixture.launchAgent.installCount == 1)
        #expect(fixture.coordinator.launchAgentStatus.isInstalled == true)

        #expect(fixture.coordinator.calendarAccess == .notDetermined)
        await fixture.coordinator.requestCalendarAccess()
        #expect(fixture.callDetector.requestCount == 1)
        #expect(fixture.coordinator.calendarAccess == .granted)
        #expect(fixture.coordinator.statusMessage == "Calendar access enabled. Meetings will defer locks automatically.")

        let reloaded = fixture.store.loadState()
        #expect(reloaded.profile.activeHours.weekdayStartMinute == 8 * 60)
        #expect(reloaded.profile.activeHours.enableWeekendLocks == false)
        #expect(reloaded.profile.equipment.hasPullUpBar == true)
        #expect(reloaded.profile.equipment.hasParallettes == true)
        #expect(reloaded.profile.restingHeartRateBPM == 58)
        #expect(reloaded.profile.emergencyRecoveryPhrase == newPhrase)
        #expect(reloaded.preferences.preferContinuityCamera == true)
        #expect(reloaded.preferences.showSkeletonOverlay == false)
        #expect(reloaded.preferences.launchAtLoginEnabled == true)
        #expect(reloaded.preferences.audioCoach.speechRate == 0.48)

        fixture.coordinator.setLaunchAtLogin(false)
        #expect(fixture.launchAgent.uninstallCount == 1)
        #expect(fixture.coordinator.launchAgentStatus.isInstalled == false)
    }

    @Test("Calendar access is its own state: not connected until granted, refreshed on every tick")
    func calendarAccessStateFollowsDetector() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }
        // No access must never read as "no meetings": the coordinator says so before any tick.
        #expect(fixture.coordinator.calendarAccess == .notDetermined)
        fixture.callDetector.calendarAccess = .denied
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.calendarAccess == .denied)
        fixture.callDetector.calendarGrantResult = false
        await fixture.coordinator.requestCalendarAccess()
        #expect(fixture.coordinator.calendarAccess == .denied)
        fixture.callDetector.calendarAccess = .granted // granted later in System Settings
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.calendarAccess == .granted)
    }

    @Test("Camera denial degrades gracefully to Apple Watch-only verification and unlocks on valid biometric effort")
    func cameraUnavailableWatchOnlyFallbackCompletes() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .exerciseSnack)
        await fixture.coordinator.startVisionForCurrentStation()

        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.coordinator.cameraErrorMessage != nil)
        #expect(fixture.vision.isRunning == false)

        // Stream live Watch telemetry with elevated HR + wrist motion (Watch-only mode).
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts
            fixture.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 112,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.35,
                    activeKcal: Double(second) * 0.12
                )
            )
        }

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(token.sensorMode == .watchOnly)
        #expect(LockPolicyEngine.verifyToken(token) == true)
    }

    @Test("Camera off and no Watch: each set runs on its timer, so the lock never traps the user")
    func cameraUnavailableWithoutWatchRunsSetsOnTimer() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.coordinator.cameraErrorMessage != nil)
        let plan = try #require(fixture.coordinator.activePlan)
        let first = try #require(plan.stations.first)
        #expect(first.restSeconds > 0)

        // No frames, no Watch samples: the work clock still moves, one second per tick, with the 3-2-1 cue.
        fixture.coordinator.advanceWorkoutTick()
        #expect(fixture.coordinator.cameraOffTimerRunsSet)
        #expect(fixture.coordinator.phaseRemainingSeconds == first.workSeconds - 1)
        for _ in 1..<first.workSeconds {
            fixture.coordinator.advanceWorkoutTick()
        }
        #expect(fixture.coordinator.stationPhase == .rest)
        #expect(fixture.coordinator.phaseRemainingSeconds == first.restSeconds)
        #expect(fixture.audio.announcedCountdowns.suffix(3) == [3, 2, 1])

        // The whole circuit finishes and unlocks the same way.
        var ticks = 0
        while fixture.coordinator.isLocked, ticks < plan.totalDurationSeconds + 60 {
            ticks += 1
            fixture.coordinator.advanceWorkoutTick()
        }
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount == 1)

        // Nothing measured the session, so it logs no made-up form and the token claims no camera check.
        let entry = try #require(fixture.coordinator.profile.history.last)
        #expect(entry.completed)
        #expect(entry.formMeasured == false)
        #expect(entry.averageFusedScore == 0)
        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(token.sensorMode == .degradedUnavailable)
        #expect(token.sensorMode != .poseOnly)
    }

    @Test("Camera off with a live Watch: the station change does not hand the set to the timer")
    func cameraOffWatchKeepsTimingAcrossStations() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }
        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()

        var second = 0
        var timerRan = false
        while fixture.coordinator.currentStationIndex == 0, second < 600 {
            fixture.clock.monotonic = TimeInterval(second)
            fixture.coordinator.ingestWatchSample(WatchTelemetrySample(
                timestamp: TimeInterval(second), heartRateBPM: 112, restingHeartRateBPM: 62,
                wristAccelRMS: 0.35, activeKcal: Double(second) * 0.12
            ))
            // The last rest tick runs advanceToNextStation; the Watch still times the set on either side of it.
            if fixture.coordinator.stationPhase == .rest { fixture.coordinator.advanceWorkoutTick() }
            timerRan = timerRan || fixture.coordinator.cameraOffTimerRunsSet
            second += 1
        }
        #expect(timerRan == false)
        #expect(fixture.coordinator.currentStationIndex == 1)
        #expect(fixture.coordinator.latestFusionSnapshot == nil) // before the next snapshot arrives
        #expect(fixture.coordinator.cameraOffTimerRunsSet == false)
    }

    @Test("Camera off with a Watch gone silent for over 60 s: the next station runs on its timer")
    func cameraOffStaleWatchFallsBackToTimer() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }
        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.coordinator.cameraErrorMessage != nil)

        var second = 0
        while fixture.coordinator.currentStationIndex == 0, second < 600 {
            fixture.clock.monotonic = TimeInterval(second)
            fixture.coordinator.ingestWatchSample(WatchTelemetrySample(
                timestamp: TimeInterval(second), heartRateBPM: 112, restingHeartRateBPM: 62,
                wristAccelRMS: 0.35, activeKcal: Double(second) * 0.12
            ))
            if fixture.coordinator.stationPhase == .rest { fixture.coordinator.advanceWorkoutTick() }
            second += 1
        }
        #expect(fixture.coordinator.currentStationIndex == 1)
        #expect(fixture.coordinator.stationPhase == .work)
        #expect(fixture.coordinator.latestFusionSnapshot == nil)

        // The Watch goes quiet: more than 60 s pass on the monotonic clock with no sample.
        fixture.clock.monotonic = TimeInterval(second) + 61
        #expect(fixture.coordinator.cameraOffTimerRunsSet == true)

        let before = fixture.coordinator.phaseRemainingSeconds
        #expect(before > 1)
        fixture.coordinator.advanceWorkoutTick()
        #expect(fixture.coordinator.phaseRemainingSeconds == before - 1)
    }

    @Test("A working camera that sees no one does not run the set on a timer")
    func cameraRunningWithoutFramesKeepsWorkClockFrozen() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }
        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.coordinator.cameraErrorMessage == nil)
        let first = try #require(fixture.coordinator.activePlan?.stations.first)
        for _ in 0..<(first.workSeconds + 5) {
            fixture.coordinator.advanceWorkoutTick()
        }
        #expect(fixture.coordinator.stationPhase == .work)
        #expect(fixture.coordinator.phaseRemainingSeconds == first.workSeconds)
    }

    @Test("Disabling camera from lock screen stops capture, starts work timer, and resets on next session")
    func disableCameraForSessionStartsTimerAndResetsNextSession() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.vision.isRunning == true)
        #expect(fixture.coordinator.isCameraDisabledForSession == false)
        #expect(fixture.coordinator.cameraOffTimerRunsSet == false)

        let plan = try #require(fixture.coordinator.activePlan)
        let first = try #require(plan.stations.first)

        // Camera is connected and streaming an occluded frame (user not in full view): timer stays frozen.
        fixture.clock.monotonic = 1.0
        let occludedFrame = VisionOverlayFrame(
            poseFrame: PoseFrame(timestamp: 1.0, joints: [:]),
            poseResult: PoseFrameResult(
                timestamp: 1.0,
                trackingMode: .isotonicRep,
                phase: .occluded,
                frameQualityScore: 0,
                isPoseVisible: false,
                averageConfidence: 0
            ),
            primaryTripletPoints: [],
            primaryAngleDeg: nil,
            activeFaults: [],
            currentFPS: 12,
            thermalMode: .nominal12FPS,
            activeCameraName: "Test Webcam"
        )
        fixture.coordinator.ingestVisionFrame(occludedFrame)
        fixture.coordinator.advanceWorkoutTick()
        #expect(fixture.coordinator.phaseRemainingSeconds == first.workSeconds)

        // User disables camera for this session: capture stops, timer runs immediately, and ring progress advances.
        fixture.clock.monotonic = 2.0
        fixture.coordinator.setCameraDisabledForSession(true)
        #expect(fixture.coordinator.isCameraDisabledForSession == true)
        #expect(fixture.coordinator.isCameraOff == true)
        #expect(fixture.vision.isRunning == false)
        #expect(fixture.coordinator.cameraSession == nil)
        #expect(fixture.coordinator.latestVisionFrame == nil)
        #expect(fixture.coordinator.cameraOffTimerRunsSet == true)

        fixture.clock.monotonic = 3.0
        fixture.coordinator.advanceWorkoutTick()
        #expect(fixture.coordinator.phaseRemainingSeconds == first.workSeconds - 1)
        #expect(fixture.coordinator.currentRingProgressFraction > 0)

        // In-flight vision frames arriving after disable are ignored.
        fixture.coordinator.ingestVisionFrame(occludedFrame)
        #expect(fixture.coordinator.latestVisionFrame == nil)

        // Complete the entire circuit on the timer and unlock.
        var ticks = 0
        while fixture.coordinator.isLocked, ticks < plan.totalDurationSeconds + 60 {
            ticks += 1
            fixture.clock.monotonic += 1.0
            fixture.coordinator.advanceWorkoutTick()
        }
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.coordinator.isCameraDisabledForSession == false)
        #expect(fixture.kiosk.unlockCallCount == 1)

        // Next session starts with camera enabled again.
        fixture.coordinator.startSession(kind: .exerciseSnack)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.coordinator.isCameraDisabledForSession == false)
        #expect(fixture.vision.isRunning == true)
    }

    @Test("Disabling camera with live Watch hands timing straight to Watch without starting fallback timer")
    func disableCameraForSessionWithLiveWatchHandsToWatch() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .exerciseSnack)
        await fixture.coordinator.startVisionForCurrentStation()
        #expect(fixture.vision.isRunning == true)

        fixture.clock.monotonic = 1.0
        fixture.coordinator.ingestWatchSample(WatchTelemetrySample(
            timestamp: 1.0,
            heartRateBPM: 112,
            restingHeartRateBPM: 62,
            wristAccelRMS: 0.35,
            activeKcal: 0.2
        ))

        fixture.clock.monotonic = 2.0
        fixture.coordinator.setCameraDisabledForSession(true)
        #expect(fixture.vision.isRunning == false)
        #expect(fixture.coordinator.latestFusionSnapshot?.sensorMode == .watchOnly)
        #expect(fixture.coordinator.cameraOffTimerRunsSet == false)

        // Re-enabling camera mid-session restarts vision.
        fixture.coordinator.setCameraDisabledForSession(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.coordinator.isCameraDisabledForSession == false)
        #expect(fixture.vision.isRunning == true)
    }

    @Test("Cross-device clock domains normalize onto monotonic host clock and stay bothActive until unlock")
    func crossDeviceClockDomainsNormalizeAndUnlock() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .exerciseSnack)
        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(fixture.coordinator.isLocked == true)

        var observedBothActiveCount = 0
        var maxElapsedValidSeconds: TimeInterval = 0

        // Vision emits CMSampleBuffer PTS (~14,500s) while Watch emits Unix epoch (~1.7676e9s),
        // and the coordinator normalizes both onto host monotonic time (clock.monotonic).
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let monoTS = TimeInterval(second)
            let visionPTS = 14_500.0 + monoTS
            let watchUnixEpoch = 1_767_600_000.0 + monoTS

            fixture.clock.monotonic = monoTS

            let poseFrame = PoseFrame(
                timestamp: visionPTS,
                joints: [
                    .leftShoulder: JointPoint(x: 0.45, y: 0.72),
                    .leftElbow: JointPoint(x: 0.50, y: 0.52),
                    .leftWrist: JointPoint(x: 0.54, y: 0.35)
                ]
            )
            let poseResult = PoseFrameResult(
                timestamp: visionPTS,
                trackingMode: .isotonicRep,
                primaryAngleDeg: 105,
                phase: .bottom,
                frameQualityScore: 0.92,
                isPoseVisible: true,
                averageConfidence: 0.9
            )
            let overlay = VisionOverlayFrame(
                poseFrame: poseFrame,
                poseResult: poseResult,
                primaryTripletPoints: [
                    JointPoint(x: 0.45, y: 0.72),
                    JointPoint(x: 0.50, y: 0.52),
                    JointPoint(x: 0.54, y: 0.35)
                ],
                primaryAngleDeg: 105,
                activeFaults: second == 4
                    ? [FormFault(id: "alignment", measuredAngleDeg: 145, faultCue: "Keep posture tall")]
                    : [],
                currentFPS: 12.0,
                thermalMode: .nominal12FPS,
                activeCameraName: "Mock FaceTime HD Camera"
            )
            fixture.coordinator.ingestVisionFrame(overlay)

            if fixture.coordinator.isLocked {
                fixture.coordinator.ingestWatchSample(
                    WatchTelemetrySample(
                        timestamp: watchUnixEpoch,
                        heartRateBPM: 110,
                        restingHeartRateBPM: 62,
                        wristAccelRMS: 0.34,
                        activeKcal: monoTS * 0.12
                    )
                )
            }

            if let snapshot = fixture.coordinator.latestFusionSnapshot {
                if snapshot.sensorMode == .bothActive {
                    observedBothActiveCount += 1
                }
                maxElapsedValidSeconds = max(maxElapsedValidSeconds, snapshot.elapsedValidSeconds)
            }
        }

        #expect(observedBothActiveCount >= station.workSeconds - 1)
        #expect(maxElapsedValidSeconds >= TimeInterval(station.workSeconds - 1))
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.audio.announcedFaults.count == 1)

        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(token.sensorMode == .bothActive)
        #expect(LockPolicyEngine.verifyToken(token) == true)
    }

    @Test("Camera off with >60 s Watch disconnect on an active station hands off cleanly to the timer")
    func cameraOffWatchDisconnectOver60SecondsHandsOffToTimer() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .exerciseSnack)
        await fixture.coordinator.startVisionForCurrentStation()
        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(fixture.coordinator.cameraErrorMessage != nil)

        // Stream live Watch telemetry for 10 seconds on station 0 so latestFusionSnapshot is `.watchOnly`.
        for second in 0...10 {
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts
            fixture.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 112,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.35,
                    activeKcal: ts * 0.12
                )
            )
        }
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.coordinator.latestFusionSnapshot?.sensorMode == .watchOnly)
        #expect(fixture.coordinator.cameraOffTimerRunsSet == false)

        // Simulate sleep / App Nap >60 s gap with Watch disconnected while still on the same station.
        fixture.clock.monotonic = 75.0
        #expect(fixture.coordinator.cameraOffTimerRunsSet == true)

        let before = fixture.coordinator.phaseRemainingSeconds
        #expect(before > 1)
        fixture.coordinator.advanceWorkoutTick()
        #expect(fixture.coordinator.latestFusionSnapshot?.sensorMode == .degradedUnavailable)
        #expect(fixture.coordinator.phaseRemainingSeconds == before - 1)

        // Remaining work completes cleanly on the timer without trapping the user.
        var ticks = 0
        while fixture.coordinator.isLocked, ticks < station.workSeconds + 10 {
            ticks += 1
            fixture.clock.monotonic += 1.0
            fixture.coordinator.advanceWorkoutTick()
        }
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount == 1)
    }

    @Test("Watch-only and degraded 0.0 timer sessions never log formMeasured true or poison progression form gate")
    func watchOnlyAndDegradedTimerSessionsDoNotLogFormMeasured() async throws {
        // 1. Watch-only completion: biometric fused score is recorded, but camera form was never measured.
        let watchFixture = try CoordinatorFixture.make()
        defer { watchFixture.cleanup() }
        watchFixture.vision.startErrorToThrow = .cameraPermissionDenied
        watchFixture.coordinator.startSession(kind: .exerciseSnack)
        await watchFixture.coordinator.startVisionForCurrentStation()
        let watchStation = try #require(watchFixture.coordinator.activePlan?.stations.first)

        for second in 0...(watchStation.workSeconds + 1) {
            guard watchFixture.coordinator.isLocked else { break }
            let ts = TimeInterval(second)
            watchFixture.clock.monotonic = ts
            watchFixture.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 112,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.35,
                    activeKcal: ts * 0.12
                )
            )
        }
        #expect(watchFixture.coordinator.isLocked == false)
        let watchEntry = try #require(watchFixture.coordinator.profile.history.last)
        #expect(watchEntry.completed == true)
        #expect(watchEntry.formMeasured == false)
        #expect(watchEntry.averageFormScore == 0)
        #expect(watchEntry.averageFusedScore >= 0.72)
        #expect(watchFixture.coordinator.lastCelebration?.averageFormScore == nil)

        // 2. Camera off + idle/stationary Watch sample (degraded 0.0 snapshot) followed by timer completion.
        let degradedFixture = try CoordinatorFixture.make()
        defer { degradedFixture.cleanup() }
        degradedFixture.vision.startErrorToThrow = .cameraPermissionDenied
        degradedFixture.coordinator.startSession(kind: .exerciseSnack)
        await degradedFixture.coordinator.startVisionForCurrentStation()
        let degradedStation = try #require(degradedFixture.coordinator.activePlan?.stations.first)

        degradedFixture.clock.monotonic = 1.0
        degradedFixture.coordinator.ingestWatchSample(
            WatchTelemetrySample(
                timestamp: 1.0,
                heartRateBPM: 62,
                restingHeartRateBPM: 62,
                wristAccelRMS: 0.0,
                activeKcal: 0
            )
        )
        #expect(degradedFixture.coordinator.latestFusionSnapshot?.rollingAverageScore == 0)

        // Watch goes silent and the camera-off timer finishes the set.
        degradedFixture.clock.monotonic = 70.0
        var ticks = 0
        while degradedFixture.coordinator.isLocked, ticks < degradedStation.workSeconds + 10 {
            ticks += 1
            degradedFixture.clock.monotonic += 1.0
            degradedFixture.coordinator.advanceWorkoutTick()
        }
        #expect(degradedFixture.coordinator.isLocked == false)
        let degradedEntry = try #require(degradedFixture.coordinator.profile.history.last)
        #expect(degradedEntry.completed == true)
        #expect(degradedEntry.formMeasured == false)
        #expect(degradedEntry.averageFormScore == 0)
        #expect(degradedFixture.coordinator.lastCelebration?.averageFormScore == nil)
    }

    @Test("Stale latestVisionFrame is cleared on station advance and mid-session plan swap")
    func staleVisionFrameClearedOnStationAdvanceAndPlanSwap() async throws {
        // 1. Station advance: station 0 vision hold/cadence must never leak into station 1's CompletedSetSummary.
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        try #require(plan.stations.count >= 2)
        let first = plan.stations[0]
        let second = plan.stations[1]

        for sec in 0...(first.workSeconds + 1) {
            guard f.coordinator.stationPhase == .work && f.coordinator.currentStationIndex == 0 else { break }
            let ts = TimeInterval(sec)
            f.clock.monotonic = ts
            let frame = VisionOverlayFrame(
                poseFrame: PoseFrame(timestamp: ts, joints: [:]),
                poseResult: PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .isometricHold,
                    primaryAngleDeg: 105,
                    phase: .holding,
                    validHoldSeconds: 28,
                    cadenceCyclesPerMinute: 54,
                    frameQualityScore: 0.93,
                    isPoseVisible: true
                )
            )
            f.coordinator.ingestVisionFrame(frame)
        }
        #expect(f.coordinator.stationPhase == .rest)
        #expect(f.coordinator.lastCompletedSet?.holdSeconds == 28)
        #expect(f.coordinator.lastCompletedSet?.cadenceCPM == 54)

        // Advance through rest to station 1: latestVisionFrame must be cleared.
        for _ in 0..<first.restSeconds {
            f.coordinator.advanceWorkoutTick()
        }
        #expect(f.coordinator.currentStationIndex == 1)
        #expect(f.coordinator.stationPhase == .work)
        #expect(f.coordinator.latestVisionFrame == nil)

        // Complete station 1 with Watch-only telemetry (no new Vision frames): hold/cadence must be 0, not 28/54.
        let watchStart = Int(f.clock.monotonic) + 1
        for offset in 0...(second.workSeconds + 2) {
            guard f.coordinator.currentStationIndex == 1 && f.coordinator.stationPhase == .work else { break }
            let ts = TimeInterval(watchStart + offset)
            f.clock.monotonic = ts
            f.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 114,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.36,
                    activeKcal: Double(offset) * 0.1
                )
            )
        }
        let station1Set = try #require(f.coordinator.lastCompletedSet)
        #expect(station1Set.stationIndex == 1)
        #expect(station1Set.holdSeconds == 0)
        #expect(station1Set.cadenceCPM == 0)
        #expect(station1Set.averageFormScore == nil)

        // 2. Plan swap (`swapToActiveRecovery`): clears stale Vision frame before the rebuilt plan runs.
        let g = try CoordinatorFixture.make()
        defer { g.cleanup() }
        g.coordinator.startSession(kind: .anchor)
        g.clock.monotonic = 5.0
        g.coordinator.ingestVisionFrame(
            VisionOverlayFrame(
                poseFrame: PoseFrame(timestamp: 5.0, joints: [:]),
                poseResult: PoseFrameResult(
                    timestamp: 5.0,
                    trackingMode: .isometricHold,
                    primaryAngleDeg: 100,
                    phase: .holding,
                    validHoldSeconds: 19,
                    cadenceCyclesPerMinute: 46,
                    frameQualityScore: 0.91,
                    isPoseVisible: true
                )
            )
        )
        #expect(g.coordinator.latestVisionFrame != nil)
        _ = g.coordinator.swapToActiveRecovery()
        #expect(g.coordinator.latestVisionFrame == nil)
    }
}
