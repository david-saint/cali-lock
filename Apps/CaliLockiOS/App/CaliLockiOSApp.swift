import SwiftUI
import UIKit
#if canImport(CaliLockiOSKit)
import CaliLockiOSKit
#endif

@main
struct CaliLockiOSApp: App {
    @UIApplicationDelegateAdaptor(CaliLockAppDelegate.self) private var delegate
    @State private var model = CaliLockAppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            CaliLockRootView(model: model)
                .task {
                    delegate.model = model
                    model.start()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.didBecomeActive() }
                }
        }
    }
}

/// Registers for CloudKit's silent pushes and forwards them to the unlock sync.
final class CaliLockAppDelegate: NSObject, UIApplicationDelegate {
    @MainActor weak var model: CaliLockAppModel?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard let model = await MainActor.run(body: { self.model }) else { return .noData }
        await model.handleRemoteNotification()
        return .newData
    }
}
