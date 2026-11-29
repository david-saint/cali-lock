import AVFoundation
import CaliLockCore
import CoreVideo
import Foundation
import Vision

// MARK: - Thermal & Frame-Rate Governor

/// Pure, deterministic frame-rate governor throttling Vision body-pose inference to
/// **12 FPS** nominally and automatically stepping down to **8 FPS** when macOS
/// reports `.serious` or `.critical` thermal pressure.
public struct FrameRateGovernor: Sendable, Equatable {
    private static let intervalEpsilon: TimeInterval = 1e-6

    /// Active thermal operating mode (`nominal12FPS` or `throttled8FPS`).
    public private(set) var thermalMode: CameraThermalMode

    /// Rolling window duration (in seconds) used to compute `currentFPS`.
    public let rollingWindowSeconds: TimeInterval

    private var lastAcceptedTimestamp: TimeInterval?
    private var acceptedTimestamps: [TimeInterval] = []

    /// Creates a frame-rate governor initialized to a specific thermal mode (default `.nominal12FPS`).
    public init(
        thermalMode: CameraThermalMode = .nominal12FPS,
        rollingWindowSeconds: TimeInterval = 2.0
    ) {
        self.thermalMode = thermalMode
        self.rollingWindowSeconds = max(0.25, rollingWindowSeconds)
    }

    /// Creates a frame-rate governor derived from a `ProcessInfo.ThermalState`.
    public init(
        initialThermalState: ProcessInfo.ThermalState,
        rollingWindowSeconds: TimeInterval = 2.0
    ) {
        self.thermalMode = Self.thermalMode(for: initialThermalState)
        self.rollingWindowSeconds = max(0.25, rollingWindowSeconds)
    }

    /// Target inference frames per second (`12.0` nominal, `8.0` throttled).
    public var targetFPS: Double {
        thermalMode.targetFPS
    }

    /// Minimum interval between admitted Vision frames in seconds.
    public var minFrameIntervalSeconds: TimeInterval {
        thermalMode.minFrameIntervalSeconds
    }

    /// Rolling actual processed frame rate computed from recently admitted frame timestamps.
    public var currentFPS: Double {
        guard acceptedTimestamps.count >= 2,
              let first = acceptedTimestamps.first,
              let last = acceptedTimestamps.last else {
            return 0.0
        }
        let span = last - first
        guard span > 0 else { return 0.0 }
        return Double(acceptedTimestamps.count - 1) / span
    }

    /// Maps `ProcessInfo.ThermalState` to the corresponding `CameraThermalMode`.
    public static func thermalMode(for state: ProcessInfo.ThermalState) -> CameraThermalMode {
        switch state {
        case .nominal, .fair:
            return .nominal12FPS
        case .serious, .critical:
            return .throttled8FPS
        @unknown default:
            return .throttled8FPS
        }
    }

    /// Updates `thermalMode` from the current system thermal state and returns the resulting mode.
    @discardableResult
    public mutating func updateThermalState(_ state: ProcessInfo.ThermalState) -> CameraThermalMode {
        let updated = Self.thermalMode(for: state)
        thermalMode = updated
        return updated
    }

    /// Returns `true` if a frame arriving at monotonic `timestamp` should be processed by Vision,
    /// or `false` if it arrived sooner than `minFrameIntervalSeconds` and must be dropped.
    public mutating func shouldProcessFrame(at timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite else { return false }

        if let last = lastAcceptedTimestamp {
            let delta = timestamp - last
            guard delta + Self.intervalEpsilon >= thermalMode.minFrameIntervalSeconds else {
                return false
            }
        }

        lastAcceptedTimestamp = timestamp
        acceptedTimestamps.append(timestamp)

        let cutoff = timestamp - rollingWindowSeconds
        while acceptedTimestamps.count > 2,
              let oldest = acceptedTimestamps.first,
              oldest < cutoff {
            acceptedTimestamps.removeFirst()
        }
        return true
    }

