import AppKit
import Foundation
import os
import SwiftUI

// MARK: - Modifier Flags & Escape Hold Tracker

/// Sendable representation of keyboard modifier flags used by `EmergencyEscapeHoldTracker`.
public struct EscapeModifierFlags: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let control = EscapeModifierFlags(rawValue: 1 << 0)
    public static let option = EscapeModifierFlags(rawValue: 1 << 1)
    public static let command = EscapeModifierFlags(rawValue: 1 << 2)
    public static let shift = EscapeModifierFlags(rawValue: 1 << 3)
    public static let capsLock = EscapeModifierFlags(rawValue: 1 << 4)
    public static let function = EscapeModifierFlags(rawValue: 1 << 5)

    /// Required modifiers for the emergency escape chord (`Ctrl+Opt+Cmd`).
    public static let requiredEscapeModifiers: EscapeModifierFlags = [.control, .option, .command]

    /// Converts AppKit `NSEvent.ModifierFlags` into a sendable `EscapeModifierFlags` value.
    public init(nsEventFlags: NSEvent.ModifierFlags) {
        var flags: EscapeModifierFlags = []
        if nsEventFlags.contains(.control) { flags.insert(.control) }
        if nsEventFlags.contains(.option) { flags.insert(.option) }
        if nsEventFlags.contains(.command) { flags.insert(.command) }
        if nsEventFlags.contains(.shift) { flags.insert(.shift) }
        if nsEventFlags.contains(.capsLock) { flags.insert(.capsLock) }
        if nsEventFlags.contains(.function) { flags.insert(.function) }
        self = flags
    }
}

/// Pure, deterministic state machine tracking a continuous monotonic hold of
/// `Control + Option + Command + Escape` (`keyCode == 53`) for `15.0` seconds.
/// Releasing any required modifier or `Escape` resets immediately to `.idle`.
public struct EmergencyEscapeHoldTracker: Sendable, Equatable {
    /// macOS hardware virtual key code for the Escape key (`kVK_Escape`).
    public static let escapeKeyCode: UInt16 = 53
    /// Default required continuous hold duration in seconds.
    public static let defaultRequiredHoldSeconds: TimeInterval = 15.0

    public let requiredHoldDuration: TimeInterval
    public private(set) var isEscapeKeyDown: Bool = false
    public private(set) var currentModifiers: EscapeModifierFlags = []
    public private(set) var holdStartTimestamp: TimeInterval?
    public private(set) var progress: EmergencyEscapeProgress

    public var isHolding: Bool {
        progress.isHolding
    }

    public init(requiredHoldDuration: TimeInterval = EmergencyEscapeHoldTracker.defaultRequiredHoldSeconds) {
        let clamped = max(0.1, requiredHoldDuration)
        self.requiredHoldDuration = clamped
        self.progress = EmergencyEscapeProgress(
            isHolding: false,
            elapsedSeconds: 0,
            requiredSeconds: clamped,
            triggered: false
        )
    }

    /// Processes a `.keyDown` event at monotonic timestamp `timestamp` (seconds).
    /// Key-repeat `.keyDown` events while holding preserve `holdStartTimestamp` and advance elapsed progress.
    @discardableResult
    public mutating func handleKeyDown(
        keyCode: UInt16,
        modifiers: EscapeModifierFlags,
        isRepeat: Bool = false,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        _ = isRepeat
        currentModifiers = modifiers

        if keyCode == Self.escapeKeyCode {
            isEscapeKeyDown = true
            guard hasRequiredModifiers(modifiers) else {
                resetHoldState()
                return progress
            }

            if holdStartTimestamp == nil {
                holdStartTimestamp = timestamp
                progress = EmergencyEscapeProgress(
                    isHolding: true,
                    elapsedSeconds: 0,
                    requiredSeconds: requiredHoldDuration,
                    triggered: false
                )
                return progress
            }

            return evaluateHold(at: timestamp)
        }

        if !hasRequiredModifiers(modifiers) {
            resetHoldState()
        }
        return progress
    }

