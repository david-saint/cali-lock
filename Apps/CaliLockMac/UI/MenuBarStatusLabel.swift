import AppKit
import CaliLockCore
import SwiftUI

/// The `MenuBarExtra` label: a 16 pt ring + wedge glyph and a short SF Pro title with tabular digits
/// (`.monospacedDigit()`; "24m", "1:24", "Paused").
/// It is the only view that observes the coordinator's 1 Hz `currentTime` in the menu bar label, so the app's
/// scene body never re-evaluates once a second. During a session it observes only `isLocked` / `isCelebrating`
/// (see `MenuBarStatusItemModel.init(coordinator:locale:)`), never the sensor- or vision-rate progress.
public struct MenuBarStatusLabel: View {
    private let coordinator: AppSessionCoordinator
    @Environment(\.locale) private var locale

    public init(coordinator: AppSessionCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let item = MenuBarStatusItemModel(coordinator: coordinator, locale: locale)
        HStack(spacing: 4) {
            Image(nsImage: MenuBarStatusGlyph.image(progress: item.progress, tone: item.tone))
                .frame(width: 16, height: 16)
            if !item.title.isEmpty {
                Text(item.title)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
    }
}

/// Draws the status-item glyph: a 1.5 pt `labelColor` ring with a progress wedge from 12 o'clock, clockwise.
/// The wedge is volt on a dark menu bar and olive `#3D6E1C` on a light one (resolved at draw time from
/// `NSAppearance.currentDrawing()`), coral for warnings and running sessions, `labelColor` at 45 % when held,
/// and absent when muted. Images are cached per quantised step (1/24) and tone.
@MainActor
public enum MenuBarStatusGlyph {
    static let size = NSSize(width: 16, height: 16)
    static let steps = 24.0
    private static var cache: [String: NSImage] = [:]

    public static func image(progress: Double, tone: MenuBarTone) -> NSImage {
        let clamped = progress.isFinite ? min(1, max(0, progress)) : 0
        let stepIndex = Int((clamped * steps).rounded())
        let key = "\(stepIndex)-\(tone)"
        if let cached = cache[key] {
            return cached
        }
        let step = Double(stepIndex) / steps
        let image = NSImage(size: size, flipped: true) { _ in
            drawGlyph(step: step, tone: tone)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "CaliLock"
        cache[key] = image
        return image
    }

    private nonisolated static func drawGlyph(step: Double, tone: MenuBarTone) {
        // The wedge runs under the ring, which replaces it (copy, as `labelColor` is translucent) so no seam shows
        // between two antialiased edges; the ring's edges (radius 5.5 and 7 pt) land on whole pixels at 2x.
        if step > 0, let fill = wedgeColor(for: tone) {
            let center = NSPoint(x: 8, y: 8)
            let wedge = NSBezierPath()
            wedge.move(to: center)
            // Flipped coordinates: -90° is 12 o'clock and increasing angles run clockwise on screen.
            wedge.appendArc(withCenter: center, radius: 5.8, startAngle: -90, endAngle: -90 + 360 * step, clockwise: false)
            wedge.close()
            fill.setFill()
            wedge.fill()
        }
        let ring = NSBezierPath(ovalIn: NSRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5))
        ring.lineWidth = 1.5
        NSColor.labelColor.setStroke()
        NSGraphicsContext.current?.compositingOperation = .copy
        ring.stroke()
    }

    private nonisolated static func wedgeColor(for tone: MenuBarTone) -> NSColor? {
        switch tone {
        case .volt:
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 212.0 / 255.0, green: 240.0 / 255.0, blue: 76.0 / 255.0, alpha: 1)
                : NSColor(srgbRed: 61.0 / 255.0, green: 110.0 / 255.0, blue: 28.0 / 255.0, alpha: 1)
        case .ember:
            return NSColor(srgbRed: 1, green: 162.0 / 255.0, blue: 74.0 / 255.0, alpha: 1)
        case .coral:
            return NSColor(srgbRed: 1, green: 90.0 / 255.0, blue: 54.0 / 255.0, alpha: 1)
        case .held:
            return NSColor.labelColor.withAlphaComponent(0.45)
        case .muted:
            return nil
        }
    }
}