    /// Clears frame timing history while keeping the active `thermalMode`.
    public mutating func reset() {
        lastAcceptedTimestamp = nil
        acceptedTimestamps.removeAll()
    }
}

// MARK: - Vision Pose Pipeline

/// Captures 720p webcam or Continuity Camera frames on a dedicated serial video queue,
/// throttles inference via `FrameRateGovernor` (12 FPS nominal / 8 FPS under thermal stress),
/// runs Apple Vision human body-pose detection, feeds `PoseAngleEvaluator`, and publishes
/// `VisionOverlayFrame` updates on `@MainActor`.
@MainActor
public final class VisionPosePipeline: VisionPoseStreaming {
    public private(set) var isRunning: Bool = false
    public private(set) var thermalMode: CameraThermalMode = .nominal12FPS
    public private(set) var activeCameraName: String?
    public private(set) var captureSession: AVCaptureSession?

    /// Complete 15-joint mapping from Apple Vision `VNHumanBodyPoseObservation.JointName`
    /// to `CaliLockCore.BodyJointKey`.
    public nonisolated static let visionJointMapping: [(VNHumanBodyPoseObservation.JointName, BodyJointKey)] = [
        (.nose, .nose),
        (.neck, .neck),
        (.root, .root),
        (.leftShoulder, .leftShoulder),
        (.rightShoulder, .rightShoulder),
        (.leftElbow, .leftElbow),
        (.rightElbow, .rightElbow),
        (.leftWrist, .leftWrist),
        (.rightWrist, .rightWrist),
        (.leftHip, .leftHip),
        (.rightHip, .rightHip),
        (.leftKnee, .leftKnee),
        (.rightKnee, .rightKnee),
        (.leftAnkle, .leftAnkle),
        (.rightAnkle, .rightAnkle)
    ]

    private let videoQueue = DispatchQueue(
        label: "com.saint.calilock.vision.video",
        qos: .userInitiated
    )
    private let sessionQueue = DispatchQueue(
        label: "com.saint.calilock.vision.session",
        qos: .userInitiated
    )

    private var startGeneration: UInt64 = 0
    private var processor: VisionSampleBufferProcessor?
    private var videoOutput: AVCaptureVideoDataOutput?
    private let observerBox = NotificationObserverBox()

    public init() {}

    deinit {
        observerBox.removeObserver()
    }

    // MARK: - VisionPoseStreaming

    public func start(
        spec: VisionPoseSpec,
        preferContinuityCamera: Bool = false,
        onFrame: @escaping @MainActor @Sendable (VisionOverlayFrame) -> Void
    ) async throws {
        if isRunning {
            stop()
        }

        startGeneration &+= 1
        let generation = startGeneration

        let authorized = await ensureCameraAuthorization()
        guard generation == startGeneration else { return }
        guard authorized else {
            throw VisionPipelineError.cameraPermissionDenied
        }

        guard let device = discoverPreferredCamera(preferContinuityCamera: preferContinuityCamera) else {
            throw VisionPipelineError.noCameraAvailable
        }

        let initialThermalState = ProcessInfo.processInfo.thermalState
        let initialThermalMode = FrameRateGovernor.thermalMode(for: initialThermalState)

        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw VisionPipelineError.captureSessionConfigurationFailed(error.localizedDescription)
        }

