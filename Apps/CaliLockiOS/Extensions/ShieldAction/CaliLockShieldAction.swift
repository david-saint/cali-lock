import DeviceActivity
import Foundation
import ManagedSettings
import UserNotifications

/// Handles the shield's two buttons.
///
/// "Start reset" opens CaliLock straight into Choose (`openParentalControlsApp`, iOS 26.5+; earlier systems get a
/// tap-to-open notification). "Snooze 15 min" runs the same `LockPolicyEngine` accounting as the app and, when
/// granted, lifts the shield and schedules a 15-minute-floor re-lock.
final class CaliLockShieldAction: ShieldActionDelegate {
    private let store = SharedLockStore()

    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(to: action))
    }

    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(to: action))
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(to: action))
    }

    private func respond(to action: ShieldAction) -> ShieldActionResponse {
        let now = Date()
        let state = store.loadState() ?? SharedLockState(updatedAt: now)
        switch action {
        case .primaryButtonPressed:
            store.saveState(ShieldActionResolver.startReset(state: state, now: now))
            if #available(iOS 26.5, *) {
                return .openParentalControlsApp
            }
            postOpenAppNotification(state: state)
            return .close
        case .secondaryButtonPressed:
            return snooze(state: state, now: now)
        default:
            // Submenu items (iOS 26.4+) are not configured on the CaliLock shield.
            return .none
        }
    }

    private func snooze(state: SharedLockState, now: Date) -> ShieldActionResponse {
        guard let profile = store.loadProfile() else { return .defer }
        let resolution = ShieldActionResolver.snooze(profile: profile, state: state, now: now, calendar: .current)
        store.saveState(resolution.state)
        guard resolution.shouldLiftShield else {
            // Re-draw the shield so its subtitle shows the cap.
            return .defer
        }
        store.saveProfile(resolution.profile)
        ShieldStoreController().clear()
        if let relock = resolution.relock {
            let calendar = Calendar.current
            let schedule = DeviceActivitySchedule(
                intervalStart: relock.startComponents(calendar: calendar),
                intervalEnd: relock.endComponents(calendar: calendar),
                repeats: false,
                warningTime: relock.warningComponents
            )
            let center = DeviceActivityCenter()
            center.stopMonitoring([DeviceActivityName(relock.activityName)])
            try? center.startMonitoring(DeviceActivityName(relock.activityName), during: schedule)
        }
        return .none
    }

    private func postOpenAppNotification(state: SharedLockState) {
        let content = UNMutableNotificationContent()
        content.title = "Your reset is ready"
        content.body = "\(state.stageLine). Tap to start."
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "calilock.start", content: content, trigger: nil))
    }
}
