import AppKit
import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - CALI Mascot Asset Locator

/// Resolves bundled Blender 3D CALI mascot demonstration clips (HEVC-with-alpha `.mov`, premultiplied),
/// their frame-0 alpha posters (`.png`), the CALI Bleeps victory sound (`.m4a`) and the `CaliMascot.usdz`
/// reference asset from `CaliLockMacKit`'s SwiftPM `Bundle.module` with automatic fallback to
/// `Bundle.main`'s resource bundle for packaged `.app` execution.
public enum CaliMascotAssetLocator {
    /// Asset identifier for CALI's post-session completion celebration animation.
    public static let victoryAssetId = "victory_celebrate"

    /// Asset identifier of the CALI Bleeps victory sound (`Resources/Mascot/Sounds/cali_bleeps.m4a`).
    public static let victorySoundAssetId = "cali_bleeps"

    /// Where CALI's soles meet the floor in a standing clip's square (poster space, 0 = top, 1 = bottom).
    public static let standingGroundLine: CGFloat = 0.89

    /// Poster-space line the floor light centres on: the soles for standing clips and the victory, the mat's front edge
    /// minus 0.03 for mat clips (keyed per clip: pushup_diamond_t4's clip has a mat the catalog does not flag).
    public static func groundLineFraction(for exerciseId: String) -> CGFloat {
        stageMetrics[exerciseId]?.ground ?? standingGroundLine
    }

    /// Poster-space top of CALI's ink over the loop in the frame's right 68 %: the most of the square the stage-mode
    /// pill can cover. Unknown clips count as full height.
    public static func topInkFraction(for exerciseId: String) -> CGFloat {
        stageMetrics[exerciseId]?.topInk ?? 0
    }

    /// Poster-space horizontal centre of CALI's visible ink over the loop, props included: the rest ring centres on it,
    /// not on the frame. Unknown clips use the frame.
    public static func inkCentreFraction(for exerciseId: String) -> CGFloat {
        stageMetrics[exerciseId]?.inkCentre ?? 0.5
    }

    /// One clip's stage metrics, measured from the shipped clips by Assets/Mascot/Cali/Scripts/measure_demo_metadata.swift.
    struct StageMetrics: Decodable {
        let topInk: CGFloat
        let inkCentre: CGFloat
        let ground: CGFloat?
    }