    /// Convenience overload accepting `NSEvent.ModifierFlags`.
    @discardableResult
    public mutating func handleKeyDown(
        keyCode: UInt16,
        nsModifiers: NSEvent.ModifierFlags,
        isRepeat: Bool = false,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        handleKeyDown(
            keyCode: keyCode,
            modifiers: EscapeModifierFlags(nsEventFlags: nsModifiers),
            isRepeat: isRepeat,
            at: timestamp
        )
    }

    /// Processes a `.keyUp` event at monotonic timestamp `timestamp` (seconds).
    @discardableResult
    public mutating func handleKeyUp(
        keyCode: UInt16,
        modifiers: EscapeModifierFlags,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        currentModifiers = modifiers

        if keyCode == Self.escapeKeyCode {
            isEscapeKeyDown = false
            resetHoldState()
            return progress
        }

        if !hasRequiredModifiers(modifiers) {
            resetHoldState()
            return progress
        }

        if holdStartTimestamp != nil {
            return evaluateHold(at: timestamp)
        }
        return progress
    }

    /// Convenience overload accepting `NSEvent.ModifierFlags`.
    @discardableResult
    public mutating func handleKeyUp(
        keyCode: UInt16,
        nsModifiers: NSEvent.ModifierFlags,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        handleKeyUp(
            keyCode: keyCode,
            modifiers: EscapeModifierFlags(nsEventFlags: nsModifiers),
            at: timestamp
        )
    }

    /// Processes a `.flagsChanged` event at monotonic timestamp `timestamp` (seconds).
    /// Releasing any of Control, Option, or Command resets immediately to `.idle`.
    @discardableResult
    public mutating func handleFlagsChanged(
        modifiers: EscapeModifierFlags,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        currentModifiers = modifiers

        guard hasRequiredModifiers(modifiers) else {
            resetHoldState()
            return progress
        }

        guard isEscapeKeyDown else {
            return progress
        }

        if holdStartTimestamp == nil {
            holdStartTimestamp = timestamp
            progress = EmergencyEscapeProgress(
                isHolding: true,
                elapsedSeconds: 0,
                requiredSeconds: requiredHoldDuration,
                triggered: false
            )
            return progress
        }

        return evaluateHold(at: timestamp)
    }

    /// Convenience overload accepting `NSEvent.ModifierFlags`.
    @discardableResult
    public mutating func handleFlagsChanged(
        nsModifiers: NSEvent.ModifierFlags,
        at timestamp: TimeInterval
    ) -> EmergencyEscapeProgress {
        handleFlagsChanged(
            modifiers: EscapeModifierFlags(nsEventFlags: nsModifiers),
            at: timestamp
        )
    }

    /// Advances the continuous hold timer at monotonic timestamp `timestamp` (seconds).
    @discardableResult
    public mutating func tick(at timestamp: TimeInterval) -> EmergencyEscapeProgress {
        guard isEscapeKeyDown, hasRequiredModifiers(currentModifiers), holdStartTimestamp != nil else {
            if progress.isHolding || progress.elapsedSeconds > 0 {
                resetHoldState()
            }
            return progress
        }
        return evaluateHold(at: timestamp)
    }

    /// Resets all tracked key state and progress back to idle.
    public mutating func reset() {
        isEscapeKeyDown = false
        currentModifiers = []
        resetHoldState()
    }

    private func hasRequiredModifiers(_ modifiers: EscapeModifierFlags) -> Bool {
        modifiers.contains(.requiredEscapeModifiers)
    }

    private mutating func resetHoldState() {
        holdStartTimestamp = nil
        progress = idleProgress
    }

    private var idleProgress: EmergencyEscapeProgress {
        EmergencyEscapeProgress(
            isHolding: false,
            elapsedSeconds: 0,
            requiredSeconds: requiredHoldDuration,
            triggered: false
        )
    }

