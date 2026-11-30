import AppKit
import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import os
import SwiftUI
import Testing

// MARK: - Test Doubles for KioskLockController

@MainActor
private final class MockOverlayWindowHandle: KioskOverlayWindowHandle {
    let screenIndex: Int
    let isPrimary: Bool
    private(set) var presentCount: Int = 0
    private(set) var reassertCount: Int = 0
    private(set) var closeCount: Int = 0
    private(set) var presentAnimatedFlags: [Bool] = []
    private(set) var closeAnimatedFlags: [Bool] = []

    init(screenIndex: Int, isPrimary: Bool) {
        self.screenIndex = screenIndex
        self.isPrimary = isPrimary
    }

    func present() {
        presentCount += 1
    }

    func present(animated: Bool) {
        presentAnimatedFlags.append(animated)
        presentCount += 1
    }

    func reassertOrdering() {
        reassertCount += 1
    }

    func closeAndOrderOut() {
        closeCount += 1
    }

    func closeAndOrderOut(animated: Bool) {
        closeAnimatedFlags.append(animated)
        closeCount += 1
    }
}

@MainActor
private final class MockKioskPlatform {
    var displayCount: Int = 2
    var monotonicClock: TimeInterval = 1_000.0
    var liveModifierOverride: EscapeModifierFlags?

    private(set) var createdWindowsHistory: [[MockOverlayWindowHandle]] = []
    private(set) var presentationOptionsHistory: [NSApplication.PresentationOptions] = []
    private(set) var activateCount: Int = 0
    private(set) var activeKeyMonitorCount: Int = 0
    private(set) var activeObserverCount: Int = 0
    private(set) var activeTimerCount: Int = 0
    private(set) var lastScheduledTickInterval: TimeInterval?

    private var keyHandler: (@MainActor (KioskKeyEventKind) -> Bool)?
    private var lifecycleHandler: (@MainActor (KioskLifecycleEvent) -> Void)?
    private var timerTickHandler: (@MainActor () -> Void)?

    var currentPresentationOptions: NSApplication.PresentationOptions? {
        presentationOptionsHistory.last
    }

    var latestWindows: [MockOverlayWindowHandle] {
        createdWindowsHistory.last ?? []
    }

    func makeEnvironment() -> KioskPlatformEnvironment {
        KioskPlatformEnvironment(
            makeOverlayWindows: { [unowned self] _ in
                let handles = (0..<self.displayCount).map { idx in
                    MockOverlayWindowHandle(screenIndex: idx, isPrimary: idx == 0)
                }
                self.createdWindowsHistory.append(handles)
                return handles
            },
            setPresentationOptions: { [unowned self] options in
                self.presentationOptionsHistory.append(options)
            },
            activateApp: { [unowned self] in
                self.activateCount += 1
            },
            installKeyMonitors: { [unowned self] handler in
                self.activeKeyMonitorCount += 1
                self.keyHandler = handler
                return { [weak self] in
                    guard let self else { return }
                    self.activeKeyMonitorCount = max(0, self.activeKeyMonitorCount - 1)
                    self.keyHandler = nil
                }
            },
            installLifecycleObservers: { [unowned self] handler in
                self.activeObserverCount += 1
                self.lifecycleHandler = handler
                return { [weak self] in
                    guard let self else { return }
                    self.activeObserverCount = max(0, self.activeObserverCount - 1)
                    self.lifecycleHandler = nil
                }
            },
            scheduleTickTimer: { [unowned self] interval, onTick in
                self.lastScheduledTickInterval = interval
                self.activeTimerCount += 1
                self.timerTickHandler = onTick
                return { [weak self] in
                    guard let self else { return }
                    self.activeTimerCount = max(0, self.activeTimerCount - 1)
                    self.timerTickHandler = nil
                }
            },
            monotonicNow: { [unowned self] in
                self.monotonicClock
            },
            liveModifierFlags: { [unowned self] in
                self.liveModifierOverride
            }
        )
    }

    @discardableResult
    func sendKey(_ event: KioskKeyEventKind) -> Bool {
        keyHandler?(event) ?? false
    }

    func sendLifecycle(_ event: KioskLifecycleEvent) {
        lifecycleHandler?(event)
    }

    func fireTimerTick() {
        timerTickHandler?()
    }
}

// MARK: - Emergency Escape Hold Tracker Tests

@Suite("Emergency Escape Hold Tracker")
struct EmergencyEscapeHoldTrackerTests {
    @Test("Continuous 15.0s Ctrl+Opt+Cmd+Esc hold triggers exactly at 15.0s including key repeats")
    func continuousHoldTriggersAt15Seconds() {
        var tracker = EmergencyEscapeHoldTracker()
        #expect(tracker.requiredHoldDuration == 15.0)
        #expect(tracker.progress == .idle)

        let p0 = tracker.handleKeyDown(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: .requiredEscapeModifiers,
            isRepeat: false,
            at: 100.0
        )
        #expect(p0.isHolding == true)
        #expect(p0.elapsedSeconds == 0.0)
        #expect(p0.triggered == false)
        #expect(p0.fractionComplete == 0.0)

        let p5 = tracker.tick(at: 105.0)
        #expect(p5.isHolding == true)
        #expect(p5.elapsedSeconds == 5.0)
        #expect(p5.triggered == false)

        // macOS sends repeated keyDown events while Escape is held; must NOT reset hold start.
        let pRepeat = tracker.handleKeyDown(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: .requiredEscapeModifiers,
            isRepeat: true,
            at: 110.0
        )
        #expect(tracker.holdStartTimestamp == 100.0)
        #expect(pRepeat.isHolding == true)
        #expect(pRepeat.elapsedSeconds == 10.0)
        #expect(pRepeat.triggered == false)

        let p149 = tracker.tick(at: 114.9)
        #expect(p149.isHolding == true)
        #expect(abs(p149.elapsedSeconds - 14.9) < 0.0001)
        #expect(p149.triggered == false)
        #expect(p149.fractionComplete < 1.0)

        let p150 = tracker.tick(at: 115.0)
        #expect(p150.triggered == true)
        #expect(p150.elapsedSeconds == 15.0)
        #expect(p150.fractionComplete == 1.0)
    }

