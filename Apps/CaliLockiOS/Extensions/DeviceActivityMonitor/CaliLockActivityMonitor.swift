import DeviceActivity
import Foundation
import ManagedSettings
import UserNotifications

/// Raises the shield when a CaliLock slot starts, even if the app has been force-quit.
///
/// The monitor never lifts the shield: only a completion token (from either device) or a snooze does, both of
/// which write `clearedUntil` / `snoozedUntil` to the shared state, so a slot those already cover is skipped.
final class CaliLockActivityMonitor: DeviceActivityMonitor {
    private let store = SharedLockStore()
    private let shield = ShieldStoreController()

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard isCaliLockSlot(activity) else { return }
        let now = Date()
        let state = store.loadState() ?? SharedLockState(updatedAt: now)
        guard state.shouldEngage(at: now) else { return }
        shield.engage()
        store.updateState(now: now) {
            $0.lockEngagedAt = now
            $0.snoozedUntil = nil
            $0.pendingStartReset = false
        }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        // Deliberately empty: the 15-minute floor sets how long the slot is monitored, not how long the lock lasts.
    }

    override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
        guard isCaliLockSlot(activity) else { return }
        let state = store.loadState() ?? SharedLockState()
        guard state.shouldEngage(at: Date().addingTimeInterval(120)) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Lock in 2 minutes"
        content.body = "\(state.stageLine). Finish the thought; your phone and Mac lock together."
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(identifier: "calilock.headsup.\(activity.rawValue)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func isCaliLockSlot(_ activity: DeviceActivityName) -> Bool {
        activity.rawValue.hasPrefix(DeviceActivityScheduleBuilder.namePrefix)
            || activity.rawValue == DeviceActivityScheduleBuilder.snoozeRelockName
    }
}