    private mutating func evaluateHold(at timestamp: TimeInterval) -> EmergencyEscapeProgress {
        guard let start = holdStartTimestamp else {
            resetHoldState()
            return progress
        }

        let elapsed = max(0, timestamp - start)
        if elapsed >= requiredHoldDuration {
            progress = EmergencyEscapeProgress(
                isHolding: true,
                elapsedSeconds: requiredHoldDuration,
                requiredSeconds: requiredHoldDuration,
                triggered: true
            )
        } else {
            progress = EmergencyEscapeProgress(
                isHolding: true,
                elapsedSeconds: elapsed,
                requiredSeconds: requiredHoldDuration,
                triggered: false
            )
        }
        return progress
    }
}

// MARK: - Kiosk Overlay Window

/// Borderless `.screenSaver`-level overlay window capable of becoming key and main
/// across all macOS Spaces and full-screen auxiliaries.
@MainActor
public final class KioskOverlayWindow: NSWindow {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public static let kioskCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle
    ]

    public init(for screen: NSScreen, rootView: AnyView) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        configureKioskAttributes(for: screen, rootView: rootView)
    }

    public func configureKioskAttributes(for screen: NSScreen, rootView: AnyView) {
        level = .screenSaver
        collectionBehavior = Self.kioskCollectionBehavior
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = false
        isMovable = false
        isMovableByWindowBackground = false
        // Studio Black: pure-black ground behind the hosted SwiftUI content, and a fixed dark appearance so
        // system controls inside the lock never follow the system appearance.
        backgroundColor = DirectionCTheme.groundNSColor
        appearance = NSAppearance(named: .darkAqua)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: screen.frame.size)
        hostingView.autoresizingMask = [.width, .height]
        contentView = hostingView

        setFrame(screen.frame, display: true)
    }
}

// MARK: - Internal Platform Abstraction (for deterministic tests + live AppKit)

/// Handle representing a mounted overlay window (backed by `KioskOverlayWindow` in production).
@MainActor
internal protocol KioskOverlayWindowHandle: AnyObject {
    var isPrimary: Bool { get }
    func present()
    /// Orders the window front (and key when primary) synchronously; when `animated`, fades it in.
    func present(animated: Bool)
    func reassertOrdering()
    func closeAndOrderOut()
    /// Removes the window; when `animated`, it turns click-through at once, fades out, then closes.
    func closeAndOrderOut(animated: Bool)
}

extension KioskOverlayWindowHandle {
    func present(animated: Bool) {
        present()
    }

    func closeAndOrderOut(animated: Bool) {
        closeAndOrderOut()
    }
}

@MainActor
private final class LiveKioskOverlayWindowHandle: KioskOverlayWindowHandle {
    let isPrimary: Bool
    private let window: KioskOverlayWindow
    private let targetFrame: NSRect

    init(screen: NSScreen, isPrimary: Bool, rootView: AnyView) {
        self.isPrimary = isPrimary
        self.targetFrame = screen.frame
        self.window = KioskOverlayWindow(for: screen, rootView: rootView)
    }

    func present() {
        window.level = .screenSaver
        window.setFrame(targetFrame, display: true)
        if isPrimary {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    func present(animated: Bool) {
        guard animated else {
            window.alphaValue = 1
            present()
            return
        }
        // Capture input before the kiosk window is visible: the window takes mouse events, is ordered front and
        // (on the primary display) becomes key synchronously; only its alpha animates.
        window.ignoresMouseEvents = false
        window.alphaValue = 0.01
        present()
        let fadingWindow = window
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DirectionCTheme.Motion.windowFadeInSeconds
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            fadingWindow.animator().alphaValue = 1
        }
    }

    func reassertOrdering() {
        window.level = .screenSaver
        window.collectionBehavior = KioskOverlayWindow.kioskCollectionBehavior
        window.setFrame(targetFrame, display: false)
        if isPrimary {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    func closeAndOrderOut() {
        window.orderOut(nil)
        window.close()
    }

    func closeAndOrderOut(animated: Bool) {
        guard animated else {
            closeAndOrderOut()
            return
        }
        // Click-through at once so the desktop is usable while the kiosk window fades.
        window.ignoresMouseEvents = true
        // The completion keeps this handle alive through the fade; a lock that starts sooner closes it first.
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DirectionCTheme.Motion.windowFadeOutSeconds
            context.timingFunction = CAMediaTimingFunction(name: .default)
            self.window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                self.closeAndOrderOut()
            }
        })
    }
}