        let newProcessor = VisionSampleBufferProcessor(
            spec: spec,
            initialThermalState: initialThermalState,
            activeCameraName: device.localizedName,
            onFrame: onFrame
        )

        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw VisionPipelineError.captureSessionConfigurationFailed(
                "Unable to attach camera input '\(device.localizedName)' to capture session."
            )
        }
        session.addInput(input)

        output.alwaysDiscardsLateVideoFrames = true
        if output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            ]
        } else if output.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_32BGRA) {
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
            ]
        }
        output.setSampleBufferDelegate(newProcessor, queue: videoQueue)

        guard session.canAddOutput(output) else {
            output.setSampleBufferDelegate(nil, queue: nil)
            session.commitConfiguration()
            throw VisionPipelineError.captureSessionConfigurationFailed(
                "Unable to attach video frame output to capture session."
            )
        }
        session.addOutput(output)
        session.commitConfiguration()

        self.processor = newProcessor
        self.videoOutput = output
        self.captureSession = session
        self.activeCameraName = device.localizedName
        self.thermalMode = initialThermalMode
        self.isRunning = true

        installThermalStateObserver()

        let sessionBox = UncheckedSendableBox(session)
        await withCheckedContinuation { continuation in
            sessionQueue.async {
                sessionBox.value.startRunning()
                continuation.resume()
            }
        }

        // If stop() or another start() happened while startRunning() was in flight, tear down cleanly.
        if generation != startGeneration {
            let staleBox = UncheckedSendableBox(session)
            sessionQueue.async {
                if staleBox.value.isRunning {
                    staleBox.value.stopRunning()
                }
            }
        }
    }

    public func updateExerciseSpec(_ spec: VisionPoseSpec) {
        processor?.updateExerciseSpec(spec)
    }

    public func resetEvaluator() {
        processor?.resetEvaluator()
    }

    public func stop() {
        startGeneration &+= 1
        observerBox.removeObserver()

        processor?.deactivate()
        processor = nil

        videoOutput?.setSampleBufferDelegate(nil, queue: nil)
        videoOutput = nil

        if let session = captureSession {
            let sessionBox = UncheckedSendableBox(session)
            sessionQueue.async {
                if sessionBox.value.isRunning {
                    sessionBox.value.stopRunning()
                }
            }
        }

        captureSession = nil
        activeCameraName = nil
        isRunning = false
    }

    // MARK: - Pure Triplet & Joint Extraction Helpers

    /// Resolves the 3 normalized `JointPoint` coordinates corresponding to `spec.primaryTriplet`
    /// under `spec.sideSelection` and `spec.minJointConfidence`, matching `PoseAngleEvaluator`'s
    /// visibility and side-selection rules for skeletal overlay rendering.
    public nonisolated static func resolvePrimaryTripletPoints(
        for spec: VisionPoseSpec,
        in frame: PoseFrame
    ) -> [JointPoint] {
        guard spec.primaryTriplet.count == 3 else { return [] }

        func resolveSide(_ side: BodySide) -> (points: [JointPoint], averageConfidence: Double)? {
            guard let a = frame.joint(spec.primaryTriplet[0], side: side),
                  let b = frame.joint(spec.primaryTriplet[1], side: side),
                  let c = frame.joint(spec.primaryTriplet[2], side: side) else {
                return nil
            }

            let minConf = spec.minJointConfidence
            guard a.confidence >= minConf,
                  b.confidence >= minConf,
                  c.confidence >= minConf,
                  a.x.isFinite, a.y.isFinite,
                  b.x.isFinite, b.y.isFinite,
                  c.x.isFinite, c.y.isFinite else {
                return nil
            }

            let avgConf = (a.confidence + b.confidence + c.confidence) / 3.0
            return ([a, b, c], avgConf)
        }

        switch spec.sideSelection {
        case .left:
            return resolveSide(.left)?.points ?? []

        case .right:
            return resolveSide(.right)?.points ?? []

        case .higherConfidence:
            let left = resolveSide(.left)
            let right = resolveSide(.right)
            switch (left, right) {
            case let (l?, r?):
                return l.averageConfidence >= r.averageConfidence ? l.points : r.points
            case let (l?, nil):
                return l.points
            case let (nil, r?):
                return r.points
            case (nil, nil):
                return []
            }

        case .both:
            guard let left = resolveSide(.left),
                  let right = resolveSide(.right) else {
                return []
            }
            return left.averageConfidence >= right.averageConfidence ? left.points : right.points

        case .bilateralAverage:
            let left = resolveSide(.left)
            let right = resolveSide(.right)
            switch (left, right) {
            case let (l?, r?):
                return l.averageConfidence >= r.averageConfidence ? l.points : r.points
            case let (l?, nil):
                return l.points
            case let (nil, r?):
                return r.points
            case (nil, nil):
                return []
            }
        }
    }

    /// Converts a `VNHumanBodyPoseObservation` into a normalized `CaliLockCore.PoseFrame`
    /// covering all 15 anatomical joints in `BodyJointKey`.
    public nonisolated static func makePoseFrame(
        from observation: VNHumanBodyPoseObservation?,
        timestamp: TimeInterval
    ) -> PoseFrame {
        guard let observation,
              let recognizedPoints = try? observation.recognizedPoints(.all) else {
            return PoseFrame(timestamp: timestamp, joints: [:])
        }

        var joints: [BodyJointKey: JointPoint] = [:]
        joints.reserveCapacity(visionJointMapping.count)

        for (visionJoint, bodyJointKey) in visionJointMapping {
            guard let point = recognizedPoints[visionJoint],
                  point.confidence > 0 else {
                continue
            }
            let x = Double(point.location.x)
            let y = Double(point.location.y)
            let confidence = Double(point.confidence)
            guard x.isFinite, y.isFinite, confidence.isFinite else {
                continue
            }

            joints[bodyJointKey] = JointPoint(
                x: min(max(x, 0.0), 1.0),
                y: min(max(y, 0.0), 1.0),
                z: nil,
                confidence: min(max(confidence, 0.0), 1.0)
            )
        }

        return PoseFrame(timestamp: timestamp, joints: joints)
    }

    // MARK: - Camera Permissions, Discovery & Thermal Observation

    private func ensureCameraAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Returns the camera discovery priority order honoring `preferContinuityCamera`.
    public nonisolated static func preferredCameraOrder(preferContinuityCamera: Bool) -> [AVCaptureDevice.DeviceType] {
        preferContinuityCamera
            ? [.continuityCamera, .external, .builtInWideAngleCamera]
            : [.builtInWideAngleCamera, .external, .continuityCamera]
    }

    /// Selects the highest-priority available camera device type according to `preferContinuityCamera`.
    public nonisolated static func selectPreferredCameraDeviceType(
        from available: [AVCaptureDevice.DeviceType],
        preferContinuityCamera: Bool
    ) -> AVCaptureDevice.DeviceType? {
        for deviceType in preferredCameraOrder(preferContinuityCamera: preferContinuityCamera) {
            if available.contains(deviceType) {
                return deviceType
            }
        }
        return available.first
    }

    private func discoverPreferredCamera(preferContinuityCamera: Bool) -> AVCaptureDevice? {
        let deviceTypes: [AVCaptureDevice.DeviceType] = [
            .continuityCamera,
            .external,
            .builtInWideAngleCamera
        ]
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        let discovered = discoverySession.devices
        let connectedDevices = discovered.filter { $0.isConnected && !$0.isSuspended }
        let devices = connectedDevices.isEmpty ? discovered : connectedDevices

        for deviceType in Self.preferredCameraOrder(preferContinuityCamera: preferContinuityCamera) {
            if let match = devices.first(where: { $0.deviceType == deviceType }) {
                return match
            }
        }

        return devices.first ?? AVCaptureDevice.default(for: .video)
    }

    private func installThermalStateObserver() {
        observerBox.removeObserver()
        let token = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let currentThermalState = ProcessInfo.processInfo.thermalState
            Task { @MainActor [weak self] in
                self?.handleThermalStateChange(currentThermalState)
            }
        }
        observerBox.setObserver(token)
    }

    private func handleThermalStateChange(_ state: ProcessInfo.ThermalState) {
        let mode = processor?.updateThermalState(state) ?? FrameRateGovernor.thermalMode(for: state)
        thermalMode = mode
    }
}

