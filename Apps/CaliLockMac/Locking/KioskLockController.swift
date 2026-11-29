import AppKit
import Foundation
import SwiftUI

/// Scaffold stub for Wave 2 `kiosk` worker.
/// Manages full-display `.screenSaver` kiosk overlays, `NSApplication.PresentationOptions`,
/// and the 15-second emergency escape valve across every connected `NSScreen`.
@MainActor
public final class KioskLockController: KioskLockControlling {
    public private(set) var isLocked: Bool = false
    public private(set) var escapeProgress: EmergencyEscapeProgress = .idle
    public var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)?
    public var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)?

    public init() {}

    public func lock(contentBuilder: @escaping @MainActor (NSScreen, Bool) -> AnyView) {
        _ = contentBuilder
        isLocked = true
    }

    public func unlock() {
        isLocked = false
        escapeProgress = .idle
    }

    public func reassertKioskOptions() {}

    @discardableResult
    public func submitRecoveryPhrase(_ candidate: String, expectedPhrase: String) -> Bool {
        guard CaliLockSettingsStore.validateRecoveryPhrase(candidate, against: expectedPhrase) else {
            return false
        }
        unlock()
        onEmergencyEscapeTriggered?("recovery_phrase")
        return true
    }
}
