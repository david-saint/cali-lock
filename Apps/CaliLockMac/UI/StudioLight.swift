import AppKit
import SwiftUI

// MARK: - Lock phase tint (environment)

extension EnvironmentValues {
    /// Accent of the lock screen's current light phase: Volt in work and the celebration, Ember at rest.
    @Entry var lockPhaseTint: Color = DirectionCTheme.volt
}

extension DirectionCTheme.StudioLight {
    /// Rest dims CALI like the concept's `brightness(.62)`: a colour multiply on the poster and the video layer keeps
    /// the figure opaque, so the breathing ring passes behind it instead of showing through.
    public static let restFigureBrightness: Double = 0.62
}

// MARK: - Studio light (rigs → grain → vignette)

/// The lock screen's studio: a warm key light behind CALI and a phase-tinted floor light under the sneakers.
/// One rig whose colours crossfade over 1.4 s between light phases; then static film grain and the corner vignette.
struct StudioLightView: View {
    let phase: LockLightPhase
    let geometry: StudioLightGeometry
    let isLit: Bool
    let motion: ResolvedStudioMotion

    @Environment(\.self) private var environment

    var body: some View {
        ZStack {
            LockStudioRigCanvas(
                geometry: geometry,
                key: DirectionCTheme.StudioLight.key(phase).resolve(in: environment),
                floor: DirectionCTheme.StudioLight.floor(phase).resolve(in: environment)
            )
            .animation(motion.animates ? DirectionCTheme.Motion.lightCrossfade : nil, value: phase)
            .animation(motion.allowsMovement ? DirectionCTheme.Motion.lightMove : nil, value: geometry)

            LockFilmGrainLayer()
                .opacity(DirectionCTheme.StudioLight.grainOpacity)

            LockVignetteCanvas()
        }
        // The studio comes up after the black kiosk window has covered the desktop.
        .opacity(isLit ? 1 : 0)
        .animation(motion.animates ? .easeInOut(duration: 1.1).delay(0.15) : nil, value: isLit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension StudioLightGeometry: Animatable {
    public var animatableData: AnimatablePair<
        AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData>,
        AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData>
    > {
        get {
            AnimatablePair(
                AnimatablePair(keyCenter.animatableData, keyRadii.animatableData),
                AnimatablePair(floorCenter.animatableData, floorRadii.animatableData)
            )
        }
        set {
            keyCenter.animatableData = newValue.first.first
            keyRadii.animatableData = newValue.first.second
            floorCenter.animatableData = newValue.second.first
            floorRadii.animatableData = newValue.second.second
        }
    }
}

/// The light rig: the key light ellipse and the floor light ellipse, each a radial gradient that fades to clear.
/// Centres, radii and colours all animate.
struct LockStudioRigCanvas: View, Animatable {
    var geometry: StudioLightGeometry
    var key: Color.Resolved
    var floor: Color.Resolved

    nonisolated var animatableData: AnimatablePair<
        AnimatablePair<Color.Resolved.AnimatableData, Color.Resolved.AnimatableData>,
        StudioLightGeometry.AnimatableData
    > {
        get { AnimatablePair(AnimatablePair(key.animatableData, floor.animatableData), geometry.animatableData) }
        set {
            key.animatableData = newValue.first.first
            floor.animatableData = newValue.first.second
            geometry.animatableData = newValue.second
        }
    }

    var body: some View {
        Canvas { context, _ in
            Self.drawGlow(
                in: &context,
                center: geometry.keyCenter,
                radii: geometry.keyRadii,
                color: Color(key),
                falloff: DirectionCTheme.StudioLight.keyFalloff
            )
            Self.drawGlow(
                in: &context,
                center: geometry.floorCenter,
                radii: geometry.floorRadii,
                color: Color(floor),
                falloff: DirectionCTheme.StudioLight.floorFalloff
            )
        }
    }

    /// Translate to the centre, squash the y axis to the ellipse ratio, fill a circle with colour → clear at `falloff`.
    static func drawGlow(
        in context: inout GraphicsContext,
        center: CGPoint,
        radii: CGSize,
        color: Color,
        falloff: Double
    ) {
        guard radii.width > 0, radii.height > 0 else { return }
        var glow = context
        glow.translateBy(x: center.x, y: center.y)
        glow.scaleBy(x: 1, y: radii.height / radii.width)
        let radius = radii.width
        let disc = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
        glow.fill(
            Path(ellipseIn: disc),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: color, location: 0),
                    .init(color: color.opacity(0), location: falloff)
                ]),
                center: .zero,
                startRadius: 0,
                endRadius: radius
            )
        )
    }
}

/// Static film grain: a seeded 512² white tile whose per-pixel alpha is uniform in `[0, grainMaxTileAlpha]`,
/// tiled at 2x and shown at `grainOpacity` (≤ 7.65/255 on bare ground). Never animates.
struct LockFilmGrainLayer: View {
    private static let image = LockFilmGrain.makeTile().map { Image(decorative: $0, scale: 2) }

