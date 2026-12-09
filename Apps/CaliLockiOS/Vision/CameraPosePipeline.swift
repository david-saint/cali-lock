#if os(iOS) && canImport(AVFoundation) && canImport(Vision)
import AVFoundation
import CaliLockCore
import CoreVideo
import Foundation
import Vision

/// Front/rear camera body-pose capture for the phone propped on a shelf or the floor.
///
/// Ported from the Mac's `VisionPosePipeline`: frames are admitted at 12 FPS (8 FPS when the phone is hot)
/// *before* Vision runs, so throttling saves the inference, not just the UI. Frames are rotated to portrait and
/// mirrored when using the front camera so Vision sees them upright and the overlay matches the live preview.
@MainActor
final class CameraPosePipeline {
    let captureSession = AVCaptureSession()
    private let sessionWorker: CaptureSessionWorker
    private let sessionQueue = DispatchQueue(label: "com.saint.calilock.ios.pose.session", qos: .userInitiated)
    private let processor: PoseSampleProcessor
    private var desiredPosition: AVCaptureDevice.Position = .front
    private var activePosition: AVCaptureDevice.Position = .front
    private var hasStarted = false
    private var isSwitchingCamera = false
    private var startGeneration: UInt64 = 0
    private let startTaskBox = CameraTaskBox()
    private let thermalObserverBox = ObserverTokenBox()
    private let onStatusChange: @MainActor (CameraStatus) -> Void
    private let onPositionChange: @MainActor (Bool) -> Void
    private let onSwitchingChange: @MainActor (Bool) -> Void

    var isUsingFrontCamera: Bool { activePosition == .front }

    init(
        onStatusChange: @escaping @MainActor (CameraStatus) -> Void = { _ in },
        onPositionChange: @escaping @MainActor (Bool) -> Void = { _ in },
        onSwitchingChange: @escaping @MainActor (Bool) -> Void = { _ in },
        onFrame: @escaping @MainActor @Sendable (PoseFrame, Double, CameraThermalMode) -> Void
    ) {
        self.onStatusChange = onStatusChange
        self.onPositionChange = onPositionChange
        self.onSwitchingChange = onSwitchingChange
        let processor = PoseSampleProcessor(thermalState: ProcessInfo.processInfo.thermalState, onFrame: onFrame)
        self.processor = processor
        self.sessionWorker = CaptureSessionWorker(
            session: captureSession,
            processor: processor,
            videoQueue: DispatchQueue(label: "com.saint.calilock.ios.pose.video", qos: .userInitiated)
        )
    }

    deinit {
        startTaskBox.cancel()
        thermalObserverBox.clear()
    }

    func start() {
        startGeneration &+= 1
        let generation = startGeneration
        if !hasStarted {
            onStatusChange(.starting)
        }
        let targetPosition = desiredPosition
        let worker = sessionWorker
        startTaskBox.replace(with: Task { [weak self] in
            let auth = await Self.authorize()
            guard !Task.isCancelled, let self, self.startGeneration == generation else { return }
            guard auth == .authorized else {
                self.hasStarted = false
                self.setSwitching(false)
                self.onStatusChange(auth == .denied ? .permissionDenied : .unavailable)
                return
            }
            self.observeThermalState()
            self.sessionQueue.async { [weak self] in
                let result = worker.configureAndStart(position: targetPosition)
                Task { @MainActor [weak self] in
                    guard let self, self.startGeneration == generation else { return }
                    self.setSwitching(false)
                    guard result.configured else {
                        self.hasStarted = false
                        self.onStatusChange(.unavailable)
                        return
                    }
                    self.hasStarted = result.isRunning
                    self.activePosition = result.position
                    self.desiredPosition = result.position
                    self.onPositionChange(result.position == .front)
                    self.onStatusChange(result.isRunning ? .running : .unavailable)
                }
            }
        })
    }

