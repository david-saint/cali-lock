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
/// Frames pass through ``PoseFrameGovernor`` (12 FPS, 8 FPS when hot) whatever their source, so the demo
/// exercises exactly the cadence the camera does.
@MainActor
@Observable
public final class PoseSessionDriver {
    public private(set) var overlay: PoseOverlayFrame?
    public private(set) var mode: PoseSourceMode
    public private(set) var thermalMode: CameraThermalMode = .nominal12FPS
    public private(set) var exerciseId: String?
    public var onRep: (@MainActor (Double) -> Void)?

    @ObservationIgnored private var evaluator: PoseAngleEvaluator?
    @ObservationIgnored private var spec: VisionPoseSpec?
    @ObservationIgnored private var governor = PoseFrameGovernor()
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    @ObservationIgnored private let catalog: CalisthenicsCatalog
    #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
    @ObservationIgnored private var camera: CameraPosePipeline?
    #endif

    public init(mode: PoseSourceMode, catalog: CalisthenicsCatalog) {
        self.mode = mode
        self.catalog = catalog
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
            demoTask?.cancel()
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
        demoTask?.cancel()
        demoTask = nil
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
        guard var evaluator, let spec else { return nil }
        guard mode == .still || governor.shouldProcessFrame(at: frame.timestamp) else { return nil }
        let result = evaluator.evaluate(frame: frame)
        self.evaluator = evaluator
        let overlay = PoseOverlayFrame(
            poseFrame: frame,
            result: result,
            tripletPoints: PoseOverlayFrame.tripletPoints(for: spec, in: frame),
            fps: governor.currentFPS > 0 ? governor.currentFPS : governor.thermalMode.targetFPS,
            thermalMode: governor.thermalMode
        )
        self.overlay = overlay
        if result.repIncremented {
            onRep?(result.activeFaults.isEmpty ? max(0.6, result.frameQualityScore) : 0.6)
        }
        return overlay
    }

    private func startDemoLoop() {
        demoTask?.cancel()
        demoTask = Task { [weak self] in
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let t = ProcessInfo.processInfo.systemUptime - start
                self?.ingest(DemoPoseSource.frame(at: t))
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func startCamera(spec: VisionPoseSpec) {
        #if os(iOS) && canImport(AVFoundation) && canImport(Vision)
        if camera == nil {
            camera = CameraPosePipeline { [weak self] frame in
                self?.ingest(frame)
            }
        }
        camera?.start()
        #else
        mode = .demo
        startDemoLoop()
        #endif
    }
}
