import AVFoundation
import CaliLockStudio
import SwiftUI
#if os(iOS) && canImport(UIKit)
import UIKit
#endif

/// Animated looping CALI 3D demonstration view.
/// Shows the instant crisp PNG poster underneath a chromeless HEVC-with-alpha `AVQueuePlayer` + `AVPlayerLooper`,
/// hiding the poster only once video frames are ready so transitions never flash black.
/// Respects Reduce Motion and gracefully falls back to the still PNG on macOS test hosts or if paused.
struct CaliMascotVideoView: View {
    let exerciseId: String
    var isPlaying: Bool = true
    var glow: Color? = nil
    var accessibilityLabel: Text

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealedURL: URL?

    private var videoURL: URL? {
        guard isPlaying, !reduceMotion else { return nil }
        return IOSMascotAssets.demoVideoURL(for: exerciseId)
    }

    private var showsPoster: Bool {
        guard let videoURL else { return true }
        return revealedURL != videoURL
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if let glow {
                    FloorGlow(color: glow)
                        .frame(width: side * 0.64, height: side * 0.13)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2 + side * 0.37)
                }

                CaliArt.image(named: exerciseId)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: side, height: side)
                    .caliComposite()
                    .opacity(showsPoster ? 1 : 0)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)

                #if os(iOS) && canImport(UIKit)
                if let videoURL {
                    IOSMascotPlayerRepresentable(
                        videoURL: videoURL,
                        isPlaying: isPlaying,
                        onRevealedURLChange: { url in
                            revealedURL = url
                        }
                    )
                    .frame(width: side, height: side)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .allowsHitTesting(false)
                }
                #endif
            }
        }
        .onChange(of: videoURL) { _, newURL in
            if let revealed = revealedURL, revealed != newURL {
                revealedURL = nil
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isImage)
    }
}

#if os(iOS) && canImport(UIKit)
@MainActor
private final class IOSMascotPlayerHostView: UIView {
    var onRevealedURLChange: (@MainActor (URL?) -> Void)?

    private let playerLayer = AVPlayerLayer()
    private let queuePlayer = AVQueuePlayer()
    private var playerLooper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?
    private var currentURL: URL?
    private var revealedURL: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        queuePlayer.isMuted = true
        queuePlayer.actionAtItemEnd = .none
        queuePlayer.preventsDisplaySleepDuringVideoPlayback = false

        playerLayer.player = queuePlayer
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.isOpaque = false
        playerLayer.opacity = 0

        layer.addSublayer(playerLayer)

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

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            queuePlayer.pause()
        } else if currentURL != nil {
            queuePlayer.play()
        }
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
        revealedURL = nil
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
        setPlayerLayerOpacity(0)

        guard let url, isPlaying else { return }

        let item = AVPlayerItem(url: url)
        let looper = AVPlayerLooper(player: queuePlayer, templateItem: item)
        playerLooper = looper
        if window != nil {
            queuePlayer.play()
        }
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

    private func applyReadyForDisplay(_ isReady: Bool) {
        let shouldReveal = isReady && playerLayer.isReadyForDisplay && currentURL != nil && window != nil
        setPlayerLayerOpacity(shouldReveal ? 1 : 0)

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

private struct IOSMascotPlayerRepresentable: UIViewRepresentable {
    let videoURL: URL?
    let isPlaying: Bool
    let onRevealedURLChange: @MainActor (URL?) -> Void

    func makeUIView(context: Context) -> IOSMascotPlayerHostView {
        let view = IOSMascotPlayerHostView(frame: .zero)
        view.onRevealedURLChange = onRevealedURLChange
        view.configure(url: videoURL, isPlaying: isPlaying)
        return view
    }

    func updateUIView(_ uiView: IOSMascotPlayerHostView, context: Context) {
        uiView.onRevealedURLChange = onRevealedURLChange
        uiView.configure(url: videoURL, isPlaying: isPlaying)
    }

    static func dismantleUIView(_ uiView: IOSMascotPlayerHostView, coordinator: ()) {
        uiView.teardown()
    }
}
#endif
