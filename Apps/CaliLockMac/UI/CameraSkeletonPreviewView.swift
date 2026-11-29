import AppKit
import AVFoundation
import CaliLockCore
import SwiftUI

// MARK: - Live AVCaptureVideoPreviewLayer Host

/// AppKit host view backing `CameraVideoPreviewRepresentable` so the video preview layer
/// tracks layout bounds cleanly without Core Animation lag.
@MainActor
final class CameraPreviewHostView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer

    override init(frame frameRect: NSRect) {
        self.previewLayer = AVCaptureVideoPreviewLayer()
        super.init(frame: frameRect)
        wantsLayer = true
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.backgroundColor = NSColor(
            red: 31.0 / 255.0,
            green: 29.0 / 255.0,
            blue: 26.0 / 255.0,
            alpha: 1.0
        ).cgColor
        layer = previewLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }
}

/// `NSViewRepresentable` embedding a live `AVCaptureVideoPreviewLayer` for webcam / Continuity Camera output.
public struct CameraVideoPreviewRepresentable: NSViewRepresentable {
    public let captureSession: AVCaptureSession?

    public init(captureSession: AVCaptureSession?) {
        self.captureSession = captureSession
    }

    public func makeNSView(context: Context) -> NSView {
        let hostView = CameraPreviewHostView(frame: .zero)
        hostView.previewLayer.session = captureSession
        return hostView
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let hostView = nsView as? CameraPreviewHostView else { return }
        if hostView.previewLayer.session !== captureSession {
            hostView.previewLayer.session = captureSession
        }
    }
}

// MARK: - Camera + Skeleton + Joint-Angle Protractor View

/// Calm editorial camera preview displaying live `AVCaptureVideoPreviewLayer` footage
/// (or a quiet charcoal placeholder when unavailable) overlaid with subtle skeletal bone
/// segments and a delicate geometric joint-angle arc protractor with degree readout.
public struct CameraSkeletonPreviewView: View {
    public let captureSession: AVCaptureSession?
    public let overlayFrame: VisionOverlayFrame?
    public let showLivePreview: Bool
    public let showSkeletonOverlay: Bool
    public let activeCameraName: String?
    public let thermalMode: CameraThermalMode
    public let errorMessage: String?

    private static let boneConnections: [(BodyJointKey, BodyJointKey)] = [
        (.leftShoulder, .rightShoulder),
        (.leftHip, .rightHip),
        (.leftShoulder, .leftHip),
        (.rightShoulder, .rightHip),
        (.neck, .nose),
        (.neck, .root),
        (.leftShoulder, .leftElbow),
        (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow),
        (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee),
        (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee),
        (.rightKnee, .rightAnkle)
    ]

    public init(
        captureSession: AVCaptureSession?,
        overlayFrame: VisionOverlayFrame?,
        showLivePreview: Bool = true,
        showSkeletonOverlay: Bool = true,
        activeCameraName: String? = nil,
        thermalMode: CameraThermalMode = .nominal12FPS,
        errorMessage: String? = nil
    ) {
        self.captureSession = captureSession
        self.overlayFrame = overlayFrame
        self.showLivePreview = showLivePreview
        self.showSkeletonOverlay = showSkeletonOverlay
        self.activeCameraName = activeCameraName
        self.thermalMode = thermalMode
        self.errorMessage = errorMessage
    }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            CaliLockPalette.surface

            if showLivePreview, let captureSession {
                CameraVideoPreviewRepresentable(captureSession: captureSession)
                    .overlay {
                        LinearGradient(
                            colors: [
                                CaliLockPalette.background.opacity(0.32),
                                Color.clear,
                                Color.clear,
                                CaliLockPalette.background.opacity(0.45)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    }
            } else {
                CameraPlaceholderBackdrop(
                    showLivePreview: showLivePreview,
                    errorMessage: errorMessage,
                    hasPoseOverlay: overlayFrame != nil
                )
            }

            if showSkeletonOverlay, let overlayFrame {
                SkeletonProtractorCanvas(
                    overlayFrame: overlayFrame,
                    connections: Self.boneConnections
                )
                .allowsHitTesting(false)
            }

            CameraFooterMetadataStrip(
                cameraName: overlayFrame?.activeCameraName ?? activeCameraName,
                currentFPS: overlayFrame?.currentFPS ?? thermalMode.targetFPS,
                thermalMode: overlayFrame?.thermalMode ?? thermalMode,
                isCameraActive: captureSession != nil && errorMessage == nil
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
        }
    }
}

// MARK: - Subviews

private struct CameraPlaceholderBackdrop: View {
    let showLivePreview: Bool
    let errorMessage: String?
    let hasPoseOverlay: Bool

