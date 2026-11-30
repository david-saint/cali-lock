import CaliLockCore
import Foundation
import Observation

/// Where pose frames come from.
public enum PoseSourceMode: String, Sendable, Equatable {
    /// The front camera through Vision (device only).
    case camera
    /// ``DemoPoseSource`` at the governed frame rate (simulator, previews, demo launch).
    case demo
    /// A single still frame (screenshots, previews).
    case still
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
    public var onRep: (@MainActor (Double) -> Void)?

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

        // The synthetic source only knows a squat; never draw it over a different movement.
        if mode != .camera && exercise.visionSpec.primaryTriplet != [.hip, .knee, .ankle] {
            demoTaskBox.cancel()
            return
        }

        switch mode {
        case .still:
            ingest(DemoPoseSource.squatFrame(kneeAngleDeg: 92, timestamp: 0))
        case .demo:
            startDemoLoop()
        case .camera:
            startCamera(spec: exercise.visionSpec)
        }
    }

    public func stop() {
        demoTaskBox.cancel()
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        camera?.stop()
        camera = nil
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
        if result.repIncremented {
            onRep?(result.activeFaults.isEmpty ? max(0.6, result.frameQualityScore) : 0.6)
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

    private func startCamera(spec: VisionPoseSpec) {
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        if camera == nil {
            camera = CameraPosePipeline { [weak self] frame, fps, thermalMode in
                self?.ingestCameraFrame(frame, fps: fps, thermalMode: thermalMode)
            }
        }
        camera?.start()
        #else
        mode = .demo
        startDemoLoop()
        #endif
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
