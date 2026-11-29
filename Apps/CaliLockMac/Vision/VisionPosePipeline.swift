import AVFoundation
import CaliLockCore
import Foundation

/// Scaffold stub for Wave 2 `sensors` worker.
/// Captures 720p webcam / Continuity Camera frames at 12 FPS (throttled to 8 FPS under thermal stress)
/// and runs `DetectHumanBodyPoseRequest` into `PoseAngleEvaluator`.
@MainActor
public final class VisionPosePipeline: VisionPoseStreaming {
    public private(set) var isRunning: Bool = false
    public private(set) var thermalMode: CameraThermalMode = .nominal12FPS
    public private(set) var activeCameraName: String?
    public private(set) var captureSession: AVCaptureSession?

    public init() {}

    public func start(
        spec: VisionPoseSpec,
        preferContinuityCamera: Bool = false,
        onFrame: @escaping @MainActor @Sendable (VisionOverlayFrame) -> Void
    ) async throws {
        _ = (spec, preferContinuityCamera, onFrame)
        isRunning = true
    }

    public func updateExerciseSpec(_ spec: VisionPoseSpec) {
        _ = spec
    }

    public func resetEvaluator() {}

    public func stop() {
        isRunning = false
    }
}