    /// `Mascot/demo_metadata.json`, loaded once.
    static let stageMetrics: [String: StageMetrics] = {
        guard let url = locateResource(
            name: "demo_metadata",
            extension: "json",
            subdirectories: mascotRootSubdirectories,
            customBundle: nil
        ), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: StageMetrics].self, from: data)) ?? [:]
    }()

    private static let resourceBundleName = "CaliLockMac_CaliLockMacKit.bundle"
    private static let cacheLock = NSLock()
    private static nonisolated(unsafe) var posterImageCache: [String: NSImage] = [:]
    private static let demoSubdirectories: [String?] = [
        "Resources/Mascot/Demos",
        "Mascot/Demos",
        "Demos",
        nil
    ]
    private static let soundSubdirectories: [String?] = [
        "Resources/Mascot/Sounds",
        "Mascot/Sounds",
        "Sounds",
        nil
    ]
    private static let mascotRootSubdirectories: [String?] = [
        "Resources/Mascot",
        "Mascot",
        nil
    ]

    /// Resolves the looping HEVC-with-alpha `.mov` demonstration clip URL for `exerciseId` (or `victory_celebrate`).
    /// There is deliberately no `.mp4` fallback: a stale opaque clip would bring back the square plate.
    public static func demoVideoURL(for exerciseId: String, in customBundle: Bundle? = nil) -> URL? {
        let sanitized = exerciseId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return nil }
        return locateResource(
            name: sanitized,
            extension: "mov",
            subdirectories: demoSubdirectories,
            customBundle: customBundle
        )
    }

    /// Resolves the transparent poster `.png` URL for `exerciseId` (or `victory_celebrate`): the clip's playback
    /// frame 0 with straight alpha, so it lines up pixel-for-pixel with the first decoded video frame.
    public static func demoPosterImageURL(for exerciseId: String, in customBundle: Bundle? = nil) -> URL? {
        let sanitized = exerciseId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return nil }
        return locateResource(
            name: sanitized,
            extension: "png",
            subdirectories: demoSubdirectories,
            customBundle: customBundle
        )
    }

    /// Loads the instant hero still `NSImage` for `exerciseId` from the resolved `.png` asset.
    /// Uses an in-memory cache keyed by resolved file path so 12 FPS Vision updates never re-read disk.
    /// `brightness` below 1 scales the colour in sRGB and keeps the alpha (the rest dim, as the video layer's).
    public static func demoPosterImage(
        for exerciseId: String,
        in customBundle: Bundle? = nil,
        brightness: Double = 1
    ) -> NSImage? {
        guard let url = demoPosterImageURL(for: exerciseId, in: customBundle) else { return nil }
        let cacheKey = brightness < 1 ? "\(url.path)@\(brightness)" : url.path
        if let cached = cacheLock.withLock({ posterImageCache[cacheKey] }) {
            return cached
        }
        let loaded = brightness < 1
            ? demoPosterImage(for: exerciseId, in: customBundle).flatMap { dimmed($0, brightness: brightness) }
            : NSImage(contentsOf: url)
        guard let image = loaded else { return nil }
        cacheLock.withLock {
            posterImageCache[cacheKey] = image
        }
        return image
    }

    /// Black drawn source-atop at `1 − brightness`: premultiplied colour × brightness, alpha untouched.
    private static func dimmed(_ image: NSImage, brightness: Double) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        context.draw(source, in: rect)
        context.setBlendMode(.sourceAtop)
        context.setFillColor(CGColor(gray: 0, alpha: 1 - brightness))
        context.fill(rect)
        return context.makeImage().map { NSImage(cgImage: $0, size: image.size) }
    }

    /// Clears the in-memory poster image cache (useful for test isolation).
    public static func clearPosterImageCache() {
        cacheLock.withLock {
            posterImageCache.removeAll()
        }
    }

    /// Resolves the bundled CALI Bleeps victory sound (`cali_bleeps.m4a`). Never re-encode the file (SynthID watermark).
    public static func victorySoundURL(in customBundle: Bundle? = nil) -> URL? {
        locateResource(
            name: victorySoundAssetId,
            extension: "m4a",
            subdirectories: soundSubdirectories,
            customBundle: customBundle
        )
    }

    /// Resolves the bundled `CaliMascot.usdz` 3D mascot asset URL.
    public static func mascotUSDZURL(in customBundle: Bundle? = nil) -> URL? {
        locateResource(
            name: "CaliMascot",
            extension: "usdz",
            subdirectories: mascotRootSubdirectories,
            customBundle: customBundle
        )
    }

    /// Returns candidate resource bundles in priority order: explicit custom bundle (if passed),
    /// SwiftPM `Bundle.module`, packaged `CaliLock.app/Contents/Resources/CaliLockMac_CaliLockMacKit.bundle`,
    /// and `Bundle.main`.
    private static func candidateBundles(customBundle: Bundle?) -> [Bundle] {
        if let customBundle {
            return [customBundle]
        }

        var bundles: [Bundle] = [Bundle.module]

        if let mainResourcesBundleURL = Bundle.main.resourceURL?
            .appendingPathComponent(resourceBundleName, isDirectory: true),
           let packagedBundle = Bundle(url: mainResourcesBundleURL),
           packagedBundle.bundleURL != Bundle.module.bundleURL {
            bundles.append(packagedBundle)
        }

        let mainRootBundleURL = Bundle.main.bundleURL
            .appendingPathComponent(resourceBundleName, isDirectory: true)
        if let rootPackagedBundle = Bundle(url: mainRootBundleURL),
           !bundles.contains(where: { $0.bundleURL == rootPackagedBundle.bundleURL }) {
            bundles.append(rootPackagedBundle)
        }

        if !bundles.contains(where: { $0.bundleURL == Bundle.main.bundleURL }) {
            bundles.append(Bundle.main)
        }

        return bundles
    }

    private static func locateResource(
        name: String,
        extension ext: String,
        subdirectories: [String?],
        customBundle: Bundle?
    ) -> URL? {
        for bundle in candidateBundles(customBundle: customBundle) {
            for subdirectory in subdirectories {
                if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
                    return url
                }
            }
            // Direct filesystem check inside resourceURL to cover copied folder hierarchies reliably.
            if let resourceRoot = bundle.resourceURL {
                for subdirectory in subdirectories {
                    let base = subdirectory.map { resourceRoot.appendingPathComponent($0, isDirectory: true) } ?? resourceRoot
                    let candidate = base.appendingPathComponent("\(name).\(ext)", isDirectory: false)
                    if FileManager.default.fileExists(atPath: candidate.path) {
                        return candidate
                    }
                }
            }
        }
        return nil
    }
}

