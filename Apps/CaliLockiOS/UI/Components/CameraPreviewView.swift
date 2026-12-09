import CaliLockStudio
import SwiftUI
#if os(iOS) && canImport(AVFoundation) && canImport(UIKit)
import AVFoundation
import UIKit

/// Live `AVCaptureVideoPreviewLayer` host for iPhone Live Mirror and PiP views.
@MainActor
private final class CameraPreviewHostView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // Safe because `layerClass` returns `AVCaptureVideoPreviewLayer.self`.
        layer as! AVCaptureVideoPreviewLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(StudioPalette.ground)
        previewLayer.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }

    func update(session: AVCaptureSession?, isFrontCamera: Bool) {
        if previewLayer.session !== session {
            previewLayer.session = session
        }
        if let connection = previewLayer.connection {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = isFrontCamera
            }
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession?
    var isFrontCamera: Bool = true

    func makeUIView(context: Context) -> UIView {
        let view = CameraPreviewHostView(frame: .zero)
        view.update(session: session, isFrontCamera: isFrontCamera)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let host = uiView as? CameraPreviewHostView else { return }
        host.update(session: session, isFrontCamera: isFrontCamera)
    }
}
#else
struct CameraPreviewView: View {
    var session: Any? = nil
    var isFrontCamera: Bool = true

    var body: some View {
        StudioPalette.raised
    }
}
#endif