private struct WeakOverlayWindow {
    weak var window: (any KioskOverlayWindowHandle)?
}

internal enum KioskKeyEventKind: Sendable, Equatable {
    case keyDown(keyCode: UInt16, modifiers: EscapeModifierFlags, isRepeat: Bool)
    case keyUp(keyCode: UInt16, modifiers: EscapeModifierFlags)
    case flagsChanged(modifiers: EscapeModifierFlags)
}

internal enum KioskLifecycleEvent: Sendable, Equatable {
    case screenParametersChanged
    case appDidBecomeActive
    case appDidResignActive
    case workspaceDidWake
    case appWillTerminate
}

/// Internal environment bridging AppKit APIs so `KioskLockController` uses real AppKit in production
/// while permitting deterministic unit testing without WindowServer dependencies.
@MainActor
internal struct KioskPlatformEnvironment {
    var makeOverlayWindows: (@MainActor (@escaping @MainActor (NSScreen, Bool) -> AnyView) -> [any KioskOverlayWindowHandle])
    var setPresentationOptions: (@MainActor @Sendable (NSApplication.PresentationOptions) -> Void)
    var activateApp: (@MainActor () -> Void)
    var installKeyMonitors: (@MainActor (@escaping @MainActor @Sendable (KioskKeyEventKind) -> Bool) -> (@MainActor () -> Void))
    var installLifecycleObservers: (@MainActor (@escaping @MainActor @Sendable (KioskLifecycleEvent) -> Void) -> (@MainActor () -> Void))
    var scheduleTickTimer: (@MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> (@MainActor () -> Void))
    var monotonicNow: (@MainActor () -> TimeInterval)
    var liveModifierFlags: (@MainActor () -> EscapeModifierFlags?)

    static func live() -> KioskPlatformEnvironment {
        KioskPlatformEnvironment(
            makeOverlayWindows: { contentBuilder in
                let screens = NSScreen.screens
                return screens.enumerated().map { index, screen in
                    let isPrimary = (index == 0)
                    let rootView = contentBuilder(screen, isPrimary)
                    return LiveKioskOverlayWindowHandle(screen: screen, isPrimary: isPrimary, rootView: rootView)
                }
            },
            setPresentationOptions: { options in
                NSApplication.shared.presentationOptions = options
            },
            activateApp: {
                NSApplication.shared.activate()
            },
            installKeyMonitors: { handler in
                let eventMask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]

                let localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { event in
                    guard let mapped = Self.mapNSEvent(event) else {
                        return event
                    }
                    let shouldSwallow = MainActor.assumeIsolated {
                        handler(mapped)
                    }
                    return shouldSwallow ? nil : event
                }

                let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { event in
                    guard let mapped = Self.mapNSEvent(event) else {
                        return
                    }
                    Task { @MainActor in
                        _ = handler(mapped)
                    }
                }

                return {
                    if let localMonitor {
                        NSEvent.removeMonitor(localMonitor)
                    }
                    if let globalMonitor {
                        NSEvent.removeMonitor(globalMonitor)
                    }
                }
            },
            installLifecycleObservers: { handler in
                let defaultCenter = NotificationCenter.default
                let workspaceCenter = NSWorkspace.shared.notificationCenter

                var defaultTokens: [NSObjectProtocol] = []
                var workspaceTokens: [NSObjectProtocol] = []

                defaultTokens.append(
                    defaultCenter.addObserver(
                        forName: NSApplication.didChangeScreenParametersNotification,
                        object: nil,
                        queue: .main
                    ) { _ in
                        Task { @MainActor in
                            handler(.screenParametersChanged)
                        }
                    }
                )

                defaultTokens.append(
                    defaultCenter.addObserver(
                        forName: NSApplication.didBecomeActiveNotification,
                        object: nil,
                        queue: .main
                    ) { _ in
                        Task { @MainActor in
                            handler(.appDidBecomeActive)
                        }
                    }
                )

                defaultTokens.append(
                    defaultCenter.addObserver(
                        forName: NSApplication.didResignActiveNotification,
                        object: nil,
                        queue: .main
                    ) { _ in
                        Task { @MainActor in
                            handler(.appDidResignActive)
                        }
                    }
                )

                // Use `queue: nil` so willTerminate tears down PresentationOptions synchronously
                // on the posting main thread BEFORE NSApplication.terminate exits the process.
                defaultTokens.append(
                    defaultCenter.addObserver(
                        forName: NSApplication.willTerminateNotification,
                        object: nil,
                        queue: nil
                    ) { _ in
                        if Thread.isMainThread {
                            MainActor.assumeIsolated {
                                handler(.appWillTerminate)
                            }
                        } else {
                            DispatchQueue.main.sync {
                                MainActor.assumeIsolated {
                                    handler(.appWillTerminate)
                                }
                            }
                        }
                    }
                )

                let wakeNotifications: [Notification.Name] = [
                    NSWorkspace.didWakeNotification,
                    NSWorkspace.screensDidWakeNotification,
                    NSWorkspace.sessionDidBecomeActiveNotification
                ]
                for name in wakeNotifications {
                    workspaceTokens.append(
                        workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                            Task { @MainActor in
                                handler(.workspaceDidWake)
                            }
                        }
                    )
                }

                return {
                    for token in defaultTokens {
                        defaultCenter.removeObserver(token)
                    }
                    for token in workspaceTokens {
                        workspaceCenter.removeObserver(token)
                    }
                }
            },
            scheduleTickTimer: { interval, onTick in
                let timer = Timer(timeInterval: interval, repeats: true) { _ in
                    Task { @MainActor in
                        onTick()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                return {
                    timer.invalidate()
                }
            },
            monotonicNow: {
                ProcessInfo.processInfo.systemUptime
            },
            liveModifierFlags: {
                EscapeModifierFlags(nsEventFlags: NSEvent.modifierFlags)
            }
        )
    }