// MARK: - Looping AVPlayerLayer Host

/// Lightweight chromeless AppKit view hosting an `AVPlayerLayer` backed by `AVQueuePlayer` + `AVPlayerLooper`.
/// Remains transparent (`opacity = 0`) until `isReadyForDisplay` becomes `true`, guaranteeing zero black flash
/// during initial decode, exercise switching, or offscreen `NSHostingView` snapshot renders.
///
/// The clips are HEVC with premultiplied alpha, so every layer stays clear and is never marked opaque: Core Animation
/// composites CALI and the real floor shadow straight onto whatever ground the caller paints (no plate).
/// `onRevealedURLChange` reports which clip is actually on screen so SwiftUI can hide the matching poster; it is only
/// ever invoked from a main-actor `Task` hop, never synchronously inside `updateNSView`.
@MainActor
final class CaliMascotPlayerHostView: NSView {
    /// Called with the URL whose frames are now visible, or `nil` once nothing is (always from a `Task` hop).
    var onRevealedURLChange: (@MainActor (URL?) -> Void)?

    private let playerLayer = AVPlayerLayer()
    private let queuePlayer = AVQueuePlayer()
    private var playerLooper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?
    private var currentURL: URL?
    private var revealedURL: URL?
    private var brightness: Double = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.backgroundColor = NSColor.clear.cgColor

        queuePlayer.isMuted = true
        queuePlayer.actionAtItemEnd = .none
        queuePlayer.preventsDisplaySleepDuringVideoPlayback = false

        playerLayer.player = queuePlayer
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.opacity = 0.0

        layer?.addSublayer(playerLayer)

        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, change in
            let isReady = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.applyReadyForDisplay(isReady)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            queuePlayer.pause()
        } else if currentURL != nil {
            queuePlayer.play()
        }
        // Readiness may have flipped while offscreen (KVO will not fire again), and leaving the window hides the
        // clip. Re-check through the same main-actor hop so the callback never lands inside a SwiftUI update.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.applyReadyForDisplay(self.playerLayer.isReadyForDisplay)
        }
    }

    func configure(url: URL?, isPlaying: Bool) {
        if currentURL == url && (!isPlaying || playerLooper != nil) {
            if isPlaying, url != nil, window != nil {
                queuePlayer.play()
            } else {
                queuePlayer.pause()
            }
            return
        }

        currentURL = url
        // Runs inside `updateNSView`: reset silently. SwiftUI already shows the poster because its
        // revealed URL no longer matches the new current URL.
        revealedURL = nil
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
        setPlayerLayerOpacity(0.0)

        guard let url, isPlaying else { return }

        let item = AVPlayerItem(url: url)
        let looper = AVPlayerLooper(player: queuePlayer, templateItem: item)
        self.playerLooper = looper
        if window != nil {
            queuePlayer.play()
        }
    }

    /// Rest dim, as a Core Animation filter input. Core Animation runs layer filters in linear light, so the exposure step
    /// sits between two tone curves: an sRGB multiply by `value` that keeps alpha (CALI stays opaque), matching the
    /// poster's dim and the concept's `brightness()`. Animates the exposure itself over the light crossfade when SwiftUI
    /// animates; a filter-array change would crossfade snapshots instead.
    func setBrightness(_ value: Double, animated: Bool) {
        guard value != brightness else { return }
        let keyPath = "filters.dim.inputEV"
        let from = log2(brightness)
        let to = log2(max(value, 0.01))
        brightness = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if playerLayer.filters == nil {
            let exposure = CIFilter.exposureAdjust()
            exposure.name = "dim"
            playerLayer.filters = [CIFilter.linearToSRGBToneCurve(), exposure, CIFilter.sRGBToneCurveToLinear()]
        }
        playerLayer.setValue(to, forKeyPath: keyPath)
        if animated {
            let ease = CABasicAnimation(keyPath: keyPath)
            ease.fromValue = from
            ease.toValue = to
            ease.duration = 1.4
            ease.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.2, 1)  // Motion.lightCrossfade
            playerLayer.add(ease, forKey: "dim")
        }
        CATransaction.commit()
    }

    func teardown() {
        onRevealedURLChange = nil
        readyObservation?.invalidate()
        readyObservation = nil
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
        playerLayer.player = nil
        currentURL = nil
        revealedURL = nil
    }

    /// Only called from main-actor `Task` hops (readiness KVO, window moves).
    private func applyReadyForDisplay(_ isReady: Bool) {
        // `isReady` can be stale after the hop (a new clip may have been configured since); require the live value too.
        let shouldReveal = isReady && playerLayer.isReadyForDisplay && currentURL != nil && window != nil
        setPlayerLayerOpacity(shouldReveal ? 1.0 : 0.0)

        let nowRevealed = shouldReveal ? currentURL : nil
        guard nowRevealed != revealedURL else { return }
        revealedURL = nowRevealed
        onRevealedURLChange?(nowRevealed)
    }

    private func setPlayerLayerOpacity(_ opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.opacity = opacity
        CATransaction.commit()
    }
}