    @Test("Releasing Escape at 14.9s immediately resets to idle and requires a fresh 15.0s hold")
    func releaseEscapeAt14Point9SecondsResetsImmediately() {
        var tracker = EmergencyEscapeHoldTracker()

        _ = tracker.handleKeyDown(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: .requiredEscapeModifiers,
            at: 50.0
        )
        let beforeRelease = tracker.tick(at: 64.9)
        #expect(beforeRelease.isHolding == true)
        #expect(beforeRelease.triggered == false)
        #expect(abs(beforeRelease.elapsedSeconds - 14.9) < 0.0001)

        let afterRelease = tracker.handleKeyUp(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: .requiredEscapeModifiers,
            at: 64.9
        )
        #expect(afterRelease == .idle)
        #expect(tracker.holdStartTimestamp == nil)
        #expect(tracker.isEscapeKeyDown == false)
        #expect(tracker.tick(at: 66.0) == .idle)

        // Fresh press must hold a full new 15.0s with no carried-over progress.
        _ = tracker.handleKeyDown(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: .requiredEscapeModifiers,
            at: 70.0
        )
        #expect(tracker.tick(at: 84.9).triggered == false)
        #expect(tracker.tick(at: 85.0).triggered == true)
    }

    @Test("Releasing ANY single modifier (Control, Option, or Command) at 14.9s immediately resets to idle")
    func releaseAnySingleModifierAt14Point9ResetsImmediately() {
        let partialAfterDrop: [EscapeModifierFlags] = [
            [.option, .command],   // Control released
            [.control, .command],  // Option released
            [.control, .option]    // Command released
        ]

        for remainingModifiers in partialAfterDrop {
            var tracker = EmergencyEscapeHoldTracker()
            _ = tracker.handleKeyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: .requiredEscapeModifiers,
                at: 200.0
            )
            #expect(tracker.tick(at: 214.9).isHolding == true)
            #expect(tracker.tick(at: 214.9).triggered == false)

            let resetProgress = tracker.handleFlagsChanged(modifiers: remainingModifiers, at: 214.9)
            #expect(resetProgress == .idle)
            #expect(tracker.holdStartTimestamp == nil)
            #expect(tracker.tick(at: 220.0) == .idle)

            // Re-engaging the dropped modifier while Escape stays down starts fresh at 221.0.
            let restarted = tracker.handleFlagsChanged(modifiers: .requiredEscapeModifiers, at: 221.0)
            #expect(restarted.isHolding == true)
            #expect(restarted.elapsedSeconds == 0.0)
            #expect(tracker.tick(at: 235.9).triggered == false)
            #expect(tracker.tick(at: 236.0).triggered == true)
        }
    }

    @Test("Partial modifier combinations and non-Escape keys are rejected")
    func partialModifiersAndWrongKeysRejected() {
        let incompleteModifierSets: [EscapeModifierFlags] = [
            [],
            [.control],
            [.option],
            [.command],
            [.control, .option],
            [.control, .command],
            [.option, .command],
            [.shift, .command]
        ]

        for modifiers in incompleteModifierSets {
            var tracker = EmergencyEscapeHoldTracker()
            let down = tracker.handleKeyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: modifiers,
                at: 10.0
            )
            #expect(down == .idle)
            #expect(tracker.tick(at: 25.0) == .idle)
            #expect(tracker.tick(at: 40.0).triggered == false)
        }

        // Wrong key code with all 3 modifiers held must also stay idle.
        var wrongKeyTracker = EmergencyEscapeHoldTracker()
        let wrongKeyDown = wrongKeyTracker.handleKeyDown(
            keyCode: 49, // Space
            modifiers: .requiredEscapeModifiers,
            at: 10.0
        )
        #expect(wrongKeyDown == .idle)
        #expect(wrongKeyTracker.tick(at: 30.0) == .idle)
    }

    @Test("NSEvent.ModifierFlags bridge maps Control+Option+Command accurately")
    func nsEventModifierFlagsConversion() {
        let full = EscapeModifierFlags(nsEventFlags: [.control, .option, .command])
        #expect(full.contains(.requiredEscapeModifiers) == true)

        let missingOption = EscapeModifierFlags(nsEventFlags: [.control, .command])
        #expect(missingOption.contains(.requiredEscapeModifiers) == false)

        let withCapsLock = EscapeModifierFlags(nsEventFlags: [.control, .option, .command, .capsLock])
        #expect(withCapsLock.contains(.requiredEscapeModifiers) == true)
    }

    @Test("Pressing Escape before modifiers starts hold once all three modifiers are engaged")
    func escapePressedBeforeModifiersStartsFreshHold() {
        var tracker = EmergencyEscapeHoldTracker()

        let escOnly = tracker.handleKeyDown(
            keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
            modifiers: [],
            at: 10.0
        )
        #expect(escOnly == .idle)
        #expect(tracker.isEscapeKeyDown == true)

        let modsAdded = tracker.handleFlagsChanged(modifiers: .requiredEscapeModifiers, at: 12.0)
        #expect(modsAdded.isHolding == true)
        #expect(modsAdded.elapsedSeconds == 0.0)
        #expect(tracker.holdStartTimestamp == 12.0)

        #expect(tracker.tick(at: 26.9).triggered == false)
        #expect(tracker.tick(at: 27.0).triggered == true)
    }
}

// MARK: - KioskLockController Safety & Recovery Tests

@Suite("KioskLockController Safety, Multi-Monitor & Recovery Valve")
@MainActor
struct KioskLockControllerSafetyTests {
    @Test("Kiosk presentation options and overlay window collection behavior match safety specification")
    func kioskStaticOptionsMatchSpecification() {
        let expectedPresentation: NSApplication.PresentationOptions = [
            .hideDock,
            .hideMenuBar,
            .disableProcessSwitching,
            .disableForceQuit,
            .disableSessionTermination,
            .disableHideApplication
        ]
        #expect(KioskLockController.kioskPresentationOptions == expectedPresentation)

        let expectedCollectionBehavior: NSWindow.CollectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        #expect(KioskOverlayWindow.kioskCollectionBehavior == expectedCollectionBehavior)
    }

