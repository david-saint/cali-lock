import SwiftUI
import UIKit
#if canImport(CaliLockiOSKit)
import CaliLockiOSKit
#endif

@main
struct CaliLockiOSApp: App {
    @UIApplicationDelegateAdaptor(CaliLockAppDelegate.self) private var delegate
    @State private var model: CaliLockAppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let appModel = CaliLockAppDelegate.sharedModel ?? CaliLockAppModel()
        CaliLockAppDelegate.sharedModel = appModel
        _model = State(initialValue: appModel)
    }

    var body: some Scene {
        WindowGroup {
            CaliLockRootView(model: model)
                .task {
                    model.start()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.didBecomeActive() }
                }
        }
    }
}

/// Registers for CloudKit's silent pushes and forwards them to the unlock sync, even when iOS wakes
/// a terminated process in the background before any SwiftUI scene runs `.task`.
final class CaliLockAppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var sharedModel: CaliLockAppModel?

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
        let model = await MainActor.run { () -> CaliLockAppModel in
            if let existing = Self.sharedModel { return existing }
            let created = CaliLockAppModel()
            Self.sharedModel = created
            return created
        }
        await model.handleRemoteNotification()
        return .newData
    }
}