    var body: some View {
        ZStack {
            // Subtle architectural guide lines instead of a noisy error banner.
            Canvas { context, size in
                let guideColor = CaliLockPalette.primaryText.opacity(0.05)
                var vertical = Path()
                vertical.move(to: CGPoint(x: size.width * 0.5, y: 24))
                vertical.addLine(to: CGPoint(x: size.width * 0.5, y: size.height - 24))
                context.stroke(vertical, with: .color(guideColor), lineWidth: 1)

                var horizontal = Path()
                horizontal.move(to: CGPoint(x: 24, y: size.height * 0.5))
                horizontal.addLine(to: CGPoint(x: size.width - 24, y: size.height * 0.5))
                context.stroke(horizontal, with: .color(guideColor), lineWidth: 1)
            }

            if !hasPoseOverlay {
                VStack(spacing: 12) {
                    Image(systemName: iconName)
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(errorMessage == nil ? CaliLockPalette.secondaryText : CaliLockPalette.caution)

                    Text(headlineText)
                        .font(.system(size: 16, weight: .regular, design: .serif))
                        .foregroundStyle(CaliLockPalette.primaryText)

                    Text(detailText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CaliLockPalette.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
                .padding(24)
            }
        }
    }

    private var iconName: String {
        if errorMessage != nil {
            return "video.slash"
        }
        return showLivePreview ? "figure.stand" : "eye.slash"
    }

    private var headlineText: String {
        if errorMessage != nil {
            return "Camera Unavailable"
        }
        return showLivePreview ? "Preparing On-Device Vision" : "Live Video Hidden"
    }

    private var detailText: String {
        if let errorMessage {
            return errorMessage
        }
        return showLivePreview
            ? "Position yourself in frame. Processing runs locally at 12 FPS."
            : "Skeleton tracking and Apple Watch verification continue privately."
    }
}

private struct SkeletonProtractorCanvas: View {
    let overlayFrame: VisionOverlayFrame
    let connections: [(BodyJointKey, BodyJointKey)]

    private static let minVisibleConfidence: Double = 0.35

    var body: some View {
        Canvas { context, size in
            let joints = overlayFrame.poseFrame.joints

            // 1. Subtle anatomical bone segments.
            for (startKey, endKey) in connections {
                guard let start = joints[startKey],
                      let end = joints[endKey],
                      start.confidence >= Self.minVisibleConfidence,
                      end.confidence >= Self.minVisibleConfidence
                else {
                    continue
                }

                let p1 = canvasPoint(for: start, in: size)
                let p2 = canvasPoint(for: end, in: size)

                var segment = Path()
                segment.move(to: p1)
                segment.addLine(to: p2)
                context.stroke(
                    segment,
                    with: .color(CaliLockPalette.primaryText.opacity(0.38)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
            }

            // 2. Subtle joint anchor points.
            for (_, point) in joints where point.confidence >= Self.minVisibleConfidence {
                let pt = canvasPoint(for: point, in: size)
                let dotRect = CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)
                context.fill(
                    Path(ellipseIn: dotRect),
                    with: .color(CaliLockPalette.primaryText.opacity(0.62))
                )
            }

            // 3. Delicate geometric joint-angle arc protractor for the primary triplet.
            let triplet = overlayFrame.primaryTripletPoints
            guard triplet.count == 3 else { return }

            let ptA = canvasPoint(for: triplet[0], in: size)
            let ptB = canvasPoint(for: triplet[1], in: size)
            let ptC = canvasPoint(for: triplet[2], in: size)

            let accentColor = overlayFrame.activeFaults.isEmpty
                ? CaliLockPalette.verified
                : CaliLockPalette.caution

            // Highlighted primary triplet rays.
            var rays = Path()
            rays.move(to: ptA)
            rays.addLine(to: ptB)
            rays.addLine(to: ptC)
            context.stroke(
                rays,
                with: .color(accentColor.opacity(0.88)),
                style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
            )

            // Interior angle sweep calculation (exact shorter arc in canvas space).
            let angleA = atan2(ptA.y - ptB.y, ptA.x - ptB.x)
            let angleC = atan2(ptC.y - ptB.y, ptC.x - ptB.x)
            var delta = angleC - angleA
            while delta <= -.pi { delta += 2 * .pi }
            while delta > .pi { delta -= 2 * .pi }

            let arcRadius: CGFloat = 30.0
            let steps = 24

            var arcPath = Path()
            var wedgePath = Path()
            wedgePath.move(to: ptB)

            for step in 0...steps {
                let fraction = CGFloat(step) / CGFloat(steps)
                let theta = angleA + delta * fraction
                let point = CGPoint(
                    x: ptB.x + cos(theta) * arcRadius,
                    y: ptB.y + sin(theta) * arcRadius
                )
                if step == 0 {
                    arcPath.move(to: point)
                } else {
                    arcPath.addLine(to: point)
                }
                wedgePath.addLine(to: point)
            }
            wedgePath.closeSubpath()

            context.fill(wedgePath, with: .color(accentColor.opacity(0.14)))
            context.stroke(
                arcPath,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )

            // Precision vertex ring and endpoint ticks.
            let vertexRing = CGRect(x: ptB.x - 4.5, y: ptB.y - 4.5, width: 9, height: 9)
            context.fill(Path(ellipseIn: vertexRing), with: .color(CaliLockPalette.background))
            context.stroke(Path(ellipseIn: vertexRing), with: .color(accentColor), lineWidth: 1.75)

            for endpoint in [ptA, ptC] {
                let dot = CGRect(x: endpoint.x - 3.0, y: endpoint.y - 3.0, width: 6, height: 6)
                context.fill(Path(ellipseIn: dot), with: .color(accentColor))
            }

            // Degree readout anchored along interior bisector, safely clamped inside canvas bounds.
            let displayDegrees: Double
            if let measured = overlayFrame.primaryAngleDeg, measured.isFinite {
                displayDegrees = measured
            } else {
                displayDegrees = abs(Double(delta)) * (180.0 / .pi)
            }

            let bisector = angleA + delta * 0.5
            let labelDistance: CGFloat = arcRadius + 22.0
            let rawLabelCenter = CGPoint(
                x: ptB.x + cos(bisector) * labelDistance,
                y: ptB.y + sin(bisector) * labelDistance
            )
            let clampedCenter = CGPoint(
                x: min(max(rawLabelCenter.x, 30), max(30, size.width - 30)),
                y: min(max(rawLabelCenter.y, 18), max(18, size.height - 18))
            )

            let degreeText = Text("\(Int(displayDegrees.rounded()))°")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(CaliLockPalette.primaryText)

            let resolved = context.resolve(degreeText)
            let textSize = resolved.measure(in: size)
            let pillRect = CGRect(
                x: clampedCenter.x - textSize.width * 0.5 - 6,
                y: clampedCenter.y - textSize.height * 0.5 - 3,
                width: textSize.width + 12,
                height: textSize.height + 6
            )
            let backdrop = Path(roundedRect: pillRect, cornerRadius: 4)
            context.fill(backdrop, with: .color(CaliLockPalette.background.opacity(0.84)))
            context.stroke(backdrop, with: .color(accentColor.opacity(0.45)), lineWidth: 0.75)
            context.draw(resolved, at: clampedCenter, anchor: .center)
        }
    }

    private func canvasPoint(for joint: JointPoint, in size: CGSize) -> CGPoint {
        let clampedX = min(1.0, max(0.0, joint.x))
        let clampedY = min(1.0, max(0.0, joint.y))
        return CGPoint(
            x: CGFloat(clampedX) * size.width,
            y: CGFloat(1.0 - clampedY) * size.height
        )
    }
}

private struct CameraFooterMetadataStrip: View {
    let cameraName: String?
    let currentFPS: Double
    let thermalMode: CameraThermalMode
    let isCameraActive: Bool

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isCameraActive ? CaliLockPalette.verified : CaliLockPalette.secondaryText.opacity(0.5))
                .frame(width: 6, height: 6)

            Text(cameraName ?? (isCameraActive ? "On-Device Camera" : "Camera Standby"))
                .font(.system(size: 11.5))
                .foregroundStyle(CaliLockPalette.primaryText.opacity(0.85))
                .lineLimit(1)

            Text("·")
                .foregroundStyle(CaliLockPalette.secondaryText)

            Text("\(Int(currentFPS.rounded())) fps")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(
                    thermalMode == .throttled8FPS
                        ? CaliLockPalette.caution
                        : CaliLockPalette.secondaryText
                )

            if thermalMode == .throttled8FPS {
                Text("thermal step-down")
                    .font(.system(size: 11))
                    .foregroundStyle(CaliLockPalette.caution)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(CaliLockPalette.background.opacity(0.76), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(CaliLockPalette.hairline, lineWidth: 1)
        }
    }
}