    @Test("Lock covers every monitor, rebuilds on screen parameter changes, re-asserts options, and unlocks cleanly")
    func multiMonitorLockRebuildAndUnlockLifecycle() {
        let platform = MockKioskPlatform()
        platform.displayCount = 2
        let controller = KioskLockController(environment: platform.makeEnvironment())

        controller.lock { _, _ in AnyView(EmptyView()) }

        #expect(controller.isLocked == true)
        #expect(platform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)
        #expect(platform.latestWindows.count == 2)
        #expect(platform.latestWindows[0].isPrimary == true)
        #expect(platform.latestWindows[1].isPrimary == false)
        #expect(platform.latestWindows.allSatisfy { $0.presentCount == 1 })
        #expect(platform.activeKeyMonitorCount == 1)
        #expect(platform.activeObserverCount == 1)

        let initialWindows = platform.latestWindows

        // Connect a third monitor while locked -> rebuilds overlays seamlessly without leaking previous windows.
        platform.displayCount = 3
        platform.sendLifecycle(.screenParametersChanged)

        #expect(initialWindows.allSatisfy { $0.closeCount == 1 })
        #expect(platform.latestWindows.count == 3)
        #expect(platform.latestWindows.filter(\.isPrimary).count == 1)
        #expect(platform.latestWindows.filter { !$0.isPrimary }.count == 2)
        #expect(platform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)

        // Focus / wake notifications re-assert kiosk presentation options and window ordering.
        let optionsCountBeforeReassert = platform.presentationOptionsHistory.count
        platform.sendLifecycle(.appDidResignActive)
        platform.sendLifecycle(.appDidBecomeActive)
        platform.sendLifecycle(.workspaceDidWake)
        #expect(platform.presentationOptionsHistory.count == optionsCountBeforeReassert + 3)
        #expect(platform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)

        let rebuiltWindows = platform.latestWindows
        controller.unlock()

        #expect(controller.isLocked == false)
        #expect(platform.currentPresentationOptions == [])
        #expect(rebuiltWindows.allSatisfy { $0.closeCount == 1 })
        #expect(platform.activeKeyMonitorCount == 0)
        #expect(platform.activeObserverCount == 0)
        #expect(platform.activeTimerCount == 0)

        // Re-asserting after unlock must remain a no-op (never re-locks Dock/MenuBar).
        let countAfterUnlock = platform.presentationOptionsHistory.count
        controller.reassertKioskOptions()
        #expect(platform.presentationOptionsHistory.count == countAfterUnlock)
        #expect(platform.currentPresentationOptions == [])
    }

    @Test("15.0s continuous hold unlocks and restores PresentationOptions BEFORE invoking emergency escape callback")
    func fifteenSecondHoldUnlocksBeforeCallback() {
        let platform = MockKioskPlatform()
        platform.monotonicClock = 500.0
        let controller = KioskLockController(environment: platform.makeEnvironment())

        var progressUpdates: [EmergencyEscapeProgress] = []
        var callbackReason: String?
        var wasLockedDuringCallback: Bool?
        var presentationOptionsDuringCallback: NSApplication.PresentationOptions?
        var allWindowsClosedDuringCallback: Bool?

        controller.onEscapeProgressChanged = { progress in
            progressUpdates.append(progress)
        }

        controller.lock { _, _ in AnyView(EmptyView()) }
        let lockedWindows = platform.latestWindows

        controller.onEmergencyEscapeTriggered = { reason in
            callbackReason = reason
            wasLockedDuringCallback = controller.isLocked
            presentationOptionsDuringCallback = platform.currentPresentationOptions
            allWindowsClosedDuringCallback = lockedWindows.allSatisfy { $0.closeCount == 1 }
        }

        let swallowed = platform.sendKey(
            .keyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: .requiredEscapeModifiers,
                isRepeat: false
            )
        )
        #expect(swallowed == true)
        #expect(platform.activeTimerCount == 1)
        #expect(platform.lastScheduledTickInterval == 0.1)

        // Advance in 0.1s increments to 14.9s: must remain locked.
        for step in 1...149 {
            platform.monotonicClock = 500.0 + Double(step) * 0.1
            platform.fireTimerTick()
        }
        #expect(controller.isLocked == true)
        #expect(callbackReason == nil)
        #expect(abs(controller.escapeProgress.elapsedSeconds - 14.9) < 0.01)

        // Advance to 15.0s: must unlock FIRST, then notify callback with exact reason.
        platform.monotonicClock = 515.0
        platform.fireTimerTick()

        #expect(callbackReason == KioskLockController.emergencyHoldEscapeReason)
        #expect(wasLockedDuringCallback == false)
        #expect(presentationOptionsDuringCallback == [])
        #expect(allWindowsClosedDuringCallback == true)
        #expect(controller.isLocked == false)
        #expect(controller.escapeProgress == .idle)
        #expect(platform.activeTimerCount == 0)
        #expect(platform.activeKeyMonitorCount == 0)
        #expect(progressUpdates.contains { $0.triggered })
    }

    @Test("Live modifier cross-check resets hold immediately if OS flags drop without flagsChanged")
    func liveModifierCrossCheckResetsHold() {
        let platform = MockKioskPlatform()
        platform.monotonicClock = 100.0
        platform.liveModifierOverride = .requiredEscapeModifiers
        let controller = KioskLockController(environment: platform.makeEnvironment())

        controller.lock { _, _ in AnyView(EmptyView()) }

        platform.sendKey(
            .keyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: .requiredEscapeModifiers,
                isRepeat: false
            )
        )
        platform.monotonicClock = 110.0
        platform.fireTimerTick()
        #expect(controller.escapeProgress.isHolding == true)
        #expect(controller.escapeProgress.elapsedSeconds == 10.0)

        // Simulate Option key released while flagsChanged was missed.
        platform.liveModifierOverride = [.control, .command]
        platform.monotonicClock = 110.1
        platform.fireTimerTick()

        #expect(controller.escapeProgress == .idle)
        #expect(platform.activeTimerCount == 0)
        #expect(controller.isLocked == true)

        controller.unlock()
    }

    @Test("32-character recovery phrase validates strictly and unlocks before callback on match")
    func recoveryPhraseValidationAndUnlockOrdering() {
        let platform = MockKioskPlatform()
        let controller = KioskLockController(environment: platform.makeEnvironment())
        let expectedPhrase = CaliLockSettingsStore.generateRecoveryPhrase()
        #expect(expectedPhrase.count == 32)

        var triggerReasons: [String] = []
        var wasLockedAtCallback: Bool?
        var optionsAtCallback: NSApplication.PresentationOptions?

        controller.lock { _, _ in AnyView(EmptyView()) }
        controller.onEmergencyEscapeTriggered = { reason in
            triggerReasons.append(reason)
            wasLockedAtCallback = controller.isLocked
            optionsAtCallback = platform.currentPresentationOptions
        }

        // Empty phrase rejected.
        #expect(controller.submitRecoveryPhrase("", expectedPhrase: expectedPhrase) == false)
        // Wrong 32-char phrase rejected.
        let wrongPhrase = String(expectedPhrase.dropLast()) + (expectedPhrase.last == "A" ? "B" : "A")
        #expect(wrongPhrase.count == 32)
        #expect(controller.submitRecoveryPhrase(wrongPhrase, expectedPhrase: expectedPhrase) == false)
        // Too-short phrase rejected.
        #expect(controller.submitRecoveryPhrase("CL-SHORT", expectedPhrase: expectedPhrase) == false)
        // Invalid expected length rejected.
        #expect(controller.submitRecoveryPhrase("short", expectedPhrase: "short") == false)
        #expect(controller.isLocked == true)
        #expect(triggerReasons.isEmpty)

        // Matching phrase (with outer whitespace trimmed by CaliLockSettingsStore) unlocks cleanly first.
        let accepted = controller.submitRecoveryPhrase("  \(expectedPhrase)\n", expectedPhrase: expectedPhrase)
        #expect(accepted == true)
        #expect(controller.isLocked == false)
        #expect(wasLockedAtCallback == false)
        #expect(optionsAtCallback == [])
        #expect(triggerReasons == [KioskLockController.recoveryPhraseEscapeReason])
    }

    @Test("Fail-safe teardown restores PresentationOptions on willTerminate and on controller deinit")
    func failSafeTeardownOnWillTerminateAndDeinit() {
        // 1. willTerminateNotification while locked.
        let terminatePlatform = MockKioskPlatform()
        let terminateController = KioskLockController(environment: terminatePlatform.makeEnvironment())
        terminateController.lock { _, _ in AnyView(EmptyView()) }
        let terminateWindows = terminatePlatform.latestWindows

        terminatePlatform.sendLifecycle(.appWillTerminate)

        #expect(terminateController.isLocked == false)
        #expect(terminatePlatform.currentPresentationOptions == [])
        #expect(terminateWindows.allSatisfy { $0.closeCount == 1 })
        #expect(terminatePlatform.activeKeyMonitorCount == 0)
        #expect(terminatePlatform.activeObserverCount == 0)

        // 2. deinit while locked (without calling unlock()).
        let deinitPlatform = MockKioskPlatform()
        var deinitWindows: [MockOverlayWindowHandle] = []
        do {
            let scopedController = KioskLockController(environment: deinitPlatform.makeEnvironment())
            scopedController.lock { _, _ in AnyView(EmptyView()) }
            deinitWindows = deinitPlatform.latestWindows
            #expect(deinitPlatform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)
        }

        #expect(deinitPlatform.currentPresentationOptions == [])
        #expect(deinitWindows.allSatisfy { $0.closeCount == 1 })
        #expect(deinitPlatform.activeKeyMonitorCount == 0)
        #expect(deinitPlatform.activeObserverCount == 0)
        #expect(deinitPlatform.activeTimerCount == 0)
    }

    @Test("Persisted override reasons keep their literal values (SessionHistoryRow matches them in old logs)")
    func persistedOverrideReasonLiterals() {
        #expect(KioskLockController.emergencyHoldEscapeReason == "15s Ctrl+Opt+Cmd+Esc hold")
        #expect(KioskLockController.recoveryPhraseEscapeReason == "32-character recovery phrase")
        #expect(KioskLockController.legacyRecoveryPhraseEscapeReason == "recovery_phrase")
        #expect(LockPolicyEngine.freeSnoozeMarker == "snooze:free")
        #expect(LockPolicyEngine.debtSnoozeMarker == "snooze:debt")
        #expect(LockPolicyEngine.emergencyEscapeDefaultReason == "emergency_escape")
    }
}

