import CaliLockCore
import Foundation
import Observation
#if os(iOS) && canImport(AVFoundation)
import AVFoundation
#endif

/// Where pose frames come from.
public enum PoseSourceMode: String, Sendable, Equatable {
    /// The camera through Vision (device only).
    case camera
    /// ``DemoPoseSource`` at the governed frame rate (simulator, previews, demo launch).
    case demo
    /// A single still frame (screenshots, previews).
    case still
}

/// Live camera capture state surfaced to the Work screen.
public enum CameraStatus: String, Sendable, Equatable {
    case idle
    case starting
    case running
    case permissionDenied
    case unavailable
}

/// Runs `PoseAngleEvaluator` over a stream of frames and publishes the latest overlay for the Work screen.
///
/// Camera frames are governed before Vision inference inside `CameraPosePipeline` (12 FPS, 8 FPS when hot)
/// and bypass `PoseSessionDriver`'s local governor so they are never double-throttled across station transitions.
/// Demo frames pass through the local ``PoseFrameGovernor`` at the same cadence.
@MainActor
@Observable
public final class PoseSessionDriver {
    public private(set) var overlay: PoseOverlayFrame?
    public private(set) var mode: PoseSourceMode
    public private(set) var thermalMode: CameraThermalMode
    public private(set) var exerciseId: String?
    public private(set) var cameraStatus: CameraStatus = .idle
    public private(set) var isUsingFrontCamera: Bool = true
    public private(set) var isSwitchingCamera: Bool = false
    public var onRep: (@MainActor (Double) -> Void)?
    public var onFormFault: (@MainActor (String) -> Void)?
    public var onPoseFrame: (@MainActor (PoseFrameResult) -> Void)?
    public var onCameraStatusChange: (@MainActor (CameraStatus) -> Void)?

    #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
    public var captureSession: AVCaptureSession? { camera?.captureSession }
    #endif

    @ObservationIgnored private var evaluator: PoseAngleEvaluator?
    @ObservationIgnored private var spec: VisionPoseSpec?
    @ObservationIgnored private var governor: PoseFrameGovernor
    @ObservationIgnored private let demoTaskBox = DriverTaskBox()
    @ObservationIgnored private let thermalObserverBox = DriverObserverBox()
    @ObservationIgnored private let catalog: CalisthenicsCatalog
    #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
    @ObservationIgnored private var camera: CameraPosePipeline?
    #endif

    public init(mode: PoseSourceMode, catalog: CalisthenicsCatalog) {
        self.mode = mode
        self.catalog = catalog
        let initialGovernor = PoseFrameGovernor(thermalState: ProcessInfo.processInfo.thermalState)
        self.governor = initialGovernor
        self.thermalMode = initialGovernor.thermalMode
        observeThermalState()
    }

    deinit {
        demoTaskBox.cancel()
        thermalObserverBox.clear()
    }

    /// Starts (or switches) tracking for `exerciseId`.
    public func start(exerciseId: String) {
        guard let exercise = catalog.exercise(withID: exerciseId) else { return }
        self.exerciseId = exerciseId
        spec = exercise.visionSpec
        evaluator = PoseAngleEvaluator(spec: exercise.visionSpec)
        governor.reset()
        overlay = nil

        if mode == .still && exercise.visionSpec.primaryTriplet != [.hip, .knee, .ankle] {
            demoTaskBox.cancel()
            return
        }

        switch mode {
        case .still:
            ingest(DemoPoseSource.squatFrame(kneeAngleDeg: 92, timestamp: 0))
        case .demo:
            if exercise.visionSpec.primaryTriplet == [.hip, .knee, .ankle] {
                startDemoLoop()
            } else {
                demoTaskBox.cancel()
            }
        case .camera:
            startCamera()
        }
    }

    public func stop() {
        demoTaskBox.cancel()
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        camera?.stop()
        camera = nil
        #endif
        isSwitchingCamera = false
        updateCameraStatus(.idle)
    }

    public func flipCamera() {
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        guard let camera else { return }
        camera.flipCamera()
        #endif
    }

    public func updateThermalState(_ state: ProcessInfo.ThermalState) {
        thermalMode = governor.updateThermalState(state)
    }

    /// Evaluates one frame if the governor admits it; returns the overlay produced, if any.
    @discardableResult
    public func ingest(_ frame: PoseFrame) -> PoseOverlayFrame? {
        guard mode == .still || governor.shouldProcessFrame(at: frame.timestamp) else { return nil }
        let fps = governor.currentFPS > 0 ? governor.currentFPS : governor.thermalMode.targetFPS
        return evaluateAndPublish(frame, fps: fps, thermalMode: governor.thermalMode)
    }

    /// Evaluates a camera frame already governed before Vision inference, avoiding double-throttling.
    @discardableResult
    func ingestCameraFrame(_ frame: PoseFrame, fps: Double, thermalMode: CameraThermalMode) -> PoseOverlayFrame? {
        self.thermalMode = thermalMode
        return evaluateAndPublish(frame, fps: fps, thermalMode: thermalMode)
    }

    private func evaluateAndPublish(
        _ frame: PoseFrame,
        fps: Double,
        thermalMode: CameraThermalMode
    ) -> PoseOverlayFrame? {
        guard var evaluator, let spec else { return nil }
        let result = evaluator.evaluate(frame: frame)
        self.evaluator = evaluator
        let overlay = PoseOverlayFrame(
            poseFrame: frame,
            result: result,
            tripletPoints: PoseOverlayFrame.tripletPoints(for: spec, in: frame),
            fps: fps,
            thermalMode: thermalMode
        )
        self.overlay = overlay
        onPoseFrame?(result)
        if result.repIncremented {
            onRep?(result.activeFaults.isEmpty ? max(0.6, result.frameQualityScore) : 0.6)
        }
        if let firstFault = result.activeFaults.first {
            onFormFault?(firstFault.faultCue)
        }
        return overlay
    }

    private func observeThermalState() {
        let observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let state = ProcessInfo.processInfo.thermalState
            Task { @MainActor [weak self] in
                self?.updateThermalState(state)
            }
        }
        thermalObserverBox.set(observer)
    }

    private func startDemoLoop() {
        demoTaskBox.replace(with: Task { [weak self] in
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self else { break }
                let t = ProcessInfo.processInfo.systemUptime - start
                self.ingest(DemoPoseSource.frame(at: t))
                try? await Task.sleep(for: .milliseconds(40))
            }
        })
    }

    private func startCamera() {
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        if camera == nil {
            camera = CameraPosePipeline(
                onStatusChange: { [weak self] status in
                    self?.updateCameraStatus(status)
                },
                onPositionChange: { [weak self] isFront in
                    self?.isUsingFrontCamera = isFront
                },
                onSwitchingChange: { [weak self] switching in
                    self?.isSwitchingCamera = switching
                },
                onFrame: { [weak self] frame, fps, thermalMode in
                    self?.ingestCameraFrame(frame, fps: fps, thermalMode: thermalMode)
                }
            )
            isUsingFrontCamera = camera?.isUsingFrontCamera ?? true
        }
        camera?.start()
        #else
        mode = .demo
        updateCameraStatus(.unavailable)
        startDemoLoop()
        #endif
    }

    private func updateCameraStatus(_ status: CameraStatus) {
        guard cameraStatus != status else { return }
        cameraStatus = status
        onCameraStatusChange?(status)
    }
}

private final class DriverTaskBox: @unchecked Sendable {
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

private final class DriverObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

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
