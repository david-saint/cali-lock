import SwiftUI

/// Studio Black colour tokens, matching the Mac lock screen (`DirectionCTheme` on `feat/studio-black`).
///
/// Black ground with raised and well layers, warm bone ink at 100 / 66 / 42 / 16 %, and three signal colours:
/// Volt for work, Ember for rest, Coral for "fix it" (form faults, fit warnings, lock warnings).
/// Studio Black surfaces are always dark; nothing here adapts to the system appearance.
public enum StudioPalette {
    /// Deep black ground (`#000000`).
    public static let ground = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
    /// Raised surface: tiles, monitors, sheets (`#0B0B0A`). Also the CALI renders' own ground.
    public static let raised = Color(.sRGB, red: 11 / 255, green: 11 / 255, blue: 10 / 255, opacity: 1)
    /// Control well: secondary buttons and rows on large screens (`#131210`).
    public static let well = Color(.sRGB, red: 19 / 255, green: 18 / 255, blue: 16 / 255, opacity: 1)
    /// Brighter well for the wrist, where `#131210` disappears on an OLED at arm's length (`#1C1B19`).
    public static let wristWell = Color(.sRGB, red: 28 / 255, green: 27 / 255, blue: 25 / 255, opacity: 1)

    /// Primary warm bone ink (`#F3EFE6`).
    public static let bone = Color(.sRGB, red: 243 / 255, green: 239 / 255, blue: 230 / 255, opacity: 1)
    /// Secondary bone ink (66 %).
    public static let boneSecondary = bone.opacity(0.66)
    /// Tertiary bone ink (42 %). Large type and decoration only; small text uses ``boneLabel``.
    public static let boneTertiary = bone.opacity(0.42)
    /// Tracks, inactive bars and faint rules (16 %).
    public static let boneQuaternary = bone.opacity(0.16)
    /// Small-label ink that still passes 4.5:1 on black (72 %).
    public static let boneLabel = bone.opacity(0.72)
    /// Hairline divider (12 %).
    public static let hairline = bone.opacity(0.12)
    /// Outline for secondary agency controls (30 %).
    public static let controlBorder = bone.opacity(0.30)

    /// Volt Lime: work, the primary accent, CALI's eyes and soles (`#D4F04C`).
    public static let volt = Color(.sRGB, red: 212 / 255, green: 240 / 255, blue: 76 / 255, opacity: 1)
    /// Ember: rest and the gentle path (`#FFA24A`).
    public static let ember = Color(.sRGB, red: 1, green: 162 / 255, blue: 74 / 255, opacity: 1)
    /// Signal Coral: form faults, fit warnings and lock warnings (`#FF5A36`).
    public static let coral = Color(.sRGB, red: 1, green: 90 / 255, blue: 54 / 255, opacity: 1)

    /// Warm key light colour behind CALI (`rgb(255,238,210)`), used at low opacity.
    public static let keyLight = Color(.sRGB, red: 1, green: 238 / 255, blue: 210 / 255, opacity: 1)

    /// Accent for a session phase: Volt for work and the finish, Ember for rest, bone for the heads-up.
    public static func tint(for phase: StudioPhase) -> Color {
        switch phase {
        case .headsUp: bone
        case .work, .finish: volt
        case .rest, .gentle: ember
        case .fault: coral
        }
    }
}

/// The phases Studio Black colours by. Kept free of CaliLockCore so the design system stays dependency-free.
public enum StudioPhase: String, Sendable, CaseIterable {
    /// The two-minute warning before a lock.
    case headsUp
    /// A work interval.
    case work
    /// A rest interval.
    case rest
    /// Active recovery chosen instead of the planned circuit.
    case gentle
    /// A form or fit problem that needs fixing.
    case fault
    /// The verified finish.
    case finish
}