// MARK: - Studio Black Kiosk Window, Fades & Plain Escape Tests

@Suite("KioskLockController Studio Black window, fades & plain Escape hook")
@MainActor
struct KioskStudioBlackTests {
    private static let plainEscape = KioskKeyEventKind.keyDown(
        keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
        modifiers: [],
        isRepeat: false
    )

    @Test("lock() fades every window in; a screen-parameter rebuild presents un-animated")
    func lockPresentsAnimatedRebuildDoesNot() {
        let platform = MockKioskPlatform()
        platform.displayCount = 2
        let controller = KioskLockController(environment: platform.makeEnvironment())

        controller.lock { _, _ in AnyView(EmptyView()) }
        let lockWindows = platform.latestWindows

        #expect(lockWindows.count == 2)
        #expect(lockWindows.allSatisfy { $0.presentAnimatedFlags == [true] })
        #expect(lockWindows.allSatisfy { $0.presentCount == 1 })
        #expect(platform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)

        platform.displayCount = 3
        platform.sendLifecycle(.screenParametersChanged)
        let rebuiltWindows = platform.latestWindows

        #expect(rebuiltWindows.count == 3)
        #expect(rebuiltWindows.allSatisfy { $0.presentAnimatedFlags == [false] })
        #expect(rebuiltWindows.allSatisfy { $0.presentCount == 1 })
        // Replaced windows close instantly and are never presented again.
        #expect(lockWindows.allSatisfy { $0.presentCount == 1 })
        #expect(lockWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [false] })
        #expect(platform.currentPresentationOptions == KioskLockController.kioskPresentationOptions)

        controller.unlock()
        #expect(rebuiltWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [false] })
    }

    @Test("unlock(animated: true) restores options, monitors and observers synchronously; escape valves stay instant")
    func unlockAnimatedRestoresOptionsSynchronously() {
        // 1. Animated unlock: everything except the window fade is released in the same call.
        let platform = MockKioskPlatform()
        let controller = KioskLockController(environment: platform.makeEnvironment())
        controller.lock { _, _ in AnyView(EmptyView()) }
        let windows = platform.latestWindows
        #expect(platform.activeKeyMonitorCount == 1)
        #expect(platform.activeObserverCount == 1)

        controller.unlock(animated: true)

        #expect(controller.isLocked == false)
        #expect(platform.currentPresentationOptions == [])
        #expect(platform.activeKeyMonitorCount == 0)
        #expect(platform.activeObserverCount == 0)
        #expect(platform.activeTimerCount == 0)
        #expect(controller.escapeProgress == .idle)
        #expect(windows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [true] })

        let countAfterUnlock = platform.presentationOptionsHistory.count
        controller.reassertKioskOptions()
        #expect(platform.presentationOptionsHistory.count == countAfterUnlock)

        // 2. The 15 s emergency hold unlocks instantly.
        let holdPlatform = MockKioskPlatform()
        holdPlatform.monotonicClock = 500.0
        let holdController = KioskLockController(environment: holdPlatform.makeEnvironment())
        holdController.lock { _, _ in AnyView(EmptyView()) }
        let holdWindows = holdPlatform.latestWindows
        holdPlatform.sendKey(
            .keyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: .requiredEscapeModifiers,
                isRepeat: false
            )
        )
        holdPlatform.monotonicClock = 515.0
        holdPlatform.fireTimerTick()

        #expect(holdController.isLocked == false)
        #expect(holdPlatform.currentPresentationOptions == [])
        #expect(holdWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [false] })

