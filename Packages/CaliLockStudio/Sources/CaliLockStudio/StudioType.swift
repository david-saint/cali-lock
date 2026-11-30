import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The three Studio Black type voices.
///
/// - **Poster**: Avenir Next Condensed Heavy, uppercase, for the one big number and exercise names. Falls back to
///   SF heavy condensed where Avenir Next Condensed isn't installed (watchOS).
/// - **Coach**: Seravek, for everything the coach says. Falls back to the system font where Seravek isn't
///   installed (iOS, watchOS).
/// - **Label**: SF Pro semibold, uppercase and tracked, for eyebrows and small units.
public enum StudioType {
    /// PostScript name of the poster face.
    public static let posterFaceName = "AvenirNextCondensed-Heavy"

    /// Whether the poster face is installed on this device; resolved once.
    public static let isPosterFaceAvailable: Bool = fontExists(posterFaceName)

    /// Whether Seravek is installed on this device; resolved once.
    public static let isCoachFaceAvailable: Bool = fontExists("Seravek")

    /// Tracking for uppercase labels, as a fraction of the point size (0.16 em).
    public static let labelTrackingEm: CGFloat = 0.16

    /// Poster voice. Use with ``View/posterStyle()`` or uppercase text.
    public static func poster(_ size: CGFloat) -> Font {
        if isPosterFaceAvailable {
            return .custom(posterFaceName, fixedSize: size)
        }
        return .system(size: size, weight: .heavy).width(.condensed)
    }

    /// Coach voice, scaling with Dynamic Type relative to `textStyle`.
    public static func coach(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo textStyle: Font.TextStyle = .body) -> Font {
        let name = coachFaceName(for: weight)
        if isCoachFaceAvailable, fontExists(name) {
            return .custom(name, size: size, relativeTo: textStyle)
        }
        return .system(size: size, weight: weight)
    }

    /// Label voice (apply ``View/studioLabel(_:)`` for case and tracking).
    public static func label(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold)
    }

    /// UI voice for buttons, rows and tab bars.
    public static func ui(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }

    /// Seravek face for a weight. Seravek ships ExtraLight, Light, Regular (`"Seravek"`), Medium and Bold.
    public static func coachFaceName(for weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin: "Seravek-ExtraLight"
        case .light: "Seravek-Light"
        case .medium, .semibold: "Seravek-Medium"
        case .bold, .heavy, .black: "Seravek-Bold"
        default: "Seravek"
        }
    }

    static func fontExists(_ name: String) -> Bool {
        #if canImport(UIKit)
        return UIFont(name: name, size: 12) != nil
        #elseif canImport(AppKit)
        return NSFont(name: name, size: 12) != nil
        #else
        return false
        #endif
    }
}

public extension View {
    /// Uppercase tracked label: the Studio Black eyebrow.
    func studioLabel(_ size: CGFloat, color: Color = StudioPalette.boneLabel) -> some View {
        self
            .font(StudioType.label(size))
            .textCase(.uppercase)
            .tracking(size * StudioType.labelTrackingEm)
            .foregroundStyle(color)
    }

    /// Poster setting: condensed heavy, uppercase, tight leading, never wrapping mid-word on small screens.
    func posterStyle(_ size: CGFloat, color: Color = StudioPalette.bone) -> some View {
        self
            .font(StudioType.poster(size))
            .textCase(.uppercase)
            .foregroundStyle(color)
            .lineSpacing(-size * 0.12)
            .minimumScaleFactor(0.6)
    }

    /// Coach setting with comfortable leading.
    func coachStyle(_ size: CGFloat, color: Color = StudioPalette.bone, weight: Font.Weight = .regular) -> some View {
        self
            .font(StudioType.coach(size, weight: weight))
            .foregroundStyle(color)
            .lineSpacing(size * 0.2)
    }
}
