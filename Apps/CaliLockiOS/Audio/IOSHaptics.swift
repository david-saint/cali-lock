import Foundation
#if os(iOS) && canImport(UIKit)
import UIKit
#endif

/// Tactile feedback for the iPhone session loop and controls.
/// No-op on macOS test hosts and whenever disabled in preferences.
@MainActor
public final class IOSHaptics {
    public var isEnabled: Bool

    #if os(iOS) && canImport(UIKit)
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private let notificationGenerator = UINotificationFeedbackGenerator()
    #endif

    public init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    public func selection() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        selectionGenerator.selectionChanged()
        #endif
    }

    public func repCounted() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        mediumImpact.impactOccurred(intensity: 0.9)
        #endif
    }

    public func countdownTick() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        lightImpact.impactOccurred(intensity: 0.75)
        #endif
    }

    public func phaseChange() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        heavyImpact.impactOccurred(intensity: 1.0)
        #endif
    }

    public func formFault() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        notificationGenerator.notificationOccurred(.warning)
        #endif
    }

    public func victory() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        notificationGenerator.notificationOccurred(.success)
        #endif
    }

    public func prepareForSession() {
        guard isEnabled else { return }
        #if os(iOS) && canImport(UIKit)
        lightImpact.prepare()
        mediumImpact.prepare()
        heavyImpact.prepare()
        notificationGenerator.prepare()
        #endif
    }
}