        // 3. The recovery phrase unlocks instantly.
        let phrasePlatform = MockKioskPlatform()
        let phraseController = KioskLockController(environment: phrasePlatform.makeEnvironment())
        let expectedPhrase = CaliLockSettingsStore.generateRecoveryPhrase()
        phraseController.lock { _, _ in AnyView(EmptyView()) }
        let phraseWindows = phrasePlatform.latestWindows
        #expect(phraseController.submitRecoveryPhrase(expectedPhrase, expectedPhrase: expectedPhrase) == true)
        #expect(phraseWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [false] })

        // 4. willTerminate unlocks instantly.
        let terminatePlatform = MockKioskPlatform()
        let terminateController = KioskLockController(environment: terminatePlatform.makeEnvironment())
        terminateController.lock { _, _ in AnyView(EmptyView()) }
        let terminateWindows = terminatePlatform.latestWindows
        terminatePlatform.sendLifecycle(.appWillTerminate)
        #expect(terminateController.isLocked == false)
        #expect(terminateWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [false] })

        // 5. The fail-safe deinit closes through the instant path.
        let deinitPlatform = MockKioskPlatform()
        var deinitWindows: [MockOverlayWindowHandle] = []
        do {
            let scopedController = KioskLockController(environment: deinitPlatform.makeEnvironment())
            scopedController.lock { _, _ in AnyView(EmptyView()) }
            deinitWindows = deinitPlatform.latestWindows
        }
        #expect(deinitPlatform.currentPresentationOptions == [])
        #expect(deinitWindows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags.isEmpty })
    }

    @Test("A lock that starts during the unlock fade closes the fading windows at once")
    func lockDuringUnlockFadeClosesFadingWindows() {
        let platform = MockKioskPlatform()
        let controller = KioskLockController(environment: platform.makeEnvironment())
        controller.lock { _, _ in AnyView(EmptyView()) }
        let fading = platform.latestWindows
        controller.unlock(animated: true)
        #expect(fading.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [true] })

        controller.lock { _, _ in AnyView(EmptyView()) }
        // Closed instantly (the un-animated path) before the new windows present.
        #expect(fading.allSatisfy { $0.closeCount == 2 && $0.closeAnimatedFlags == [true] })
        #expect(platform.latestWindows.allSatisfy { $0.presentAnimatedFlags == [true] && $0.closeCount == 0 })

        // A later lock does not close them again.
        controller.unlock()
        controller.lock { _, _ in AnyView(EmptyView()) }
        #expect(fading.allSatisfy { $0.closeCount == 2 })
    }

    @Test("Plain Escape keyDown fires the callback once while locked and is swallowed only when used")
    func plainEscapeCallback() {
        let platform = MockKioskPlatform()
        let controller = KioskLockController(environment: platform.makeEnvironment())
        // A reference box: the @Sendable callback reads `used` after the test flips it.
        final class Probe: @unchecked Sendable { var fires = 0; var used = false }
        let probe = Probe()
        controller.onPlainEscapeKeyDown = {
            probe.fires += 1
            return probe.used
        }

        controller.lock { _, _ in AnyView(EmptyView()) }

        // Plain Escape the callback does not use (work phase): fires once, not swallowed.
        #expect(platform.sendKey(Self.plainEscape) == false)
        #expect(probe.fires == 1)
        #expect(controller.isLocked == true)

        // A used Escape (victory skip) is swallowed, so AppKit never reaches noResponder -> NSBeep.
        probe.used = true
        #expect(controller.handleKeyEvent(Self.plainEscape) == true)
        #expect(probe.fires == 2)
        probe.used = false

        // Key repeat and key up never fire.
        #expect(platform.sendKey(.keyDown(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: [], isRepeat: true)) == false)
        #expect(platform.sendKey(.keyUp(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: [])) == false)
        #expect(probe.fires == 2)

        // Shift is not one of Ctrl/Opt/Cmd: still a plain Escape.
        #expect(platform.sendKey(.keyDown(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: [.shift], isRepeat: false)) == false)
        #expect(probe.fires == 3)
        platform.sendKey(.keyUp(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: [.shift]))

        // Any of Ctrl/Opt/Cmd held: not fired (the full chord is swallowed and starts the emergency hold).
        for modifiers: EscapeModifierFlags in [[.control], [.option], [.command]] {
            platform.sendKey(.keyDown(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: modifiers, isRepeat: false))
            platform.sendKey(.keyUp(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: modifiers))
        }
        let swallowed = platform.sendKey(
            .keyDown(
                keyCode: EmergencyEscapeHoldTracker.escapeKeyCode,
                modifiers: .requiredEscapeModifiers,
                isRepeat: false
            )
        )
        #expect(swallowed == true)
        #expect(probe.fires == 3)
        #expect(controller.escapeProgress.isHolding == true)
        platform.sendKey(.flagsChanged(modifiers: []))
        platform.sendKey(.keyUp(keyCode: EmergencyEscapeHoldTracker.escapeKeyCode, modifiers: []))
        #expect(controller.escapeProgress == .idle)

        // Other keys never fire.
        #expect(platform.sendKey(.keyDown(keyCode: 36, modifiers: [], isRepeat: false)) == false)
        #expect(probe.fires == 3)

        // Nothing fires once unlocked.
        controller.unlock()
        #expect(controller.handleKeyEvent(Self.plainEscape) == false)
        #expect(platform.sendKey(Self.plainEscape) == false)
        #expect(probe.fires == 3)
    }

    @Test("The plain Escape callback may unlock re-entrantly from inside the key monitor")
    func plainEscapeCallbackMayUnlockReentrantly() {
        let platform = MockKioskPlatform()
        let controller = KioskLockController(environment: platform.makeEnvironment())
        var fireCount = 0
        controller.onPlainEscapeKeyDown = { [weak controller] in
            fireCount += 1
            controller?.unlock(animated: true)
            return true
        }

        controller.lock { _, _ in AnyView(EmptyView()) }
        let windows = platform.latestWindows

        let swallowed = platform.sendKey(Self.plainEscape)

        #expect(swallowed == true)
        #expect(fireCount == 1)
        #expect(controller.isLocked == false)
        #expect(platform.currentPresentationOptions == [])
        #expect(platform.activeKeyMonitorCount == 0)
        #expect(platform.activeObserverCount == 0)
        #expect(platform.activeTimerCount == 0)
        #expect(controller.escapeProgress == .idle)
        #expect(windows.allSatisfy { $0.closeCount == 1 && $0.closeAnimatedFlags == [true] })

        // A following keyDown reaches nothing and fires nothing.
        #expect(platform.sendKey(Self.plainEscape) == false)
        #expect(controller.handleKeyEvent(Self.plainEscape) == false)
        #expect(fireCount == 1)
        #expect(platform.activeTimerCount == 0)
    }

    @Test("Kiosk overlay window is pure black, opaque and always dark")
    func overlayWindowIsPureBlackAndDark() throws {
        guard let screen = NSScreen.main else {
            // No display attached (headless runner): nothing to construct.
            return
        }
        let window = KioskOverlayWindow(for: screen, rootView: AnyView(EmptyView()))
        defer { window.close() }

        #expect(window.backgroundColor == DirectionCTheme.groundNSColor)
        let background = try #require(window.backgroundColor.usingColorSpace(.sRGB))
        #expect(background.redComponent == 0)
        #expect(background.greenComponent == 0)
        #expect(background.blueComponent == 0)
        #expect(background.alphaComponent == 1)
        #expect(window.isOpaque == true)
        #expect(window.ignoresMouseEvents == false)
        #expect(window.appearance?.name == .darkAqua)
        #expect(window.isVisible == false)
    }
}

