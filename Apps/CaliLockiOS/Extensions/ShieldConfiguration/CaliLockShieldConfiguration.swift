import ManagedSettings
import ManagedSettingsUI
import UIKit

/// The system shield in Studio Black: CALI's face, the reset waiting, a Volt "Start reset" and the snooze line.
///
/// The extension draws with UIKit colours (the shield takes `UIColor`), so the Studio tokens are mirrored in
/// ``ShieldPalette`` rather than linking the whole design package and its 33 renders into a tiny extension.
final class CaliLockShieldConfiguration: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        make()
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        make()
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        make()
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        make()
    }

    private func make() -> ShieldConfiguration {
        let state = SharedLockStore().loadState() ?? SharedLockState()
        let secondaryButton: ShieldConfiguration.Label? = {
            guard state.allowsDirectShieldSnooze else { return nil }
            let text = state.freeSnoozesRemaining > 0 ? "Snooze 15 min" : "Snooze 15 min · +2 min debt"
            return ShieldConfiguration.Label(text: text, color: ShieldPalette.boneLabel)
        }()
        return ShieldConfiguration(
            backgroundBlurStyle: nil,
            backgroundColor: ShieldPalette.ground,
            icon: UIImage(named: "ShieldCali"),
            title: ShieldConfiguration.Label(text: state.shieldTitle, color: ShieldPalette.bone),
            subtitle: ShieldConfiguration.Label(text: "\(state.stageLine)\n\(state.shieldSubtitle)", color: ShieldPalette.boneLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: "Start reset", color: ShieldPalette.ground),
            primaryButtonBackgroundColor: ShieldPalette.volt,
            secondaryButtonLabel: secondaryButton
        )
    }
}

/// Studio Black tokens as `UIColor` (mirrors `StudioPalette`).
enum ShieldPalette {
    static let ground = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let bone = UIColor(red: 243 / 255, green: 239 / 255, blue: 230 / 255, alpha: 1)
    static let boneLabel = bone.withAlphaComponent(0.72)
    static let volt = UIColor(red: 212 / 255, green: 240 / 255, blue: 76 / 255, alpha: 1)
}