// MARK: - Sample Buffer Processor

private final class VisionSampleBufferProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var governor: FrameRateGovernor
    private var evaluator: PoseAngleEvaluator
    private var activeSpec: VisionPoseSpec
    private var isActive: Bool = true
    private let activeCameraName: String?
    private let onFrame: @MainActor @Sendable (VisionOverlayFrame) -> Void
    private let bodyPoseRequest = VNDetectHumanBodyPoseRequest()

    init(
        spec: VisionPoseSpec,
        initialThermalState: ProcessInfo.ThermalState,
        activeCameraName: String?,
        onFrame: @escaping @MainActor @Sendable (VisionOverlayFrame) -> Void
    ) {
        self.governor = FrameRateGovernor(initialThermalState: initialThermalState)
        self.evaluator = PoseAngleEvaluator(spec: spec)
        self.activeSpec = spec
        self.activeCameraName = activeCameraName
        self.onFrame = onFrame
        super.init()
    }

    func updateExerciseSpec(_ spec: VisionPoseSpec) {
        lock.lock()
        activeSpec = spec
        evaluator = PoseAngleEvaluator(spec: spec)
        lock.unlock()
    }

    func resetEvaluator() {
        lock.lock()
        evaluator.reset()
        lock.unlock()
    }

    @discardableResult
    func updateThermalState(_ state: ProcessInfo.ThermalState) -> CameraThermalMode {
        lock.lock()
        let mode = governor.updateThermalState(state)
        lock.unlock()
        return mode
    }

    func deactivate() {
        lock.lock()
        isActive = false
        lock.unlock()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        _ = (output, connection)
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestamp: TimeInterval = (pts.isValid && pts.seconds.isFinite)
            ? pts.seconds
            : ProcessInfo.processInfo.systemUptime

        let admission: (shouldProcess: Bool, currentFPS: Double, thermalMode: CameraThermalMode) = {
            lock.lock()
            defer { lock.unlock() }
            guard isActive else {
                return (false, 0.0, governor.thermalMode)
            }
            let accepted = governor.shouldProcessFrame(at: timestamp)
            return (accepted, governor.currentFPS, governor.thermalMode)
        }()

        guard admission.shouldProcess else { return }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: .up,
            options: [:]
        )

        var observation: VNHumanBodyPoseObservation?
        do {
            try handler.perform([bodyPoseRequest])
            observation = bodyPoseRequest.results?.first
        } catch {
            observation = nil
        }

        let poseFrame = VisionPosePipeline.makePoseFrame(
            from: observation,
            timestamp: timestamp
        )

        let overlayFrame: VisionOverlayFrame? = {
            lock.lock()
            defer { lock.unlock() }
            guard isActive else { return nil }

            let poseResult = evaluator.evaluate(frame: poseFrame)
            let tripletPoints = VisionPosePipeline.resolvePrimaryTripletPoints(
                for: activeSpec,
                in: poseFrame
            )
            let reportedFPS = admission.currentFPS > 0
                ? admission.currentFPS
                : admission.thermalMode.targetFPS

            return VisionOverlayFrame(
                poseFrame: poseFrame,
                poseResult: poseResult,
                primaryTripletPoints: tripletPoints,
                primaryAngleDeg: poseResult.primaryAngleDeg,
                activeFaults: poseResult.activeFaults,
                currentFPS: reportedFPS,
                thermalMode: admission.thermalMode,
                activeCameraName: activeCameraName
            )
        }()

        guard let overlayFrame else { return }
        let callback = onFrame
        Task { @MainActor in
            callback(overlayFrame)
        }
    }
}

// MARK: - Concurrency Helpers

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}

private final class NotificationObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    func setObserver(_ newToken: NSObjectProtocol) {
        lock.lock()
        let oldToken = token
        token = newToken
        lock.unlock()
        if let oldToken {
            NotificationCenter.default.removeObserver(oldToken)
        }
    }

    func removeObserver() {
        lock.lock()
        let existing = token
        token = nil
        lock.unlock()
        if let existing {
            NotificationCenter.default.removeObserver(existing)
        }
    }
}
