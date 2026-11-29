import Foundation

/// Scaffold stub for Wave 2 `kiosk` worker.
/// Queries CoreAudio active input/mic devices and EventKit calendar busy blocks
/// so scheduled locks defer until 2 minutes after active calls finish.
public final class ActiveCallDetector: ActiveCallDetecting, @unchecked Sendable {
    public let postCallCooldownSeconds: TimeInterval

    public init(postCallCooldownSeconds: TimeInterval = 120.0) {
        self.postCallCooldownSeconds = max(0, postCallCooldownSeconds)
    }

    public func requestCalendarAccessIfNeeded() async -> Bool {
        false
    }

    public func currentStatus(at now: Date) async -> ActiveCallStatus {
        _ = now
        return ActiveCallStatus(postCallCooldownSeconds: postCallCooldownSeconds)
    }
}
