import CaliLockStudio
import SwiftUI

/// Phone layout constants from the hybrid board (390 × 844 pt frame).
enum PhoneLayout {
    static let side: CGFloat = 24
    static let tabBarHeight: CGFloat = 66
    static let tabBarClearance: CGFloat = 104
}

/// True black, edge to edge, matching the Mac lock screen. The only light on screen is what's baked into CALI's
/// renders (composited with `caliComposite()`), so the phone never reads as grey next to the Mac.
struct StudioBackdrop: View {
    var body: some View {
        StudioPalette.ground.ignoresSafeArea()
    }
}

/// A 1 pt bone hairline.
struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(StudioPalette.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// A thin horizontal meter: hairline track, tinted fill.
struct StudioMeter: View {
    var progress: Double
    var tint: Color = StudioPalette.volt
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(StudioPalette.bone.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, proxy.size.width * min(1, max(0, progress.isFinite ? progress : 0))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Text-only button in the coach voice (snooze lines, "Back").
struct StudioTextButtonStyle: ButtonStyle {
    var color: Color = StudioPalette.boneSecondary
    var size: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioType.ui(size, weight: .medium))
            .foregroundStyle(color)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A rounded-rectangle primary button (the shield's "Start reset").
struct StudioBlockButtonStyle: ButtonStyle {
    var fill: Color = StudioPalette.volt
    var height: CGFloat = 56
    var radius: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioType.ui(17))
            .foregroundStyle(StudioPalette.ground)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Minutes and seconds, "0:17".
func clockString(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

/// "09:40" in locale-neutral 24-hour form, as on the board (never 12-hour without AM/PM).
func timeString(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
}

/// CALI's face, cropped from the victory render, for the shield icon.
struct CaliFaceIcon: View {
    var size: CGFloat = 92

    var body: some View {
        CaliArt.image(named: CaliArt.victory)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size * 2.07, height: size * 2.07)
            .offset(y: size * 0.19)
            .frame(width: size, height: size)
            .caliComposite()
            .background(StudioPalette.raised)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(StudioPalette.hairline, lineWidth: 1)
            )
            .accessibilityLabel(Text("CALI"))
    }
}

extension View {
    /// Composites a CALI render over lit Studio surfaces. The renders sit on true black, which shows as a box
    /// over a key light or a raised tile; `lighten` keeps CALI and drops the black.
    func caliComposite() -> some View {
        blendMode(.lighten)
    }

    @ViewBuilder
    func inlineNavigationBar() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
