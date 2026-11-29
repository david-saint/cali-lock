import CaliLockCore
import SwiftUI

/// Scaffold stub for Wave 2 `ui` worker.
/// Calm full-screen workout view displaying live camera preview, subtle skeletal angle-arc overlay,
/// Apple Watch BPM badge, Active Recovery swap, and emergency escape progress.
public struct LockOverlayView: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 16) {
            Text("CaliLock")
                .font(.largeTitle.weight(.semibold))
            Text("Your movement reset is ready.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
