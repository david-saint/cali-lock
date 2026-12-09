import CaliLockCore
import Foundation

/// Identifiers shared by the app and its three Screen Time extensions.
public enum CaliLockAppGroup {
    public static let identifier = "group.com.saint.calilock"
    public static let cloudKitContainer = UnlockSyncConstants.cloudKitContainer
    /// Name of the `ManagedSettingsStore` every target writes the shield to.
    public static let managedSettingsStoreName = "calilock.lock"

    /// The App Group defaults, or a private suite when the group is unavailable (unit tests, unsigned builds).
    public static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }
}

/// What the shield should say and whether it should be up, as last written by the app.
///
/// The extensions run in their own processes with a few megabytes of memory, so they read this small snapshot
/// instead of rebuilding a workout plan.
public struct SharedLockState: Codable, Equatable, Sendable {
    public var stage: ProgressionStage
    public var dayNumber: Int
    public var upcomingKind: SessionKind
    public var sessionMinutes: Int
    public var freeSnoozesRemaining: Int
    public var debtMinutes: Int
    public var maxDebtMinutes: Int
    /// A completion token (from either device) keeps the shield down until this time.
    public var clearedUntil: Date?
    /// A snooze keeps the shield down until this time.
    public var snoozedUntil: Date?
    /// When the current lock went up, or `nil` while unlocked.
    public var lockEngagedAt: Date?
    /// Set by the ShieldAction extension when "Start reset" is tapped, so the app opens straight into Choose.
    public var pendingStartReset: Bool
    public var updatedAt: Date

    public init(
        stage: ProgressionStage = .ignition,
        dayNumber: Int = 1,
        upcomingKind: SessionKind = .anchor,
        sessionMinutes: Int = 5,
        freeSnoozesRemaining: Int = 0,
        debtMinutes: Int = 0,
        maxDebtMinutes: Int = 10,
        clearedUntil: Date? = nil,
        snoozedUntil: Date? = nil,
        lockEngagedAt: Date? = nil,
        pendingStartReset: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.stage = stage
        self.dayNumber = dayNumber
        self.upcomingKind = upcomingKind
        self.sessionMinutes = sessionMinutes
        self.freeSnoozesRemaining = freeSnoozesRemaining
        self.debtMinutes = debtMinutes
        self.maxDebtMinutes = maxDebtMinutes
        self.clearedUntil = clearedUntil
        self.snoozedUntil = snoozedUntil
        self.lockEngagedAt = lockEngagedAt
        self.pendingStartReset = pendingStartReset
        self.updatedAt = updatedAt
    }

    /// Whether a slot starting at `date` should actually raise the shield.
    public func shouldEngage(at date: Date) -> Bool {
        if let clearedUntil, date < clearedUntil { return false }
        if let snoozedUntil, date < snoozedUntil { return false }
        return true
    }

    /// The shield's headline, e.g. "Ignition · 5 min".
    public var stageLine: String {
        "\(stage.displayName) · \(sessionMinutes) min"
    }

    /// The shield's title for the upcoming session.
    public var shieldTitle: String {
        switch upcomingKind {
        case .anchor: "Your \(sessionMinutes)-minute reset is ready"
        case .morningWarmup: "Morning warm-up time"
        case .exerciseSnack: "Time for a movement snack"
        case .activeRecovery: "A gentle reset is ready"
        }
    }

    /// Whether direct snooze from the system shield is permitted (Stages 1–2 with debt below cap or free snoozes left).
    public var allowsDirectShieldSnooze: Bool {
        guard stage < .resilience else { return false }
        return freeSnoozesRemaining > 0 || debtMinutes < maxDebtMinutes
    }

    /// The shield's subtitle: the snooze budget, with debt when it is carried.
    public var shieldSubtitle: String {
        if stage >= .resilience {
            if debtMinutes >= maxDebtMinutes {
                return "Day \(dayNumber). \(stage.displayName) debt is at its \(maxDebtMinutes)-minute cap. Start the reset to unlock."
            }
            if debtMinutes > 0 {
                return "Day \(dayNumber). \(stage.displayName) has no free snoozes · \(debtMinutes) min carried. Open CaliLock for a debt override."
            }
            return "Day \(dayNumber). \(stage.displayName) has no free snoozes. Open CaliLock for a debt override."
        }
        if freeSnoozesRemaining == 0 && debtMinutes >= maxDebtMinutes {
            return "Day \(dayNumber). Debt is at its \(maxDebtMinutes)-minute cap, so the reset is the way through."
        }
        let snoozes = freeSnoozesRemaining == 1 ? "1 free snooze left" : "\(freeSnoozesRemaining) free snoozes left"
        let budget = freeSnoozesRemaining > 0 ? snoozes : "Snoozing now adds 2 min of debt"
        if debtMinutes > 0 {
            return "Day \(dayNumber). \(budget) · \(debtMinutes) min carried."
        }
        return "Day \(dayNumber). \(budget) today."
    }
}

/// Reads and writes the shared lock snapshot and the progression profile in the App Group defaults.
public struct SharedLockStore: @unchecked Sendable {
    // `UserDefaults` is thread-safe; it is just not annotated `Sendable`.
    private let defaults: UserDefaults
    private static let stateKey = "calilock.sharedLockState.v1"
    private static let profileKey = "calilock.profile.v1"
    private static let pauseLogKey = "calilock.pauseLog.v1"
    private static let preferencesKey = "calilock.iosPreferences.v1"
    private static let appliedTokensKey = "calilock.appliedTokenIds.v1"

    public init(defaults: UserDefaults = CaliLockAppGroup.defaults) {
        self.defaults = defaults
    }

    public func loadState() -> SharedLockState? {
        decode(SharedLockState.self, key: Self.stateKey)
    }

    public func saveState(_ state: SharedLockState) {
        encode(state, key: Self.stateKey)
    }

    /// Applies `change` to the stored state (or a default one) and saves it.
    @discardableResult
    public func updateState(now: Date = Date(), _ change: (inout SharedLockState) -> Void) -> SharedLockState {
        var state = loadState() ?? SharedLockState(updatedAt: now)
        change(&state)
        state.updatedAt = now
        saveState(state)
        return state
    }

    public func loadProfile() -> UserProgressionProfile? {
        decode(UserProgressionProfile.self, key: Self.profileKey)
    }

    public func saveProfile(_ profile: UserProgressionProfile) {
        encode(profile, key: Self.profileKey)
    }

    public func loadPauseLog() -> [PauseLogEntry] {
        decode([PauseLogEntry].self, key: Self.pauseLogKey) ?? []
    }

    public func savePauseLog(_ log: [PauseLogEntry]) {
        encode(log, key: Self.pauseLogKey)
    }

    public func loadPreferencesData() -> Data? {
        defaults.data(forKey: Self.preferencesKey)
    }

    public func savePreferencesData(_ data: Data) {
        defaults.set(data, forKey: Self.preferencesKey)
    }

    /// Token IDs already applied (so a token replayed by CloudKit does not clear a later lock).
    public func appliedTokenIds() -> Set<UUID> {
        Set((defaults.stringArray(forKey: Self.appliedTokensKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    public func markApplied(_ id: UUID) {
        var ids = defaults.stringArray(forKey: Self.appliedTokensKey) ?? []
        guard !ids.contains(id.uuidString) else { return }
        ids.append(id.uuidString)
        defaults.set(Array(ids.suffix(64)), forKey: Self.appliedTokensKey)
    }

    private func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
