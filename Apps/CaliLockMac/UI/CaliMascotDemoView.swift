import AppKit
import AVFoundation
import SwiftUI

// MARK: - CALI Mascot Asset Locator

/// Resolves bundled Blender 3D CALI mascot demonstration videos (`.mp4`), hero stills (`.png`),
/// and the `CaliMascot.usdz` reference asset from `CaliLockMacKit`'s SwiftPM `Bundle.module`
/// with automatic fallback to `Bundle.main`'s resource bundle for packaged `.app` execution.
public enum CaliMascotAssetLocator {
    /// Asset identifier for CALI's post-session completion celebration animation.
    public static let victoryAssetId = "victory_celebrate"

    private static let resourceBundleName = "CaliLockMac_CaliLockMacKit.bundle"
    private static let cacheLock = NSLock()
    private static nonisolated(unsafe) var posterImageCache: [String: NSImage] = [:]
    private static let demoSubdirectories: [String?] = [
        "Resources/Mascot/Demos",
        "Mascot/Demos",
        "Demos",
        nil
    ]
    private static let mascotRootSubdirectories: [String?] = [
        "Resources/Mascot",
        "Mascot",
        nil
    ]

    /// Resolves the looping H.264 `.mp4` demonstration video URL for `exerciseId` (or `victory_celebrate`).
    public static func demoVideoURL(for exerciseId: String, in customBundle: Bundle? = nil) -> URL? {
        let sanitized = exerciseId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return nil }
        return locateResource(
            name: sanitized,
            extension: "mp4",
            subdirectories: demoSubdirectories,
            customBundle: customBundle
        )
    }

    /// Resolves the crisp hero still `.png` URL for `exerciseId` (or `victory_celebrate`).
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
    public static func demoPosterImage(for exerciseId: String, in customBundle: Bundle? = nil) -> NSImage? {
        guard let url = demoPosterImageURL(for: exerciseId, in: customBundle) else { return nil }
        let cacheKey = url.path
        if let cached = cacheLock.withLock({ posterImageCache[cacheKey] }) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cacheLock.withLock {
            posterImageCache[cacheKey] = image
        }
        return image
    }

    /// Clears the in-memory poster image cache (useful for test isolation).
    public static func clearPosterImageCache() {
        cacheLock.withLock {
            posterImageCache.removeAll()
        }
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
@MainActor
final class CaliMascotPlayerHostView: NSView {
    private let playerLayer = AVPlayerLayer()
    private let queuePlayer = AVQueuePlayer()
    private var playerLooper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?
    private var currentURL: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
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

    func teardown() {
        readyObservation?.invalidate()
        readyObservation = nil
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
        playerLayer.player = nil
        currentURL = nil
    }

    private func applyReadyForDisplay(_ isReady: Bool) {
        let shouldReveal = isReady && currentURL != nil && window != nil
        setPlayerLayerOpacity(shouldReveal ? 1.0 : 0.0)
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

    func makeNSView(context: Context) -> CaliMascotPlayerHostView {
        let host = CaliMascotPlayerHostView(frame: .zero)
        host.configure(url: videoURL, isPlaying: isPlaybackEnabled)
        return host
    }

    func updateNSView(_ nsView: CaliMascotPlayerHostView, context: Context) {
        nsView.configure(url: videoURL, isPlaying: isPlaybackEnabled)
    }

    static func dismantleNSView(_ nsView: CaliMascotPlayerHostView, coordinator: ()) {
        nsView.teardown()
    }
}

// MARK: - SwiftUI CALI Mascot Demo View

/// Seamless Direction C Blender 3D CALI mascot demonstration stage.
/// Renders the crisp `<exerciseId>.png` hero still immediately on `#0B0B0A` underneath
/// a chromeless looping `AVQueuePlayer` + `AVPlayerLooper` video layer so there is never
/// a black flash on load, exercise transition, or offscreen `NSHostingView` snapshot capture.
public struct CaliMascotDemoView: View {
    public let exerciseId: String
    public let isPlaybackEnabled: Bool
    public let customBundle: Bundle?

    public init(
        exerciseId: String,
        isPlaybackEnabled: Bool = true,
        customBundle: Bundle? = nil
    ) {
        self.exerciseId = exerciseId
        self.isPlaybackEnabled = isPlaybackEnabled
        self.customBundle = customBundle
    }

    public var body: some View {
        let posterImage = CaliMascotAssetLocator.demoPosterImage(for: exerciseId, in: customBundle)
        let videoURL = isPlaybackEnabled
            ? CaliMascotAssetLocator.demoVideoURL(for: exerciseId, in: customBundle)
            : nil

        ZStack {
            DirectionCTheme.background

            if let posterImage {
                Image(nsImage: posterImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .opacity(DirectionCTheme.figureOpacity)
            } else {
                CaliMascotFallbackSilhouette()
                    .opacity(DirectionCTheme.figureOpacity)
            }

            if let videoURL {
                CaliMascotVideoLayerRepresentable(
                    videoURL: videoURL,
                    isPlaybackEnabled: isPlaybackEnabled
                )
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CALI 3D demonstration for \(exerciseId.replacingOccurrences(of: "_", with: " "))")
    }
}

/// Minimal Direction C geometric fallback silhouette rendered only if a demo still is absent.
private struct CaliMascotFallbackSilhouette: View {
    var body: some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let scale = min(size.width, size.height) * 0.0022
            let bodyColor = Color(red: 44.0 / 255.0, green: 42.0 / 255.0, blue: 38.0 / 255.0)
            let accent = DirectionCTheme.accent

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
