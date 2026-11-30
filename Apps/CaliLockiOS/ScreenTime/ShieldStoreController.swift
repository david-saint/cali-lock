#if os(iOS) && canImport(ManagedSettings) && canImport(FamilyControls)
import FamilyControls
import Foundation
import ManagedSettings

/// Raises and lifts the CaliLock shield in the named `ManagedSettingsStore`.
///
/// Shared by the app and the DeviceActivityMonitor / ShieldAction extensions: all of them write the same named
/// store, so whichever process acts last wins and a token from the Mac lifts a shield the monitor raised.
/// Every category is shielded except the user's allow-list (Phone, Messages, Maps and anything else they pick).
public struct ShieldStoreController: @unchecked Sendable {
    private let store: ManagedSettingsStore
    private let defaults: UserDefaults
    private static let selectionKey = "calilock.allowListSelection.v1"

    public init(defaults: UserDefaults = CaliLockAppGroup.defaults) {
        self.store = ManagedSettingsStore(named: ManagedSettingsStore.Name(CaliLockAppGroup.managedSettingsStoreName))
        self.defaults = defaults
    }

    // MARK: Allow-list

    /// The apps, categories and sites that stay usable while locked.
    public func loadAllowList() -> FamilyActivitySelection {
        guard let data = defaults.data(forKey: Self.selectionKey),
              let selection = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection(includeEntireCategory: true)
        }
        return selection
    }

    public func saveAllowList(_ selection: FamilyActivitySelection) {
        guard let data = try? JSONEncoder().encode(selection) else { return }
        defaults.set(data, forKey: Self.selectionKey)
    }

    // MARK: Shield

    /// Shields every app category and web category except the allow-list.
    public func engage() {
        let allowList = loadAllowList()
        store.shield.applicationCategories = .all(except: allowList.applicationTokens)
        store.shield.webDomainCategories = .all(except: allowList.webDomainTokens)
    }

    /// Lifts the shield.
    public func clear() {
        store.shield.applicationCategories = nil
        store.shield.webDomainCategories = nil
        store.shield.applications = nil
        store.shield.webDomains = nil
    }

    /// Whether the shield is currently up.
    public var isEngaged: Bool {
        store.shield.applicationCategories != nil
    }
}
#endif
