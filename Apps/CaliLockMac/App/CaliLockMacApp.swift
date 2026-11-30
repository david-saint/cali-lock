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
        let sessionCoordinator = AppSessionCoordinator()
        _coordinator = State(initialValue: sessionCoordinator)
        CaliLockAppDelegate.sharedCoordinator = sessionCoordinator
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
