import CaliLockCore
import Foundation

/// Scaffold stub for Wave 2 `sensors` worker.
/// Uses `NWBrowser` to discover `_calilock._tcp` endpoints advertised by `CaliLockWatch`
/// and streams 1 Hz `WatchTelemetrySample` packets to `HybridFusionEngine`.
public final class WatchLANReceiver: WatchTelemetryReceiving, @unchecked Sendable {
    public static let bonjourServiceType = "_calilock._tcp"

    public init() {}

    public func start(
        onSample: @escaping @Sendable (WatchTelemetrySample) -> Void,
        onStateChange: @escaping @Sendable (WatchConnectionState) -> Void
    ) {
        _ = onSample
        onStateChange(.searching)
    }

    public func stop() {}
}