// MARK: - ActiveCallDetector Tests

@Suite("ActiveCallDetector CoreAudio, EventKit & Cooldown")
struct ActiveCallDetectorTests {
    @Test("Active microphone defers lock during call and for full 120s post-call cooldown")
    func activeMicAndPostCallCooldown() async {
        let micActive = OSAllocatedUnfairLock(initialState: true)
        let detector = ActiveCallDetector(
            postCallCooldownSeconds: 120.0,
            microphoneProbe: { micActive.withLock { $0 } }
        )

        let t0 = Date(timeIntervalSince1970: 1_767_600_000)

        // Active call -> busy and deferred.
        let duringCall = await detector.currentStatus(at: t0)
        #expect(duringCall.isMicrophoneActive == true)
        #expect(duringCall.isBusyNow == true)
        #expect(duringCall.shouldDeferLock(at: t0) == true)

        // Call ends at t0 + 30s.
        micActive.withLock { $0 = false }
        let callEnd = t0.addingTimeInterval(30)
        let rightAfterEnd = await detector.currentStatus(at: callEnd)
        #expect(rightAfterEnd.isMicrophoneActive == false)
        #expect(rightAfterEnd.isBusyNow == false)
        #expect(rightAfterEnd.lastCallEndedAt == callEnd)
        #expect(rightAfterEnd.shouldDeferLock(at: callEnd) == true)

        // 60s into cooldown -> still deferred.
        let midCooldown = callEnd.addingTimeInterval(60)
        let midStatus = await detector.currentStatus(at: midCooldown)
        #expect(midStatus.shouldDeferLock(at: midCooldown) == true)
        #expect(midStatus.deferralEndDate(from: midCooldown) == callEnd.addingTimeInterval(120))

        // 119.9s into cooldown -> still deferred.
        let justBeforeExpiry = callEnd.addingTimeInterval(119.9)
        let almostDone = await detector.currentStatus(at: justBeforeExpiry)
        #expect(almostDone.shouldDeferLock(at: justBeforeExpiry) == true)

        // Exactly 120.0s after call end -> cooldown elapsed, lock allowed.
        let atExpiry = callEnd.addingTimeInterval(120.0)
        let afterCooldown = await detector.currentStatus(at: atExpiry)
        #expect(afterCooldown.shouldDeferLock(at: atExpiry) == false)
        #expect(afterCooldown.deferralEndDate(from: atExpiry) == nil)
    }

    @Test("Active camera in use by another app defers lock and applies 120s cooldown")
    func activeCameraInUseDefersWithCooldown() async {
        let cameraActive = OSAllocatedUnfairLock(initialState: true)
        let detector = ActiveCallDetector(
            postCallCooldownSeconds: 120.0,
            microphoneProbe: { false },
            cameraProbe: { cameraActive.withLock { $0 } }
        )

        let t0 = Date(timeIntervalSince1970: 1_767_610_000)
        let active = await detector.currentStatus(at: t0)
        #expect(active.isCameraInUseByOtherApp == true)
        #expect(active.shouldDeferLock(at: t0) == true)

        cameraActive.withLock { $0 = false }
        let endTime = t0.addingTimeInterval(45)
        let ended = await detector.currentStatus(at: endTime)
        #expect(ended.isCameraInUseByOtherApp == false)
        #expect(ended.lastCallEndedAt == endTime)
        #expect(ended.shouldDeferLock(at: endTime.addingTimeInterval(119)) == true)
        #expect(ended.shouldDeferLock(at: endTime.addingTimeInterval(120)) == false)
    }

    @Test("EventKit busy filtering ignores all-day, free, cancelled, past, and future events")
    func calendarEventFilteringAndMeetingCooldown() async {
        let now = Date(timeIntervalSince1970: 1_767_620_000)

        let ignoredEvents: [CalendarEventSnapshot] = [
            // All-day busy event -> ignored
            CalendarEventSnapshot(
                title: "Company Holiday",
                startDate: now.addingTimeInterval(-3600),
                endDate: now.addingTimeInterval(3600 * 8),
                isAllDay: true,
                availability: .busy
            ),
            // Free availability event -> ignored
            CalendarEventSnapshot(
                title: "Optional Office Hours",
                startDate: now.addingTimeInterval(-600),
                endDate: now.addingTimeInterval(1800),
                isAllDay: false,
                availability: .free
            ),
            // Cancelled busy event -> ignored
            CalendarEventSnapshot(
                title: "Cancelled Sync",
                startDate: now.addingTimeInterval(-600),
                endDate: now.addingTimeInterval(1800),
                isAllDay: false,
                availability: .busy,
                isCancelled: true
            ),
            // Already ended event -> ignored
            CalendarEventSnapshot(
                title: "Previous Standup",
                startDate: now.addingTimeInterval(-1800),
                endDate: now,
                isAllDay: false,
                availability: .busy
            ),
            // Not started yet -> ignored (starts well after current meeting + cooldown window)
            CalendarEventSnapshot(
                title: "Upcoming Review",
                startDate: now.addingTimeInterval(3600),
                endDate: now.addingTimeInterval(5400),
                isAllDay: false,
                availability: .busy
            )
        ]

        #expect(ActiveCallDetector.activeBusyMeeting(from: ignoredEvents, at: now) == nil)

        // Two overlapping busy events -> picks the one ending latest.
        let shortBusy = CalendarEventSnapshot(
            title: "Quick Check-in",
            startDate: now.addingTimeInterval(-300),
            endDate: now.addingTimeInterval(600),
            availability: .busy
        )
        let longerBusy = CalendarEventSnapshot(
            title: "Architecture Deep Dive",
            startDate: now.addingTimeInterval(-300),
            endDate: now.addingTimeInterval(1800),
            availability: .busy
        )
        let allEvents = ignoredEvents + [shortBusy, longerBusy]
        let selected = ActiveCallDetector.activeBusyMeeting(from: allEvents, at: now)
        #expect(selected == ActiveCalendarMeeting(title: "Architecture Deep Dive", endDate: now.addingTimeInterval(1800)))

        // End-to-end ActiveCallDetector calendar deferral + 120s post-meeting cooldown.
        let detector = ActiveCallDetector(
            postCallCooldownSeconds: 120.0,
            microphoneProbe: { false },
            calendarProbe: { date in
                ActiveCallDetector.activeBusyMeeting(from: allEvents, at: date)
            },
            calendarAccessRequester: { true }
        )

        #expect(await detector.requestCalendarAccessIfNeeded() == true)

        let duringMeeting = await detector.currentStatus(at: now)
        #expect(duringMeeting.isInCalendarMeeting == true)
        #expect(duringMeeting.activeMeetingTitle == "Architecture Deep Dive")
        #expect(duringMeeting.activeMeetingEndDate == now.addingTimeInterval(1800))
        #expect(duringMeeting.shouldDeferLock(at: now) == true)

        // 30 seconds after meeting ends: cooldown anchored at meeting end -> still deferred until +120s.
        let meetingEnd = now.addingTimeInterval(1800)
        let thirtyAfter = meetingEnd.addingTimeInterval(30)
        let cooldownStatus = await detector.currentStatus(at: thirtyAfter)
        #expect(cooldownStatus.isInCalendarMeeting == false)
        #expect(cooldownStatus.lastCallEndedAt == meetingEnd)
        #expect(cooldownStatus.shouldDeferLock(at: thirtyAfter) == true)
        #expect(cooldownStatus.shouldDeferLock(at: meetingEnd.addingTimeInterval(119.9)) == true)
        #expect(cooldownStatus.shouldDeferLock(at: meetingEnd.addingTimeInterval(120.0)) == false)
    }