    private static func mapNSEvent(_ event: NSEvent) -> KioskKeyEventKind? {
        let modifiers = EscapeModifierFlags(nsEventFlags: event.modifierFlags)
        switch event.type {
        case .keyDown:
            return .keyDown(keyCode: event.keyCode, modifiers: modifiers, isRepeat: event.isARepeat)
        case .keyUp:
            return .keyUp(keyCode: event.keyCode, modifiers: modifiers)
        case .flagsChanged:
            return .flagsChanged(modifiers: modifiers)
        default:
            return nil
        }
    }
}

/// Thread-safe fail-safe teardown container so `deinit` (which is `nonisolated` in Swift 6)
/// can always restore `NSApplication.PresentationOptions = []` and tear down resources
/// if a locked `KioskLockController` is ever deallocated without an explicit `unlock()`.
private final class KioskFailSafeTeardown: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<(@MainActor () -> Void)?>(initialState: nil)

    func arm(_ teardown: @escaping @MainActor () -> Void) {
        lock.withLock { slot in
            slot = teardown
        }
    }

    func disarm() {
        lock.withLock { slot in
            slot = nil
        }
    }

    func executeIfArmed() {
        let teardown = lock.withLock { slot -> (@MainActor () -> Void)? in
            let current = slot
            slot = nil
            return current
        }
        guard let teardown else { return }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                teardown()
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    teardown()
                }
            }
        }
    }
}

// MARK: - KioskLockController

/// Manages full-display `.screenSaver` kiosk overlays across every connected `NSScreen`,
/// `NSApplication.PresentationOptions`, and the dual emergency escape valves
/// (15-second `Ctrl+Opt+Cmd+Esc` continuous hold + 32-character recovery phrase).
@MainActor
public final class KioskLockController: KioskLockControlling {
    public static let kioskPresentationOptions: NSApplication.PresentationOptions = [
        .hideDock,
        .hideMenuBar,
        .disableProcessSwitching,
        .disableForceQuit,
        .disableSessionTermination,
        .disableHideApplication
    ]