    func flipCamera() {
        guard !isSwitchingCamera else { return }
        let previousPosition = desiredPosition
        let targetPosition: AVCaptureDevice.Position = (previousPosition == .front) ? .back : .front
        desiredPosition = targetPosition
        guard hasStarted else { return }

        setSwitching(true)
        startGeneration &+= 1
        let generation = startGeneration
        let worker = sessionWorker

        // Perform all AVCaptureSession input swaps and commitConfiguration() on sessionQueue
        // while keeping cameraStatus == .running so SwiftUI does not tear down the preview layer
        // mid-reconfiguration.
        sessionQueue.async { [weak self] in
            let result = worker.configureAndStart(position: targetPosition)
            Task { @MainActor [weak self] in
                guard let self, self.startGeneration == generation else { return }
                self.setSwitching(false)
                if result.configured {
                    self.hasStarted = result.isRunning
                    self.activePosition = result.position
                    self.desiredPosition = result.position
                    self.onPositionChange(result.position == .front)
                    self.onStatusChange(result.isRunning ? .running : .unavailable)
                } else {
                    self.desiredPosition = previousPosition
                    self.activePosition = previousPosition
                    self.onPositionChange(previousPosition == .front)
                    if !result.isRunning {
                        self.hasStarted = false
                        self.onStatusChange(.unavailable)
                    }
                }
            }
        }
    }

    func stop() {
        startGeneration &+= 1
        hasStarted = false
        setSwitching(false)
        startTaskBox.cancel()
        thermalObserverBox.clear()
        onStatusChange(.idle)
        let worker = sessionWorker
        sessionQueue.async {
            worker.stop()
        }
    }

    private func setSwitching(_ switching: Bool) {
        guard isSwitchingCamera != switching else { return }
        isSwitchingCamera = switching
        onSwitchingChange(switching)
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

    private enum AuthOutcome { case authorized, denied, unavailable }

    private static func authorize() async -> AuthOutcome {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .authorized
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .unavailable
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

/// Serializes all `AVCaptureSession` configuration, input swaps, and start/stop calls off the main thread.
/// Must only be invoked on `CameraPosePipeline.sessionQueue`.
private final class CaptureSessionWorker: @unchecked Sendable {
    struct ConfigureResult: Sendable {
        let configured: Bool
        let isRunning: Bool
        let position: AVCaptureDevice.Position
    }

    private let session: AVCaptureSession
    private let output = AVCaptureVideoDataOutput()
    private let processor: PoseSampleProcessor
    private let videoQueue: DispatchQueue
    private var configuredPosition: AVCaptureDevice.Position?

    init(
        session: AVCaptureSession,
        processor: PoseSampleProcessor,
        videoQueue: DispatchQueue
    ) {
        self.session = session
        self.processor = processor
        self.videoQueue = videoQueue
    }

    func configureAndStart(position: AVCaptureDevice.Position) -> ConfigureResult {
        if configuredPosition != position {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                return ConfigureResult(
                    configured: false,
                    isRunning: session.isRunning,
                    position: configuredPosition ?? position
                )
            }

            let actualPosition: AVCaptureDevice.Position = (device.position == .unspecified) ? position : device.position

            session.beginConfiguration()
            let targetPreset: AVCaptureSession.Preset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            if session.sessionPreset != targetPreset {
                session.sessionPreset = targetPreset
            }

            let previousInputs = session.inputs
            for existing in previousInputs {
                session.removeInput(existing)
            }

            let addedNewInput: Bool
            if session.canAddInput(input) {
                session.addInput(input)
                addedNewInput = true
            } else {
                for existing in previousInputs where session.canAddInput(existing) {
                    session.addInput(existing)
                }
                addedNewInput = false
            }

            if session.outputs.isEmpty {
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)]
                output.setSampleBufferDelegate(processor, queue: videoQueue)
                if session.canAddOutput(output) {
                    session.addOutput(output)
                }
            }

            if addedNewInput, let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = (actualPosition == .front)
                }
            }
            session.commitConfiguration()

            guard addedNewInput else {
                return ConfigureResult(
                    configured: false,
                    isRunning: session.isRunning,
                    position: configuredPosition ?? position
                )
            }

            processor.resetGovernor()
            configuredPosition = actualPosition
        }

        if !session.isRunning {
            session.startRunning()
        }
        return ConfigureResult(
            configured: true,
            isRunning: session.isRunning,
            position: configuredPosition ?? position
        )
    }

    func stop() {
        if session.isRunning {
            session.stopRunning()
        }
    }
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

    func resetGovernor() {
        lock.lock()
        governor.reset()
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
