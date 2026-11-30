#if os(iOS) && canImport(AVFoundation) && canImport(Vision)
import AVFoundation
import CaliLockCore
import CoreVideo
import Foundation
import Vision

/// Front-camera body-pose capture for the phone propped on a shelf or the floor.
///
/// Ported from the Mac's `VisionPosePipeline`: frames are admitted at 12 FPS (8 FPS when the phone is hot)
/// *before* Vision runs, so throttling saves the inference, not just the UI. Frames are rotated to portrait and
/// mirrored on the connection, so Vision sees them upright and the overlay matches what the user sees.
@MainActor
final class CameraPosePipeline {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "com.saint.calilock.ios.pose.video", qos: .userInitiated)
    private let sessionQueue = DispatchQueue(label: "com.saint.calilock.ios.pose.session", qos: .userInitiated)
    private let processor: PoseSampleProcessor
    private var configured = false
    private var startGeneration: UInt64 = 0
    private let startTaskBox = CameraTaskBox()
    private let thermalObserverBox = ObserverTokenBox()

    init(onFrame: @escaping @MainActor @Sendable (PoseFrame, Double, CameraThermalMode) -> Void) {
        processor = PoseSampleProcessor(thermalState: ProcessInfo.processInfo.thermalState, onFrame: onFrame)
    }

    deinit {
        startTaskBox.cancel()
        thermalObserverBox.clear()
    }

    func start() {
        startGeneration &+= 1
        let generation = startGeneration
        startTaskBox.replace(with: Task { [weak self] in
            let authorized = await Self.authorize()
            guard !Task.isCancelled, let self, self.startGeneration == generation, authorized else { return }
            if !self.configured { self.configure() }
            self.observeThermalState()
            let session = UncheckedSession(session: self.session)
            self.sessionQueue.async {
                if !session.session.isRunning {
                    session.session.startRunning()
                }
            }
        })
    }

    func stop() {
        startGeneration &+= 1
        startTaskBox.cancel()
        thermalObserverBox.clear()
        let session = UncheckedSession(session: session)
        sessionQueue.async {
            if session.session.isRunning {
                session.session.stopRunning()
            }
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        if session.canAddInput(input) { session.addInput(input) }
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)]
        output.setSampleBufferDelegate(processor, queue: videoQueue)
        if session.canAddOutput(output) { session.addOutput(output) }
        if let connection = output.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
        session.commitConfiguration()
        configured = true
    }

    private func observeThermalState() {
        guard !thermalObserverBox.hasObserver else { return }
        let processor = self.processor
        let observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { _ in
            processor.updateThermalState(ProcessInfo.processInfo.thermalState)
        }
        thermalObserverBox.set(observer)
    }

    private static func authorize() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    /// Maps a Vision observation to Core's `PoseFrame` (normalised, clamped to 0...1).
    nonisolated static func makePoseFrame(from observation: VNHumanBodyPoseObservation?, timestamp: TimeInterval) -> PoseFrame {
        guard let observation, let points = try? observation.recognizedPoints(.all) else {
            return PoseFrame(timestamp: timestamp, joints: [:])
        }
        var joints: [BodyJointKey: JointPoint] = [:]
        for (visionJoint, key) in jointMapping {
            guard let point = points[visionJoint], point.confidence > 0 else { continue }
            let x = Double(point.location.x), y = Double(point.location.y), c = Double(point.confidence)
            guard x.isFinite, y.isFinite, c.isFinite else { continue }
            joints[key] = JointPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1), z: nil, confidence: min(max(c, 0), 1))
        }
        return PoseFrame(timestamp: timestamp, joints: joints)
    }

    nonisolated static let jointMapping: [(VNHumanBodyPoseObservation.JointName, BodyJointKey)] = [
        (.nose, .nose), (.neck, .neck), (.root, .root),
        (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
        (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
        (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
        (.leftHip, .leftHip), (.rightHip, .rightHip),
        (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
        (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle)
    ]
}

private struct UncheckedSession: @unchecked Sendable {
    let session: AVCaptureSession
}

private final class CameraTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func replace(with newTask: Task<Void, Never>) {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let prev = task
            task = newTask
            return prev
        }
        old?.cancel()
    }

    func cancel() {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let prev = task
            task = nil
            return prev
        }
        old?.cancel()
    }

    deinit { cancel() }
}

private final class ObserverTokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    var hasObserver: Bool { lock.withLock { token != nil } }

    func set(_ observer: NSObjectProtocol) {
        let old = lock.withLock { () -> NSObjectProtocol? in
            let prev = token
            token = observer
            return prev
        }
        if let old { NotificationCenter.default.removeObserver(old) }
    }

    func clear() {
        let old = lock.withLock { () -> NSObjectProtocol? in
            let prev = token
            token = nil
            return prev
        }
        if let old { NotificationCenter.default.removeObserver(old) }
    }

    deinit { clear() }
}

/// Runs on the video queue; state is guarded by a lock.
private final class PoseSampleProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var governor: PoseFrameGovernor
    private let request = VNDetectHumanBodyPoseRequest()
    private let onFrame: @MainActor @Sendable (PoseFrame, Double, CameraThermalMode) -> Void

    init(
        thermalState: ProcessInfo.ThermalState,
        onFrame: @escaping @MainActor @Sendable (PoseFrame, Double, CameraThermalMode) -> Void
    ) {
        self.governor = PoseFrameGovernor(thermalState: thermalState)
        self.onFrame = onFrame
    }

    func updateThermalState(_ state: ProcessInfo.ThermalState) {
        lock.lock()
        governor.updateThermalState(state)
        lock.unlock()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestamp = pts.isValid && pts.seconds.isFinite ? pts.seconds : ProcessInfo.processInfo.systemUptime

        lock.lock()
        let admitted = governor.shouldProcessFrame(at: timestamp)
        let fps = governor.currentFPS > 0 ? governor.currentFPS : governor.thermalMode.targetFPS
        let thermalMode = governor.thermalMode
        lock.unlock()
        guard admitted else { return }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([request])
        let frame = CameraPosePipeline.makePoseFrame(from: request.results?.first, timestamp: timestamp)
        let onFrame = self.onFrame
        Task { @MainActor in onFrame(frame, fps, thermalMode) }
    }
}
#endif