    var body: some View {
        if let image = Self.image {
            image
                .resizable(resizingMode: .tile)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The grain tile, built once by `LockFilmGrainLayer`.
enum LockFilmGrain {
    /// Tile edge in pixels.
    static let tileSize = 512
    /// Seed of the tile's linear congruential generator.
    static let seed: UInt64 = 0x5EED_CA11_0000_0006

    /// Per-pixel alpha bytes (row-major), uniform in `[0, 255 × grainMaxTileAlpha]`.
    static func alphaBytes() -> [UInt8] {
        let count = tileSize * tileSize
        let maxByte = Int((DirectionCTheme.StudioLight.grainMaxTileAlpha * 255).rounded(.down))
        var state = seed
        var bytes = [UInt8](repeating: 0, count: count)
        for index in 0..<count {
            // Knuth MMIX LCG; the top 24 bits are well mixed.
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Double(state >> 40) / Double(1 << 24)
            bytes[index] = UInt8(min(maxByte, Int(unit * Double(maxByte + 1))))
        }
        return bytes
    }

    /// White pixels with straight alpha `alphaBytes()`, stored premultiplied (every channel equals the alpha).
    static func makeTile() -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: tileSize * tileSize * 4)
        for (index, alpha) in alphaBytes().enumerated() {
            for channel in 0..<4 { rgba[index * 4 + channel] = alpha }
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: tileSize,
            height: tileSize,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: tileSize * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

/// Corner vignette: an ellipse 1.2W × 0.9H, clear to 55 %, black 65 % at the rim and beyond.
struct LockVignetteCanvas: View {
    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let rx = size.width * 1.2
            let ry = size.height * 0.9
            var vignette = context
            vignette.translateBy(x: size.width / 2, y: size.height / 2)
            vignette.scaleBy(x: 1, y: ry / rx)
            let cover = CGRect(x: -rx * 2, y: -rx * 2, width: rx * 4, height: rx * 4)
            vignette.fill(
                Path(cover),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: DirectionCTheme.StudioLight.vignette.opacity(0), location: 0.55),
                        .init(color: DirectionCTheme.StudioLight.vignette, location: 1)
                    ]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: rx
                )
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Coral inner edge glow while a form fault is presented (0.45 s in, 0.6 s out). The blur is drawn once per
/// size; only the opacity animates.
struct FaultEdgeGlow: View {
    let isActive: Bool
    let motion: ResolvedStudioMotion

    var body: some View {
        Canvas { context, size in
            context.addFilter(.blur(radius: 80))
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)
            context.stroke(Path(rect), with: .color(DirectionCTheme.StudioLight.faultEdge), lineWidth: 160)
        }
        .opacity(isActive ? 1 : 0)
        .animation(
            motion.animates ? (isActive ? DirectionCTheme.Motion.faultIn : DirectionCTheme.Motion.faultOut) : nil,
            value: isActive
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Entrance, fall-away and layout scale

/// Lock engages: each section fades in and rises 18 pt, `Motion.entrance` delayed by `index × 60 ms`.
/// Reduced motion fades only; frozen shows the settled pose.
struct LockEntranceItem: ViewModifier {
    let index: Int
    let entered: Bool
    let motion: ResolvedStudioMotion

    func body(content: Content) -> some View {
        content
            .opacity(entered ? 1 : 0)
            .offset(y: entered || !motion.allowsMovement ? 0 : DirectionCTheme.Motion.entranceRise)
            .animation(
                motion.animates
                    ? DirectionCTheme.Motion.entrance.delay(Double(index) * DirectionCTheme.Motion.entranceStagger)
                    : nil,
                value: entered
            )
    }
}

/// Work chrome falls away for the celebration (and stays away through the unlock fade): opacity 0, up 8 pt,
/// no hit testing, ease-out 0.5 s.
struct LockChromeFallAway: ViewModifier {
    let isHidden: Bool
    var lifts: Bool = true
    let motion: ResolvedStudioMotion

    func body(content: Content) -> some View {
        content
            .opacity(isHidden ? 0 : 1)
            .offset(y: isHidden && lifts && motion.allowsMovement ? -8 : 0)
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
            .animation(motion.animates ? .easeOut(duration: 0.5) : nil, value: isHidden)
    }
}

/// A layout-driven scale for CALI: pads the content by `min(w, h) × (1 − fraction) / 2` inside its own
/// frame, so the video layer is resized by layout instead of a `scaleEffect`.
struct LockLayoutScale: ViewModifier, Animatable {
    var fraction: CGFloat

    nonisolated var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let inset = max(0, min(proxy.size.width, proxy.size.height) * (1 - fraction) / 2)
            content
                .padding(inset)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
