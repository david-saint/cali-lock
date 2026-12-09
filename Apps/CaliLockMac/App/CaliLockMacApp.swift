import AppKit
import CaliLockCore
import CaliLockMacKit
import SwiftUI

/// Hard safety backstop ensuring kiosk lock windows, `PresentationOptions`,
/// camera capture, Bonjour discovery, and audio coaching always tear down cleanly on exit,
/// plus CloudKit silent-push forwarding for cross-device unlock sync.
@MainActor
final class CaliLockAppDelegate: NSObject, NSApplicationDelegate {
    static var sharedCoordinator: AppSessionCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if canImport(CloudKit)
        if CloudKitUnlockSync.hasCloudKitEntitlement() {
            NSApplication.shared.registerForRemoteNotifications()
        }
        #endif
        Self.sharedCoordinator?.handleApplicationDidBecomeActive()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Self.sharedCoordinator?.handleApplicationDidBecomeActive()
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        Task {
            await Self.sharedCoordinator?.handleRemoteNotification()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.sharedCoordinator?.shutdownForTermination()
    }
}

/// Native macOS menu-bar application entry point for CaliLock.
@main
struct CaliLockMacApp: App {
    @NSApplicationDelegateAdaptor(CaliLockAppDelegate.self) private var appDelegate
    @State private var coordinator: AppSessionCoordinator

    init() {
        // Before any scheduler starts: two live copies would each fire their own lock session.
        Self.enforceSingleInstance()
        let sessionCoordinator = AppSessionCoordinator()
        _coordinator = State(initialValue: sessionCoordinator)
        CaliLockAppDelegate.sharedCoordinator = sessionCoordinator
    }

    private static func enforceSingleInstance() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.saint.calilock"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ownPID }

        switch SingleInstancePolicy.decide(
            isLaunchAgentProcess: SingleInstancePolicy.isLaunchAgentProcess(),
            otherInstancePIDs: others.map(\.processIdentifier)
        ) {
        case .exitAsDuplicate:
            exit(0)
        case .run(let pids) where !pids.isEmpty:
            let doomed = others.filter { pids.contains($0.processIdentifier) }
            doomed.forEach { _ = $0.terminate() }
            // Wait for a clean quit so the old copy's final state save lands before we load state.
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, doomed.contains(where: { kill($0.processIdentifier, 0) == 0 }) {
                usleep(100_000)
            }
            doomed.filter { kill($0.processIdentifier, 0) == 0 }.forEach { _ = $0.forceTerminate() }
        case .run:
            break
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(coordinator: coordinator)
        } label: {
            // Only the label view observes the 1 Hz heartbeat, so this scene body never re-evaluates per tick.
            MenuBarStatusLabel(coordinator: coordinator)
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView(coordinator: coordinator)
        }
    }
}
