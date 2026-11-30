import CaliLockCore
import Foundation

/// Screen Time authorization as the app shows it.
public enum ScreenTimeAuthorization: String, Sendable, Equatable {
    case notDetermined
    case denied
    case approved
    /// The simulator or a macOS test host, where FamilyControls is unavailable.
    case unavailable
}

/// Everything the session flow needs from Screen Time, behind a protocol so the flow runs in tests and demos.
@MainActor
public protocol ScreenTimeControlling: AnyObject {
    var authorization: ScreenTimeAuthorization { get }
    func requestAuthorization() async
    func engageShield()
    func clearShield()
    /// Replaces every monitored CaliLock slot with `slots`; returns the slots DeviceActivity rejected.
    @discardableResult
    func schedule(_ slots: [PlannedLockSlot]) -> [PlannedLockSlot]
}

/// A Screen Time stand-in for the simulator, previews and tests.
@MainActor
public final class DemoScreenTime: ScreenTimeControlling {
    public private(set) var authorization: ScreenTimeAuthorization = .unavailable
    public private(set) var isShieldEngaged = false
    public private(set) var scheduledSlots: [PlannedLockSlot] = []

    public init() {}

    public func requestAuthorization() async { authorization = .unavailable }
    public func engageShield() { isShieldEngaged = true }
    public func clearShield() { isShieldEngaged = false }

    @discardableResult
    public func schedule(_ slots: [PlannedLockSlot]) -> [PlannedLockSlot] {
        scheduledSlots = slots
        return []
    }
}

#if os(iOS) && canImport(FamilyControls) && canImport(DeviceActivity) && canImport(ManagedSettings)
import DeviceActivity
import FamilyControls
import ManagedSettings

/// The live Screen Time adapter: `.individual` authorization, the allow-list, the shield and DeviceActivity slots.
@MainActor
public final class ScreenTimeManager: ScreenTimeControlling {
    public private(set) var authorization: ScreenTimeAuthorization
    public let shield: ShieldStoreController
    private let center = DeviceActivityCenter()
    private let calendar: Calendar

    public init(shield: ShieldStoreController = ShieldStoreController(), calendar: Calendar = .current) {
        self.shield = shield
        self.calendar = calendar
        self.authorization = Self.map(AuthorizationCenter.shared.authorizationStatus)
    }

    public func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            // Denied or cancelled; the status below says which.
        }
        authorization = Self.map(AuthorizationCenter.shared.authorizationStatus)
    }

    /// The allow-list edited with `FamilyActivityPicker`.
    public var allowList: FamilyActivitySelection {
        get { shield.loadAllowList() }
        set { shield.saveAllowList(newValue) }
    }

    public func engageShield() {
        guard authorization == .approved else { return }
        shield.engage()
    }

    public func clearShield() {
        shield.clear()
    }

    @discardableResult
    public func schedule(_ slots: [PlannedLockSlot]) -> [PlannedLockSlot] {
        let existing = center.activities.filter {
            $0.rawValue.hasPrefix(DeviceActivityScheduleBuilder.namePrefix)
                || $0.rawValue == DeviceActivityScheduleBuilder.snoozeRelockName
        }
        center.stopMonitoring(existing)
        guard authorization == .approved else { return slots }

        var rejected: [PlannedLockSlot] = []
        for slot in slots {
            let schedule = DeviceActivitySchedule(
                intervalStart: slot.startComponents(calendar: calendar),
                intervalEnd: slot.endComponents(calendar: calendar),
                repeats: false,
                warningTime: slot.warningComponents
            )
            do {
                try center.startMonitoring(DeviceActivityName(slot.activityName), during: schedule)
            } catch {
                rejected.append(slot)
            }
        }
        return rejected
    }

    private static func map(_ status: AuthorizationStatus) -> ScreenTimeAuthorization {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .approved:
            return .approved
        default:
            // `.approvedWithDataAccess` (iOS 26.4+) still grants shielding; anything newer is treated as not granted.
            if #available(iOS 26.4, *), status == .approvedWithDataAccess { return .approved }
            return .denied
        }
    }

}
#endif