private struct CaliMascotVideoLayerRepresentable: NSViewRepresentable {
    let videoURL: URL?
    let isPlaybackEnabled: Bool
    let figureBrightness: Double
    let onRevealedURLChange: @MainActor (URL?) -> Void

    func makeNSView(context: Context) -> CaliMascotPlayerHostView {
        let host = CaliMascotPlayerHostView(frame: .zero)
        host.onRevealedURLChange = onRevealedURLChange
        host.setBrightness(figureBrightness, animated: false)
        host.configure(url: videoURL, isPlaying: isPlaybackEnabled)
        return host
    }

    func updateNSView(_ nsView: CaliMascotPlayerHostView, context: Context) {
        nsView.onRevealedURLChange = onRevealedURLChange
        nsView.setBrightness(figureBrightness, animated: context.transaction.animation != nil)
        nsView.configure(url: videoURL, isPlaying: isPlaybackEnabled)
    }

    static func dismantleNSView(_ nsView: CaliMascotPlayerHostView, coordinator: ()) {
        nsView.teardown()
    }
}

// MARK: - Playback Environment & Poster Policy

public extension EnvironmentValues {
    /// `false` renders CALI's poster only and never creates an `AVPlayer` (snapshot harness, previews).
    @Entry var caliMascotVideoPlaybackEnabled: Bool = true
}

/// Decides whether the frame-0 poster is visible underneath CALI's alpha clip.
/// Posters and clips share the same frame-0 pixels, so the poster stays up until its own clip is on screen
/// (never hidden early, which would blink CALI out), then hides so the shadow is not doubled.
public enum CaliMascotPosterPolicy {
    /// `false` only when the revealed clip is the current clip (both non-nil and equal).
    public static func showsPoster(revealedVideoURL: URL?, currentVideoURL: URL?) -> Bool {
        guard let currentVideoURL else { return true }
        return revealedVideoURL != currentVideoURL
    }
}

// MARK: - SwiftUI CALI Mascot Demo View

/// Seamless Studio Black CALI mascot demonstration figure with no background of its own: callers own the
/// ground and light. Renders the transparent frame-0 `<exerciseId>.png` poster immediately, underneath a
/// chromeless looping HEVC-with-alpha `AVQueuePlayer` + `AVPlayerLooper` layer, and hides the poster only once
/// that clip is on screen, so there is never a blank frame on load, exercise transition, or offscreen
/// `NSHostingView` snapshot capture. `figureBrightness` dims the figure without making it translucent (rest): a
/// pre-dimmed poster (a SwiftUI colour filter would be dropped by layer snapshots) and a Core Animation filter on the clip.
public struct CaliMascotDemoView: View {
    public let exerciseId: String
    public let isPlaybackEnabled: Bool
    public let customBundle: Bundle?
    public let figureBrightness: Double