    @Test("Concurrent status checks remain thread-safe under Swift 6 concurrency")
    func concurrentStatusQueriesAreThreadSafe() async {
        let counter = OSAllocatedUnfairLock(initialState: 0)
        let detector = ActiveCallDetector(
            postCallCooldownSeconds: 120.0,
            microphoneProbe: {
                counter.withLock { value in
                    value += 1
                    return value.isMultiple(of: 2)
                }
            }
        )

        let baseDate = Date(timeIntervalSince1970: 1_767_630_000)
        await withTaskGroup(of: ActiveCallStatus.self) { group in
            for idx in 0..<40 {
                group.addTask {
                    await detector.currentStatus(at: baseDate.addingTimeInterval(Double(idx)))
                }
            }

            var resultsCount = 0
            for await status in group {
                #expect(status.postCallCooldownSeconds == 120.0)
                resultsCount += 1
            }
            #expect(resultsCount == 40)
        }
    }
}

// MARK: - LaunchAgentInstaller Tests

@Suite("LaunchAgentInstaller Plist & launchctl Lifecycle")
struct LaunchAgentInstallerTests {
    private func makeTempDirectory(prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("renderPlistData produces valid XML plist containing all required LaunchAgent keys")
    func renderPlistProducesValidXMLWithRequiredKeys() throws {
        let tempRoot = makeTempDirectory(prefix: "calilock-plist-render")
        let agentsDir = tempRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("Logs", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let installer = LaunchAgentInstaller(
            label: "com.saint.calilock",
            launchAgentsDirectory: agentsDir,
            logsDirectory: logsDir,
            uid: 501,
            launchctlRunner: { _ in LaunchctlExecutionResult(exitCode: 113) }
        )

        let executable = "/Applications/CaliLock.app/Contents/MacOS/CaliLockMac"
        let data = try installer.renderPlistData(executablePath: executable)

        let xmlString = try #require(String(data: data, encoding: .utf8))
        #expect(xmlString.hasPrefix("<?xml"))
        #expect(xmlString.contains("<!DOCTYPE plist"))

        var format: PropertyListSerialization.PropertyListFormat = .binary
        let decoded = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        #expect(format == .xml)

        let dict = try #require(decoded as? [String: Any])
        #expect(dict["Label"] as? String == "com.saint.calilock")
        #expect(dict["ProgramArguments"] as? [String] == [executable])
        #expect(dict["KeepAlive"] as? Bool == true)
        #expect(dict["RunAtLoad"] as? Bool == true)
        #expect(dict["ProcessType"] as? String == "Interactive")
        #expect(dict["StandardOutPath"] as? String == logsDir.appendingPathComponent("com.saint.calilock.stdout.log").path)
        #expect(dict["StandardErrorPath"] as? String == logsDir.appendingPathComponent("com.saint.calilock.stderr.log").path)

        #expect(throws: LaunchAgentError.invalidExecutablePath) {
            _ = try installer.renderPlistData(executablePath: "   \n  ")
        }
    }

    @Test("Install, status, and uninstall operate cleanly inside /tmp with mocked launchctl")
    func installStatusUninstallWithMockedLaunchctl() throws {
        let tempRoot = makeTempDirectory(prefix: "calilock-launchagent-lifecycle")
        let agentsDir = tempRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("Logs", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let state = OSAllocatedUnfairLock(initialState: (loaded: false, commands: [[String]]()))
        let installer = LaunchAgentInstaller(
            label: "com.saint.calilock.test",
            launchAgentsDirectory: agentsDir,
            logsDirectory: logsDir,
            uid: 501,
            launchctlRunner: { args in
                state.withLock { box in
                    box.commands.append(args)
                    switch args.first {
                    case "bootstrap":
                        box.loaded = true
                        return LaunchctlExecutionResult(exitCode: 0)
                    case "bootout":
                        box.loaded = false
                        return LaunchctlExecutionResult(exitCode: 0)
                    case "print":
                        return LaunchctlExecutionResult(exitCode: box.loaded ? 0 : 113)
                    default:
                        return LaunchctlExecutionResult(exitCode: 1, standardError: "unknown command")
                    }
                }
            }
        )

        #expect(installer.plistURL.path.hasPrefix(tempRoot.path))

        // Initial uninstalled state.
        let initial = installer.status()
        #expect(initial.isInstalled == false)
        #expect(initial.isLoaded == false)
        #expect(initial.executablePath == nil)

        // Install with bootstrap.
        let execPath = "/tmp/CaliLock.app/Contents/MacOS/CaliLockMac"
        let installed = try installer.install(executablePath: execPath, bootstrapWithLaunchctl: true)
        #expect(installed.isInstalled == true)
        #expect(installed.isLoaded == true)
        #expect(installed.executablePath == execPath)
        #expect(FileManager.default.fileExists(atPath: installer.plistURL.path))

        let liveStatus = installer.status()
        #expect(liveStatus.isInstalled == true)
        #expect(liveStatus.isLoaded == true)
        #expect(liveStatus.executablePath == execPath)
        #expect(liveStatus.lastError == nil)

        // Uninstall with bootout.
        let uninstalled = try installer.uninstall(bootoutWithLaunchctl: true)
        #expect(uninstalled.isInstalled == false)
        #expect(uninstalled.isLoaded == false)
        #expect(FileManager.default.fileExists(atPath: installer.plistURL.path) == false)

        let finalStatus = installer.status()
        #expect(finalStatus.isInstalled == false)
        #expect(finalStatus.isLoaded == false)

        let recorded = state.withLock { $0.commands }
        #expect(recorded == [
            ["print", "gui/501/com.saint.calilock.test"],
            ["bootstrap", "gui/501", installer.plistURL.path],
            ["print", "gui/501/com.saint.calilock.test"],
            ["bootout", "gui/501/com.saint.calilock.test"],
            ["print", "gui/501/com.saint.calilock.test"]
        ])
    }

