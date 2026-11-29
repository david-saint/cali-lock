import CaliLockCore
import CaliLockMacKit
import SwiftUI

/// Scaffold stub for Wave 2 `ui` worker.
/// Native macOS menu-bar entry point wiring `CaliLockCore` engines and `CaliLockMacKit` services.
@main
struct CaliLockMacApp: App {
    private let settingsStore = CaliLockSettingsStore(
        fileURL: CaliLockSettingsStore.defaultApplicationSupportURL()
    )
    private let progressionEngine = ProgressionEngine()
    private let lockPolicyEngine = LockPolicyEngine()
    private let kioskController = KioskLockController()
    private let activeCallDetector = ActiveCallDetector()
    private let launchAgentInstaller = LaunchAgentInstaller()
    private let visionPipeline = VisionPosePipeline()
    private let watchReceiver = WatchLANReceiver()
    private let audioCoach = AudioCoach()

    var body: some Scene {
        MenuBarExtra("CaliLock", systemImage: "figure.strengthtraining.traditional") {
            let profile = settingsStore.loadProfile()
            let catalogCount = (try? CalisthenicsCatalog.loadBundled().exercises.count) ?? 0

            VStack(alignment: .leading, spacing: 8) {
                Text("CaliLock · Stage \(profile.currentStage.rawValue): \(profile.currentStage.displayName)")
                    .font(.headline)
                Text("Catalog loaded: \(catalogCount) exercises")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                Button("Quit CaliLock") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
    }
}
