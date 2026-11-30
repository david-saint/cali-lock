import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The CALI mascot renders: one 600 × 600 demo per catalogue exercise plus the victory pose.
///
/// The renders sit on true black (their `#0B0B0A` seamless ground is crushed at build time), so they composite
/// cleanly on Studio Black without blend modes. Names match `ExerciseSpec.id` in `CalisthenicsCatalog.json`.
public enum CaliArt {
    /// The victory pose (arms up, happy eyes).
    public static let victory = "victory_celebrate"
    /// A neutral standing pose for idle and "waiting" moments.
    public static let waiting = "march_shoulder_rolls_t1"

    /// Every render name bundled with the package.
    public static var availableNames: [String] {
        guard let url = resourceDirectory,
              let files = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return [] }
        return files.filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }.sorted()
    }

    /// Whether a render exists for `exerciseID`.
    public static func hasRender(for exerciseID: String) -> Bool {
        resourceURL(named: exerciseID) != nil
    }

    /// The render for `name`, or the waiting pose when there is none.
    public static func image(named name: String) -> Image {
        if let image = loadImage(named: name) { return image }
        if name != waiting, let image = loadImage(named: waiting) { return image }
        return Image(systemName: "figure.strengthtraining.functional")
    }

    // MARK: - Loading

    private static var resourceDirectory: URL? {
        Bundle.module.resourceURL?.appendingPathComponent("Cali", isDirectory: true)
    }

    private static func resourceURL(named name: String) -> URL? {
        guard let dir = resourceDirectory else { return nil }
        let url = dir.appendingPathComponent("\(name).png")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func loadImage(named name: String) -> Image? {
        guard let url = resourceURL(named: name) else { return nil }
        #if canImport(UIKit)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }
}

/// CALI performing, standing on an optional floor glow.
public struct CaliFigure: View {
    public var name: String
    public var glow: Color?
    public var accessibilityLabel: Text

    /// - Parameters:
    ///   - name: Render name (an exercise ID, ``CaliArt/victory`` or ``CaliArt/waiting``).
    ///   - glow: Floor glow tint, or `nil` for none.
    ///   - accessibilityLabel: What CALI is doing, for VoiceOver.
    public init(_ name: String, glow: Color? = StudioPalette.volt, accessibilityLabel: Text) {
        self.name = name
        self.glow = glow
        self.accessibilityLabel = accessibilityLabel
    }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if let glow {
                    FloorGlow(color: glow)
                        .frame(width: side * 0.62, height: side * 0.12)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2 + side * 0.36)
                }
                CaliArt.image(named: name)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: side, height: side)
                    // Renders sit on a crushed black seamless; lighten lets glows and grounds show through.
                    .blendMode(.lighten)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isImage)
    }
}
