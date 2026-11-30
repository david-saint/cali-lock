import SwiftUI
#if canImport(CaliLockWatchKit)
import CaliLockWatchKit
#endif

@main
struct CaliLockWatchApp: App {
    @State private var viewModel = WatchSessionViewModel()

    var body: some Scene {
        WindowGroup {
            WatchWorkoutView(viewModel: viewModel)
                #if DEBUG
                .task { viewModel.applyDebugLaunchOptions() }
                #endif
        }
    }
}