    public static let emergencyHoldEscapeReason = "15s Ctrl+Opt+Cmd+Esc hold"
    /// `overrideReason` logged when the recovery phrase ends a lock.
    public static let recoveryPhraseEscapeReason = "32-character recovery phrase"
    /// What older builds logged for a recovery-phrase unlock; saved history still holds it, so history display
    /// must keep recognising it. Never logged now.
    public static let legacyRecoveryPhraseEscapeReason = "recovery_phrase"
    public static let escapeTickIntervalSeconds: TimeInterval = 0.1

    public private(set) var isLocked: Bool = false
    public private(set) var escapeProgress: EmergencyEscapeProgress = .idle
    public var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)?
    public var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)?
    /// Invoked on a plain Escape keyDown (none of Ctrl/Opt/Cmd held, not a key repeat) while locked. Returns `true`
    /// when it used the key (skipping the victory celebration); the event is then swallowed, otherwise it passes
    /// through. The callback runs as the last action of the key handler, so it may call `unlock(animated:)`
    /// re-entrantly.
    public var onPlainEscapeKeyDown: (@MainActor @Sendable () -> Bool)?

    private let environment: KioskPlatformEnvironment
    private var escapeTracker: EmergencyEscapeHoldTracker
    private var activeContentBuilder: (@MainActor (NSScreen, Bool) -> AnyView)?
    private var overlayWindows: [any KioskOverlayWindowHandle] = []
    /// Windows still fading out after an animated unlock (weak: each lives only until its fade ends).
    private var fadingWindows: [WeakOverlayWindow] = []
    private var removeKeyMonitors: (@MainActor () -> Void)?
    private var removeLifecycleObservers: (@MainActor () -> Void)?
    private var stopTickTimer: (@MainActor () -> Void)?
    private let failSafeTeardown = KioskFailSafeTeardown()

    public convenience init() {
        self.init(
            environment: .live(),
            requiredEscapeHoldSeconds: EmergencyEscapeHoldTracker.defaultRequiredHoldSeconds
        )
    }

    internal init(
        environment: KioskPlatformEnvironment,
        requiredEscapeHoldSeconds: TimeInterval = EmergencyEscapeHoldTracker.defaultRequiredHoldSeconds
    ) {
        self.environment = environment
        self.escapeTracker = EmergencyEscapeHoldTracker(requiredHoldDuration: requiredEscapeHoldSeconds)
        self.escapeProgress = self.escapeTracker.progress
    }

    deinit {
        failSafeTeardown.executeIfArmed()
    }

    public func lock(contentBuilder: @escaping @MainActor (NSScreen, Bool) -> AnyView) {
        // A lock that starts during the unlock fade closes the old kiosk window at once: the old window hosts the same
        // live lock view, which must never show the new session while it fades.
        for faded in fadingWindows {
            faded.window?.closeAndOrderOut()
        }
        fadingWindows = []
        activeContentBuilder = contentBuilder
        isLocked = true

        escapeTracker.reset()
        stopEscapeTickTimer()
        publishEscapeProgressIfChanged(escapeTracker.progress)

        installObserversIfNeeded()
        installKeyMonitorsIfNeeded()
        rebuildOverlayWindows(animated: true)
        applyKioskPresentationAndOrdering()
        refreshFailSafeTeardown()
    }

    /// Instant unlock (emergency escape, recovery phrase, termination, snooze). Same as `unlock(animated: false)`.
    public func unlock() {
        unlock(animated: false)
    }

    /// Unlocks. Presentation options, key monitors, observers and the escape timer are always released
    /// synchronously; only the overlay windows fade out (click-through at once) when `animated`.
    public func unlock(animated: Bool) {
        failSafeTeardown.disarm()

        let wasLocked = isLocked
        isLocked = false
        activeContentBuilder = nil

        stopEscapeTickTimer()
        uninstallKeyMonitors()
        uninstallLifecycleObservers()

        // Always restore empty PresentationOptions (before any window fade) so the user can never be stranded.
        environment.setPresentationOptions([])
        teardownOverlayWindows(animated: animated)

        escapeTracker.reset()
        let resetProgress = EmergencyEscapeProgress(
            isHolding: false,
            elapsedSeconds: 0,
            requiredSeconds: escapeTracker.requiredHoldDuration,
            triggered: false
        )
        if wasLocked || escapeProgress != resetProgress {
            escapeProgress = resetProgress
            onEscapeProgressChanged?(resetProgress)
        }
    }

    public func reassertKioskOptions() {
        guard isLocked else { return }
        applyKioskPresentationAndOrdering()
    }

    @discardableResult
    public func submitRecoveryPhrase(_ candidate: String, expectedPhrase: String) -> Bool {
        guard CaliLockSettingsStore.validateRecoveryPhrase(candidate, against: expectedPhrase) else {
            return false
        }
        // Fail-safe ordering: unlock & restore PresentationOptions FIRST, then notify callback.
        let triggerCallback = onEmergencyEscapeTriggered
        unlock()
        triggerCallback?(Self.recoveryPhraseEscapeReason)
        return true
    }

    // MARK: - Internal Test & Live Event Hooks

    @discardableResult
    internal func handleKeyEvent(_ event: KioskKeyEventKind) -> Bool {
        guard isLocked else { return false }

        let now = environment.monotonicNow()
        let updated: EmergencyEscapeProgress
        var shouldSwallowEvent = false
        var isPlainEscapeKeyDown = false

        switch event {
        case .keyDown(let keyCode, let modifiers, let isRepeat):
            updated = escapeTracker.handleKeyDown(
                keyCode: keyCode,
                modifiers: modifiers,
                isRepeat: isRepeat,
                at: now
            )
            // Swallow Escape keyDown while all 3 emergency modifiers are held to avoid system beeps.
            if keyCode == EmergencyEscapeHoldTracker.escapeKeyCode,
               modifiers.contains(.requiredEscapeModifiers) {
                shouldSwallowEvent = true
            }
            // Plain Escape (none of Ctrl/Opt/Cmd, not a repeat) is reported to `onPlainEscapeKeyDown`; swallowed only if used.
            if keyCode == EmergencyEscapeHoldTracker.escapeKeyCode,
               !isRepeat,
               modifiers.isDisjoint(with: .requiredEscapeModifiers) {
                isPlainEscapeKeyDown = true
            }

        case .keyUp(let keyCode, let modifiers):
            updated = escapeTracker.handleKeyUp(keyCode: keyCode, modifiers: modifiers, at: now)

        case .flagsChanged(let modifiers):
            updated = escapeTracker.handleFlagsChanged(modifiers: modifiers, at: now)
        }

        processUpdatedEscapeProgress(updated)
        if isPlainEscapeKeyDown, isLocked, let plainEscapeCallback = onPlainEscapeKeyDown {
            // Last action: the callback may unlock re-entrantly, so nothing touches state afterwards.
            // A used Esc is swallowed so AppKit never reaches noResponder(for:) and its NSBeep.
            let consumed = plainEscapeCallback()
            return shouldSwallowEvent || consumed
        }
        return shouldSwallowEvent
    }

    internal func handleEscapeTimerTick() {
        guard isLocked else {
            stopEscapeTickTimer()
            return
        }

        let now = environment.monotonicNow()
        // Cross-check live OS modifier flags when available to catch any dropped flagsChanged event.
        if let liveModifiers = environment.liveModifierFlags(),
           !liveModifiers.contains(.requiredEscapeModifiers) {
            let reset = escapeTracker.handleFlagsChanged(modifiers: liveModifiers, at: now)
            processUpdatedEscapeProgress(reset)
            return
        }

        let updated = escapeTracker.tick(at: now)
        processUpdatedEscapeProgress(updated)
    }

    internal func handleLifecycleEvent(_ event: KioskLifecycleEvent) {
        switch event {
        case .screenParametersChanged:
            guard isLocked else { return }
            rebuildOverlayWindows(animated: false)
            applyKioskPresentationAndOrdering()
            refreshFailSafeTeardown()

        case .appDidBecomeActive, .appDidResignActive, .workspaceDidWake:
            reassertKioskOptions()

        case .appWillTerminate:
            unlock()
        }
    }

    // MARK: - Private Helpers

    private func processUpdatedEscapeProgress(_ updated: EmergencyEscapeProgress) {
        if updated.triggered {
            stopEscapeTickTimer()
            publishEscapeProgressIfChanged(updated)
            let triggerCallback = onEmergencyEscapeTriggered
            // Fail-safe ordering: unlock & restore PresentationOptions FIRST, then notify callback.
            unlock()
            triggerCallback?(Self.emergencyHoldEscapeReason)
            return
        }

        if updated.isHolding {
            startEscapeTickTimerIfNeeded()
        } else {
            stopEscapeTickTimer()
        }

        publishEscapeProgressIfChanged(updated)
    }

    private func publishEscapeProgressIfChanged(_ progress: EmergencyEscapeProgress) {
        guard escapeProgress != progress else { return }
        escapeProgress = progress
        onEscapeProgressChanged?(progress)
    }

    /// Replaces the overlay windows. Any previous windows close instantly; the new ones fade in when `animated`
    /// (lock engaging) and appear at once otherwise (display configuration changes while locked).
    private func rebuildOverlayWindows(animated: Bool) {
        teardownOverlayWindows(animated: false)
        guard let builder = activeContentBuilder else { return }
        let windows = environment.makeOverlayWindows(builder)
        overlayWindows = windows
        // Present secondary displays first so the primary display window finishes key & front-most.
        for window in windows where !window.isPrimary {
            window.present(animated: animated)
        }
        for window in windows where window.isPrimary {
            window.present(animated: animated)
        }
    }

    private func teardownOverlayWindows(animated: Bool) {
        let windows = overlayWindows
        overlayWindows.removeAll()
        if animated {
            fadingWindows = windows.map(WeakOverlayWindow.init)
        }
        for window in windows {
            window.closeAndOrderOut(animated: animated)
        }
    }

    private func applyKioskPresentationAndOrdering() {
        environment.setPresentationOptions(Self.kioskPresentationOptions)
        environment.activateApp()
        for window in overlayWindows where !window.isPrimary {
            window.reassertOrdering()
        }
        for window in overlayWindows where window.isPrimary {
            window.reassertOrdering()
        }
    }

    private func installKeyMonitorsIfNeeded() {
        guard removeKeyMonitors == nil else { return }
        removeKeyMonitors = environment.installKeyMonitors { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }
        refreshFailSafeTeardown()
    }

    private func uninstallKeyMonitors() {
        let remover = removeKeyMonitors
        removeKeyMonitors = nil
        remover?()
    }

    private func installObserversIfNeeded() {
        guard removeLifecycleObservers == nil else { return }
        removeLifecycleObservers = environment.installLifecycleObservers { [weak self] event in
            self?.handleLifecycleEvent(event)
        }
        refreshFailSafeTeardown()
    }

    private func uninstallLifecycleObservers() {
        let remover = removeLifecycleObservers
        removeLifecycleObservers = nil
        remover?()
    }

    private func startEscapeTickTimerIfNeeded() {
        guard stopTickTimer == nil else { return }
        stopTickTimer = environment.scheduleTickTimer(Self.escapeTickIntervalSeconds) { [weak self] in
            self?.handleEscapeTimerTick()
        }
        refreshFailSafeTeardown()
    }

    private func stopEscapeTickTimer() {
        let stopper = stopTickTimer
        stopTickTimer = nil
        stopper?()
        if isLocked {
            refreshFailSafeTeardown()
        }
    }

    private func refreshFailSafeTeardown() {
        guard isLocked else {
            failSafeTeardown.disarm()
            return
        }

        let windows = overlayWindows
        let keyMonitorRemover = removeKeyMonitors
        let observerRemover = removeLifecycleObservers
        let timerStopper = stopTickTimer
        let resetPresentationOptions = environment.setPresentationOptions

        failSafeTeardown.arm {
            timerStopper?()
            keyMonitorRemover?()
            observerRemover?()
            for window in windows {
                window.closeAndOrderOut()
            }
            resetPresentationOptions([])
        }
    }
}