    @Environment(\.caliMascotVideoPlaybackEnabled) private var videoPlaybackEnabled
    @State private var revealedVideoURL: URL?

    public init(
        exerciseId: String,
        isPlaybackEnabled: Bool = true,
        customBundle: Bundle? = nil,
        figureBrightness: Double = 1
    ) {
        self.exerciseId = exerciseId
        self.isPlaybackEnabled = isPlaybackEnabled
        self.customBundle = customBundle
        self.figureBrightness = figureBrightness
    }

    public var body: some View {
        let posterImage = CaliMascotAssetLocator.demoPosterImage(
            for: exerciseId,
            in: customBundle,
            brightness: figureBrightness
        )
        let videoURL = (isPlaybackEnabled && videoPlaybackEnabled)
            ? CaliMascotAssetLocator.demoVideoURL(for: exerciseId, in: customBundle)
            : nil
        let posterOpacity = CaliMascotPosterPolicy.showsPoster(
            revealedVideoURL: revealedVideoURL,
            currentVideoURL: videoURL
        ) ? 1.0 : 0

        ZStack {
            if let posterImage {
                Image(nsImage: posterImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .opacity(posterOpacity)
            } else {
                CaliMascotFallbackSilhouette()
                    .colorMultiply(Color(white: figureBrightness))
                    .opacity(posterOpacity)
            }

            if let videoURL {
                CaliMascotVideoLayerRepresentable(
                    videoURL: videoURL,
                    isPlaybackEnabled: isPlaybackEnabled,
                    figureBrightness: figureBrightness,
                    onRevealedURLChange: { revealedVideoURL = $0 }
                )
                .allowsHitTesting(false)
            }
        }
        .onChange(of: videoURL) { _, newURL in
            // A torn-down player never reports `nil`, so drop a stale reveal as soon as the clip changes or goes
            // away; otherwise the same clip coming back would hide its poster before its first frame is ready.
            if let revealed = revealedVideoURL, revealed != newURL {
                revealedVideoURL = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CALI 3D demonstration for \(exerciseId.replacingOccurrences(of: "_", with: " "))")
    }
}

/// Minimal geometric fallback silhouette rendered only if a demo still is absent.
private struct CaliMascotFallbackSilhouette: View {
    var body: some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let scale = min(size.width, size.height) * 0.0022
            let bodyColor = Color(red: 44.0 / 255.0, green: 42.0 / 255.0, blue: 38.0 / 255.0)
            let accent = DirectionCTheme.volt

            let floorY = size.height * 0.805

            // Stylized CALI capsule head
            let headW = 68 * scale
            let headH = 88 * scale
            let headRect = CGRect(
                x: cx - headW * 0.5,
                y: floorY - 295 * scale,
                width: headW,
                height: headH
            )
            context.fill(Path(roundedRect: headRect, cornerRadius: headW * 0.45), with: .color(bodyColor))

            // Subtle volt visor dot
            let eyeRect = CGRect(
                x: headRect.maxX - 18 * scale,
                y: headRect.midY - 8 * scale,
                width: 8 * scale,
                height: 16 * scale
            )
            context.fill(Path(roundedRect: eyeRect, cornerRadius: 4 * scale), with: .color(accent.opacity(0.85)))

            // Torso & legs
            var torso = Path()
            torso.move(to: CGPoint(x: cx - 10 * scale, y: headRect.maxY + 12 * scale))
            torso.addLine(to: CGPoint(x: cx - 22 * scale, y: floorY - 110 * scale))
            torso.addLine(to: CGPoint(x: cx + 24 * scale, y: floorY - 102 * scale))
            torso.addLine(to: CGPoint(x: cx + 20 * scale, y: floorY - 10 * scale))
            context.stroke(
                torso,
                with: .color(bodyColor),
                style: StrokeStyle(lineWidth: 38 * scale, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