    @Test("Re-install retries after bootout when already loaded, and uninstall tolerates already-unloaded service")
    func reinstallRetryAndIdempotentUninstall() throws {
        let tempRoot = makeTempDirectory(prefix: "calilock-launchagent-retry")
        let agentsDir = tempRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("Logs", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let tracker = OSAllocatedUnfairLock(initialState: (bootstrapAttempts: 0, commands: [[String]]()))
        let installer = LaunchAgentInstaller(
            label: "com.saint.calilock",
            launchAgentsDirectory: agentsDir,
            logsDirectory: logsDir,
            uid: 502,
            launchctlRunner: { args in
                tracker.withLock { box in
                    box.commands.append(args)
                    if args.first == "bootstrap" {
                        box.bootstrapAttempts += 1
                        if box.bootstrapAttempts == 1 {
                            return LaunchctlExecutionResult(exitCode: 5, standardError: "Bootstrap failed: 5: Input/output error")
                        }
                        return LaunchctlExecutionResult(exitCode: 0)
                    }
                    if args.first == "bootout" {
                        // Simulate already-not-loaded exit code 113 on uninstall.
                        return LaunchctlExecutionResult(exitCode: 113, standardError: "Boot-out failed: 113: Could not find specified service")
                    }
                    return LaunchctlExecutionResult(exitCode: 113)
                }
            }
        )

        let installed = try installer.install(
            executablePath: "/Applications/CaliLock.app/Contents/MacOS/CaliLockMac",
            bootstrapWithLaunchctl: true
        )
        #expect(installed.isInstalled == true)
        #expect(installed.isLoaded == true)

        let uninstalled = try installer.uninstall(bootoutWithLaunchctl: true)
        #expect(uninstalled.isInstalled == false)
        #expect(FileManager.default.fileExists(atPath: installer.plistURL.path) == false)

        let commands = tracker.withLock { $0.commands }
        #expect(commands == [
            ["bootstrap", "gui/502", installer.plistURL.path],
            ["bootout", "gui/502/com.saint.calilock"],
            ["bootstrap", "gui/502", installer.plistURL.path],
            ["bootout", "gui/502/com.saint.calilock"]
        ])
    }

    @Test("Install and uninstall without launchctl flags skip launchctl invocations entirely")
    func fileOnlyInstallAndUninstallSkipLaunchctl() throws {
        let tempRoot = makeTempDirectory(prefix: "calilock-launchagent-fileonly")
        let agentsDir = tempRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("Logs", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let invocations = OSAllocatedUnfairLock(initialState: 0)
        let installer = LaunchAgentInstaller(
            label: "com.saint.calilock.fileonly",
            launchAgentsDirectory: agentsDir,
            logsDirectory: logsDir,
            uid: 501,
            launchctlRunner: { _ in
                invocations.withLock { $0 += 1 }
                return LaunchctlExecutionResult(exitCode: 113)
            }
        )

        let installed = try installer.install(
            executablePath: "/tmp/CaliLockMac",
            bootstrapWithLaunchctl: false
        )
        #expect(installed.isInstalled == true)
        #expect(installed.isLoaded == false)
        #expect(invocations.withLock { $0 } == 0)

        let uninstalled = try installer.uninstall(bootoutWithLaunchctl: false)
        #expect(uninstalled.isInstalled == false)
        #expect(uninstalled.isLoaded == false)
        #expect(invocations.withLock { $0 } == 0)
    }

    @Test("Unexpected launchctl bootstrap or bootout failure surfaces LaunchAgentError.launchctlFailed")
    func unexpectedLaunchctlErrorsThrow() throws {
        let tempRoot = makeTempDirectory(prefix: "calilock-launchagent-errors")
        let agentsDir = tempRoot.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("Logs", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let failingBootstrap = LaunchAgentInstaller(
            label: "com.saint.calilock.failboot",
            launchAgentsDirectory: agentsDir,
            logsDirectory: logsDir,
            uid: 501,
            launchctlRunner: { _ in
                LaunchctlExecutionResult(exitCode: 1, standardError: "Operation not permitted")
            }
        )

        #expect(
            throws: LaunchAgentError.launchctlFailed(
                command: "bootstrap",
                exitCode: 1,
                stderr: "Operation not permitted"
            )
        ) {
            _ = try failingBootstrap.install(
                executablePath: "/tmp/CaliLockMac",
                bootstrapWithLaunchctl: true
            )
        }

        #expect(
            throws: LaunchAgentError.launchctlFailed(
                command: "bootout",
                exitCode: 1,
                stderr: "Operation not permitted"
            )
        ) {
            _ = try failingBootstrap.uninstall(bootoutWithLaunchctl: true)
        }
    }

    @Test("Locked public initializers conform cleanly to MacServiceContracts protocols")
    @MainActor
    func lockedPublicInitializersConformToProtocols() {
        let kiosk: any KioskLockControlling = KioskLockController()
        #expect(kiosk.isLocked == false)
        #expect(kiosk.escapeProgress == .idle)

        let detector: any ActiveCallDetecting = ActiveCallDetector()
        let customCooldownDetector: any ActiveCallDetecting = ActiveCallDetector(postCallCooldownSeconds: 90)
        _ = (detector, customCooldownDetector)

        let tempRoot = makeTempDirectory(prefix: "calilock-public-init")
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let installer: any LaunchAgentInstalling = LaunchAgentInstaller(
            label: "com.saint.calilock",
            launchAgentsDirectory: tempRoot
        )
        #expect(installer.label == "com.saint.calilock")
        #expect(installer.plistURL == tempRoot.appendingPathComponent("com.saint.calilock.plist"))
    }
}
