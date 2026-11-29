import AppKit
import CaliLockCore
import CaliLockMacKit
import SwiftUI

/// Hard safety backstop ensuring kiosk lock windows, `PresentationOptions`,
/// camera capture, Bonjour discovery, and audio coaching always tear down cleanly on exit.
@MainActor
final class CaliLockAppDelegate: NSObject, NSApplicationDelegate {
    static var sharedCoordinator: AppSessionCoordinator?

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
            HStack(spacing: 4) {
                Image(systemName: coordinator.menuBarIconName)
                if !coordinator.menuBarCompactLabel.isEmpty {
                    Text(coordinator.menuBarCompactLabel)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView(coordinator: coordinator)
        }
    }
}
