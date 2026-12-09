import CaliLockCore
import Foundation
import Network
#if os(watchOS)
import WatchKit
#endif

// MARK: - Transport Fallback Decision State Machine

/// Pure state machine governing automatic switching between direct Bonjour LAN (`_calilock._tcp`)
/// and HealthKit Workout Mirroring fallback when Apple Watch is away from Wi-Fi / Mac LAN.
public struct WatchTransportRouteStateMachine: Sendable, Equatable {
    public private(set) var isRunning: Bool = false
    public private(set) var isListenerReady: Bool = false
    public private(set) var readyLANPeerCount: Int = 0
    public private(set) var isMirroringFallbackActive: Bool = false
    public private(set) var mirroringFallbackReason: String?
    public private(set) var lastListenerError: String?

    public init() {}

    public var currentRoute: WatchTransportRoute {
        guard isRunning else { return .idle }
        if readyLANPeerCount > 0 {
            return .directLAN(peerCount: readyLANPeerCount)
        }
        if isMirroringFallbackActive {
            return .healthKitMirroringFallback(
                reason: mirroringFallbackReason ?? "Local network unavailable"
            )
        }
        if let error = lastListenerError, !isListenerReady {
            return .failed(error)
        }
        return .advertisingLAN
    }

    public mutating func start() -> WatchTransportRoute {
        isRunning = true
        isListenerReady = false
        readyLANPeerCount = 0
        isMirroringFallbackActive = false
        mirroringFallbackReason = nil
        lastListenerError = nil
        return currentRoute
    }

    public mutating func markListenerReady() -> WatchTransportRoute {
        guard isRunning else { return .idle }
        isListenerReady = true
        lastListenerError = nil
        return currentRoute
    }

    public mutating func markListenerFailed(_ message: String) -> WatchTransportRoute {
        guard isRunning else { return .idle }
        isListenerReady = false
        lastListenerError = message
        return currentRoute
    }

    public mutating func updateReadyLANPeerCount(_ count: Int) -> WatchTransportRoute {
        guard isRunning else { return .idle }
        readyLANPeerCount = max(0, count)
        if readyLANPeerCount > 0 {
            // Direct LAN takes priority immediately when an authenticated Mac connects.
            isMirroringFallbackActive = false
            mirroringFallbackReason = nil
            lastListenerError = nil
        }
        return currentRoute
    }

    public mutating func activateMirroringFallback(reason: String) -> WatchTransportRoute {
        guard isRunning else { return .idle }
        guard readyLANPeerCount == 0 else { return currentRoute }
        isMirroringFallbackActive = true
        mirroringFallbackReason = reason
        return currentRoute
    }

    public mutating func deactivateMirroringFallback() -> WatchTransportRoute {
        isMirroringFallbackActive = false
        mirroringFallbackReason = nil
        return currentRoute
    }

    public mutating func stop() -> WatchTransportRoute {
        isRunning = false
        isListenerReady = false
        readyLANPeerCount = 0
        isMirroringFallbackActive = false
        mirroringFallbackReason = nil
        lastListenerError = nil
        return .idle
    }
}

// MARK: - Internal Peer Channel Seam for Deterministic Testing

internal protocol LANPeerChannel: AnyObject, Sendable {
    func send(
        data: Data,
        completion: @escaping @Sendable ((any Error)?) -> Void
    )
    func cancelChannel()
}

private final class NWConnectionPeerChannel: LANPeerChannel, @unchecked Sendable {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func send(
        data: Data,
        completion: @escaping @Sendable ((any Error)?) -> Void
    ) {
        connection.send(
            content: data,
            completion: .contentProcessed { error in
                completion(error)
            }
        )
    }

    func cancelChannel() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}

// MARK: - Bonjour Direct LAN Streamer with TLS-PSK & HealthKit Mirroring Fallback

/// Advertises `_calilock._tcp` (`includePeerToPeer = true`) via `NWListener` using mutually
/// authenticated TLS-PSK encryption (`WatchLANSecurity`) so only a paired `CaliLockMac` instance
/// can connect and receive 1 Hz biometric telemetry.
///
/// Security & reliability invariants:
/// - **Fail-closed when unpaired:** Never opens a plaintext/unauthenticated TCP listener. When no
///   `WatchLANPairingCredential` is available, automatically routes over encrypted Apple Watch
///   HealthKit Workout Mirroring fallback instead.
/// - **Bounded peers & handshake eviction:** Caps active/pending peers via `maxConcurrentPeers`
///   and `NWListener.newConnectionLimit`, and evicts connections that stall before completing the
///   TLS-PSK handshake within `peerHandshakeTimeoutSeconds`.
/// - **Epoch-safe mirroring fallback:** Tracks both session `generation` and `mirroringEpoch` so
///   stale async mirroring tasks can never clobber in-flight guards or overlap sends across
///   `start()`/`stop()` or LAN disconnect/reconnect cycles.
/// - **Fresh-only sample replay:** Caches the latest sample with a monotonic timestamp and only
///   replays it within `latestSampleMaxAgeSeconds` (`4.0 s` default); cleared explicitly on pause
///   or hard-stale HR cutoffs.
/// - **Non-deadlocking callbacks:** Delivers `onRouteChange` exclusively on a dedicated callback
///   queue so observers may safely query synchronous diagnostics without re-entrancy deadlocks.
public final class MacBonjourStreamer: WatchTelemetryStreaming, @unchecked Sendable {
    public static let bonjourServiceType = WatchTelemetryPacketEncoder.bonjourServiceType
    public static let pairingRequiredMessage = "Pair Mac code to enable direct LAN"
    public static let defaultFallbackDelaySeconds: TimeInterval = 5.0
    public static let defaultListenerRetrySeconds: TimeInterval = 10.0
    public static let defaultMaxConcurrentPeers = 2
    public static let defaultPeerHandshakeTimeoutSeconds: TimeInterval = 5.0
    public static let defaultLatestSampleMaxAgeSeconds: TimeInterval = 4.0
    public static let maxInFlightWritesPerPeer = 4

    private struct PeerSession {
        let id: UUID
        let channel: any LANPeerChannel
        var isReady: Bool = false
        var inFlightWrites: Int = 0
        var handshakeTimeoutItem: DispatchWorkItem?
        /// Reassembles session cues the Mac sends back on this connection.
        var inbound = WatchLinkLineBuffer()
    }

    private struct CachedSample {
        let sample: WatchTelemetrySample
        let monotonicTimestamp: TimeInterval
    }

    private let serviceType: String
    private let serviceName: String
    private let fixedPort: NWEndpoint.Port?
    private let lanFallbackDelaySeconds: TimeInterval
    private let listenerRetrySeconds: TimeInterval
    private let maxConcurrentPeers: Int
    private let peerHandshakeTimeoutSeconds: TimeInterval
    private let latestSampleMaxAgeSeconds: TimeInterval
    private let pairingProvider: any WatchLANPairingProviding
    private let monotonicNow: @Sendable () -> TimeInterval

    private let queue = DispatchQueue(
        label: "com.saint.calilock.watch.bonjour.streamer",
        qos: .userInitiated
    )
    private let callbackQueue = DispatchQueue(
        label: "com.saint.calilock.watch.bonjour.callbacks",
        qos: .userInitiated
    )

    // All mutable properties below are accessed exclusively on `queue`.
    private var explicitPairingCredential: WatchLANPairingCredential?
    private var generation: UInt64 = 0
    private var mirroringEpoch: UInt64 = 0
    private var routeMachine = WatchTransportRouteStateMachine()
    private var lastEmittedRoute: WatchTransportRoute?
    private var onRouteChange: (@Sendable (WatchTransportRoute) -> Void)?
    /// Receives Mac session cues. Survives `start()`/`stop()`; replaced only by `setLinkHandler(_:)`.
    private var onCue: (@Sendable (WatchSessionCue) -> Void)?
    private var commandsSent: Int = 0
    private var cuesReceived: Int = 0
    private var mirroringFallback: (any WorkoutMirroringTransport)?
    private var isMirroringStartInFlight: Bool = false
    private var isMirrorSendInFlight: Bool = false
    private var pendingMirrorPayload: Data?

    private var listener: NWListener?
    private var peers: [UUID: PeerSession] = [:]
    private var fallbackTimer: DispatchWorkItem?
    private var listenerRetryTimer: DispatchWorkItem?
    private var latestSample: CachedSample?

    private var currentListeningPort: UInt16?
    private var lanPacketsSent: Int = 0
    private var mirroredPacketsSent: Int = 0
    private var droppedPackets: Int = 0
    private var rejectedOverflowPeerCount: Int = 0
    private var timedOutHandshakePeerCount: Int = 0

    public init(
        serviceName: String? = nil,
        serviceType: String = MacBonjourStreamer.bonjourServiceType,
        port: UInt16? = nil,
        lanFallbackDelaySeconds: TimeInterval = MacBonjourStreamer.defaultFallbackDelaySeconds,
        listenerRetrySeconds: TimeInterval = MacBonjourStreamer.defaultListenerRetrySeconds,
        maxConcurrentPeers: Int = MacBonjourStreamer.defaultMaxConcurrentPeers,
        peerHandshakeTimeoutSeconds: TimeInterval = MacBonjourStreamer.defaultPeerHandshakeTimeoutSeconds,
        latestSampleMaxAgeSeconds: TimeInterval = MacBonjourStreamer.defaultLatestSampleMaxAgeSeconds,
        pairingCredential: WatchLANPairingCredential? = nil,
        pairingProvider: (any WatchLANPairingProviding)? = nil,
        monotonicNow: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.serviceName = serviceName ?? Self.defaultDeviceServiceName()
        self.serviceType = serviceType
        self.fixedPort = port.flatMap { NWEndpoint.Port(rawValue: $0) }
        self.lanFallbackDelaySeconds = max(0.05, lanFallbackDelaySeconds)
        self.listenerRetrySeconds = max(0.5, listenerRetrySeconds)
        self.maxConcurrentPeers = max(1, maxConcurrentPeers)
        self.peerHandshakeTimeoutSeconds = max(0.05, peerHandshakeTimeoutSeconds)
        self.latestSampleMaxAgeSeconds = max(0.25, latestSampleMaxAgeSeconds)
        self.explicitPairingCredential = pairingCredential
        self.pairingProvider = pairingProvider ?? KeychainWatchLANPairingStore()
        self.monotonicNow = monotonicNow
    }

    deinit {
        fallbackTimer?.cancel()
        listenerRetryTimer?.cancel()
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        for peer in peers.values {
            peer.handshakeTimeoutItem?.cancel()
            peer.channel.cancelChannel()
        }
    }

    // MARK: - Diagnostics Snapshots

    /// Current TCP port bound by `NWListener`, once ready.
    public var listeningPort: UInt16? {
        queue.sync { currentListeningPort }
    }

    /// Snapshot of current delivery counters for diagnostics and testing.
    public var deliveryStats: (lanSent: Int, mirroredSent: Int, dropped: Int) {
        queue.sync { (lanPacketsSent, mirroredPacketsSent, droppedPackets) }
    }

    /// Snapshot of security eviction counters (overflow peer rejections & stalled handshake evictions).
    public var securityStats: (rejectedOverflowPeers: Int, timedOutHandshakes: Int, trackedPeers: Int) {
        queue.sync { (rejectedOverflowPeerCount, timedOutHandshakePeerCount, peers.count) }
    }

    /// Session link counters: commands written to ready Mac peers and valid cues received.
    public var linkStats: (commandsSent: Int, cuesReceived: Int) {
        queue.sync { (commandsSent, cuesReceived) }
    }

    /// Current transport route snapshot.
    public var currentRoute: WatchTransportRoute {
        queue.sync { routeMachine.currentRoute }
    }

    /// Returns `true` when a TLS-PSK pairing credential is available for direct LAN streaming.
    public var hasPairingCredential: Bool {
        queue.sync { resolvePairingCredentialLocked() != nil }
    }

    // MARK: - Internal Test Injection Seams

    /// Registers a synthetic peer channel through the same capacity limit and handshake timeout path
    /// as live `NWConnection` peers. Returns `nil` if rejected due to `maxConcurrentPeers`.
    internal func attachPendingSyntheticPeerForTesting(_ channel: any LANPeerChannel) -> UUID? {
        queue.sync {
            guard routeMachine.isRunning else {
                channel.cancelChannel()
                return nil
            }
            return registerPeerChannelLocked(channel, generation: generation)
        }
    }

    /// Promotes a previously registered pending synthetic peer to `.ready`.
    internal func markSyntheticPeerReadyForTesting(_ peerID: UUID) {
        queue.sync {
            guard routeMachine.isRunning else { return }
            markPeerReadyLocked(peerID: peerID, generation: generation)
        }
    }

    /// Registers a synthetic peer and immediately transitions it to `.ready` if admitted by `maxConcurrentPeers`.
    @discardableResult
    internal func attachSyntheticPeerForTesting(_ channel: any LANPeerChannel) -> UUID? {
        queue.sync {
            guard routeMachine.isRunning else {
                channel.cancelChannel()
                return nil
            }
            guard let peerID = registerPeerChannelLocked(channel, generation: generation) else {
                return nil
            }
            markPeerReadyLocked(peerID: peerID, generation: generation)
            return peerID
        }
    }

    /// Feeds bytes as if the Mac had written them on `peerID`'s connection.
    internal func injectInboundDataForTesting(_ data: Data, from peerID: UUID) {
        queue.sync {
            guard routeMachine.isRunning else { return }
            ingestInboundLocked(data, from: peerID)
        }
    }

    /// Simulates closure/drop of a synthetic peer channel on the streamer's serial queue.
    internal func detachSyntheticPeerForTesting(_ peerID: UUID) {
        queue.sync {
            guard routeMachine.isRunning else { return }
            removePeerLocked(peerID: peerID, generation: generation)
        }
    }

    // MARK: - WatchTelemetryStreaming

    public func start(
        mirroringFallback: (any WorkoutMirroringTransport)? = nil,
        onRouteChange: @escaping @Sendable (WatchTransportRoute) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked(emitIdle: false)

            self.generation &+= 1
            self.mirroringEpoch &+= 1
            let activeGeneration = self.generation
            self.mirroringFallback = mirroringFallback
            self.onRouteChange = onRouteChange
            self.lastEmittedRoute = nil
            self.latestSample = nil
            self.lanPacketsSent = 0
            self.mirroredPacketsSent = 0
            self.droppedPackets = 0
            self.rejectedOverflowPeerCount = 0
            self.timedOutHandshakePeerCount = 0

            let route = self.routeMachine.start()
            self.emitRouteIfChangedLocked(route)

            guard let credential = self.resolvePairingCredentialLocked() else {
                // Fail closed: never expose biometrics over an unauthenticated plaintext listener.
                if self.mirroringFallback != nil {
                    self.activateMirroringFallbackNowLocked(
                        generation: activeGeneration,
                        reason: Self.pairingRequiredMessage
                    )
                } else {
                    let failedRoute = self.routeMachine.markListenerFailed(Self.pairingRequiredMessage)
                    self.emitRouteIfChangedLocked(failedRoute)
                }
                return
            }

            self.startListenerLocked(credential: credential, generation: activeGeneration)
            self.scheduleFallbackTimerLocked(
                generation: activeGeneration,
                reason: "Mac not found on local network"
            )
        }
    }

    public func publish(_ sample: WatchTelemetrySample) {
        queue.async { [weak self] in
            guard let self, self.routeMachine.isRunning else { return }

            let ndjsonLine: Data
            let mirrorPayload: Data
            do {
                ndjsonLine = try WatchTelemetryPacketEncoder.encodeNDJSONLine(sample)
                mirrorPayload = try WatchTelemetryPacketEncoder.encodeMirrorPayload(sample)
            } catch {
                self.droppedPackets += 1
                return
            }

            self.latestSample = CachedSample(
                sample: sample,
                monotonicTimestamp: self.monotonicNow()
            )
            let activeGeneration = self.generation

            let readyPeers = self.peers.values.filter(\.isReady)
            if !readyPeers.isEmpty {
                for peer in readyPeers {
                    self.sendLineLocked(ndjsonLine, to: peer.id, generation: activeGeneration)
                }
                return
            }

            if self.routeMachine.isMirroringFallbackActive, self.mirroringFallback != nil {
                self.enqueueMirrorSendLocked(payload: mirrorPayload, generation: activeGeneration)
            }
        }
    }

    public func clearLatestSample() {
        queue.async { [weak self] in
            self?.latestSample = nil
        }
    }

    // MARK: - Session Link

    public func setLinkHandler(_ onCue: (@Sendable (WatchSessionCue) -> Void)?) {
        queue.async { [weak self] in
            self?.onCue = onCue
        }
    }

    /// Sends a user action to every ready Mac peer. Commands never travel over the mirroring fallback (the Mac
    /// can't receive them there), so with no LAN peer the command is dropped and counted.
    public func send(_ command: WatchSessionCommand) {
        queue.async { [weak self] in
            guard let self, self.routeMachine.isRunning else { return }
            guard let line = try? WatchLinkCodec.encodeLine(command) else {
                self.droppedPackets += 1
                return
            }
            let readyPeers = self.peers.values.filter(\.isReady)
            guard !readyPeers.isEmpty else {
                self.droppedPackets += 1
                return
            }
            for peer in readyPeers {
                self.sendLineLocked(line, to: peer.id, generation: self.generation)
            }
            self.commandsSent += 1
        }
    }

    /// Swaps the mirroring fallback on a running link without restarting the listener, so a Mac that is already
    /// connected stays connected when a workout starts or ends.
    public func setMirroringFallback(_ fallback: (any WorkoutMirroringTransport)?) {
        queue.async { [weak self] in
            guard let self, self.routeMachine.isRunning else { return }
            let activeGeneration = self.generation
            if fallback == nil {
                let wasMirroring = self.routeMachine.isMirroringFallbackActive || self.isMirroringStartInFlight
                self.fallbackTimer?.cancel()
                self.fallbackTimer = nil
                if wasMirroring {
                    self.stopMirroringFallbackLocked()
                    let route = self.routeMachine.deactivateMirroringFallback()
                    self.emitRouteIfChangedLocked(route)
                }
                self.mirroringFallback = nil
                return
            }
            self.mirroringFallback = fallback
            if self.readyPeerCountLocked() == 0 {
                if self.resolvePairingCredentialLocked() == nil {
                    self.activateMirroringFallbackNowLocked(generation: activeGeneration, reason: Self.pairingRequiredMessage)
                } else {
                    self.scheduleFallbackTimerLocked(generation: activeGeneration, reason: "Mac not found on local network")
                }
            }
        }
    }

    public func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        queue.async { [weak self] in
            guard let self else { return }
            self.explicitPairingCredential = credential
            guard self.routeMachine.isRunning else { return }

            let activeGeneration = self.generation
            self.fallbackTimer?.cancel()
            self.fallbackTimer = nil
            self.listenerRetryTimer?.cancel()
            self.listenerRetryTimer = nil
            self.cancelListenerLocked()
            self.cancelAllPeersLocked()

            let updatedRoute = self.routeMachine.updateReadyLANPeerCount(0)
            self.emitRouteIfChangedLocked(updatedRoute)

            guard let resolved = self.resolvePairingCredentialLocked() else {
                if self.mirroringFallback != nil {
                    self.activateMirroringFallbackNowLocked(
                        generation: activeGeneration,
                        reason: Self.pairingRequiredMessage
                    )
                } else {
                    let failedRoute = self.routeMachine.markListenerFailed(Self.pairingRequiredMessage)
                    self.emitRouteIfChangedLocked(failedRoute)
                }
                return
            }

            self.startListenerLocked(credential: resolved, generation: activeGeneration)
            self.scheduleFallbackTimerLocked(
                generation: activeGeneration,
                reason: "Mac not found on local network"
            )
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.teardownLocked(emitIdle: true)
        }
    }

    // MARK: - Network Parameters Matching WatchLANReceiver (TLS-PSK)

    /// Builds mutually authenticated TLS-PSK `NWParameters` matching `CaliLockMac`'s `WatchLANReceiver`.
    public static func makeNetworkParameters(
        credential: WatchLANPairingCredential
    ) -> NWParameters {
        WatchLANSecurity.makeTLSNetworkParameters(credential: credential)
    }

    // MARK: - Listener Lifecycle (`queue`-isolated)

    private func resolvePairingCredentialLocked() -> WatchLANPairingCredential? {
        explicitPairingCredential ?? pairingProvider.loadCredential()
    }

    private func startListenerLocked(
        credential: WatchLANPairingCredential,
        generation: UInt64
    ) {
        guard routeMachine.isRunning, generation == self.generation else { return }

        cancelListenerLocked()

        let newListener: NWListener
        do {
            let parameters = Self.makeNetworkParameters(credential: credential)
            if let fixedPort {
                newListener = try NWListener(using: parameters, on: fixedPort)
            } else {
                newListener = try NWListener(using: parameters)
            }
        } catch {
            let message = error.localizedDescription
            let route = routeMachine.markListenerFailed(message)
            emitRouteIfChangedLocked(route)
            activateMirroringFallbackNowLocked(
                generation: generation,
                reason: "Local network listener unavailable"
            )
            scheduleListenerRetryLocked(generation: generation)
            return
        }

        // Keep NWListener's default infinite connection limit: `newConnectionLimit` is a decrementing
        // lifetime budget rather than a concurrent-peer cap, so setting it to `maxConcurrentPeers` would
        // permanently stop accepting connections after that many total peers. Concurrent peers are capped
        // in `registerPeerChannelLocked` instead.
        newListener.service = NWListener.Service(
            name: serviceName,
            type: serviceType,
            domain: nil
        )

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self,
                  let newListener,
                  self.routeMachine.isRunning,
                  generation == self.generation,
                  self.listener === newListener else {
                return
            }

            switch state {
            case .ready:
                self.currentListeningPort = newListener.port?.rawValue
                let route = self.routeMachine.markListenerReady()
                self.emitRouteIfChangedLocked(route)

            case .waiting(let error):
                self.currentListeningPort = nil
                if self.readyPeerCountLocked() == 0 {
                    self.activateMirroringFallbackNowLocked(
                        generation: generation,
                        reason: "Waiting for Wi-Fi (\(error.localizedDescription))"
                    )
                }

            case .failed(let error):
                self.cancelListenerLocked()
                let route = self.routeMachine.markListenerFailed(error.localizedDescription)
                self.emitRouteIfChangedLocked(route)
                if self.readyPeerCountLocked() == 0 {
                    self.activateMirroringFallbackNowLocked(
                        generation: generation,
                        reason: "Local network unavailable"
                    )
                }
                self.scheduleListenerRetryLocked(generation: generation)

            case .setup, .cancelled:
                break

            @unknown default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            guard let self, self.routeMachine.isRunning, generation == self.generation else {
                connection.cancel()
                return
            }
            self.acceptPeerLocked(connection, generation: generation)
        }

        listener = newListener
        newListener.start(queue: queue)
    }

    private func registerPeerChannelLocked(
        _ channel: any LANPeerChannel,
        generation: UInt64
    ) -> UUID? {
        guard peers.count < maxConcurrentPeers else {
            rejectedOverflowPeerCount += 1
            channel.cancelChannel()
            return nil
        }

        let peerID = UUID()
        let timeoutItem = DispatchWorkItem { [weak self] in
            guard let self,
                  self.routeMachine.isRunning,
                  generation == self.generation,
                  let peer = self.peers[peerID],
                  !peer.isReady else {
                return
            }
            self.timedOutHandshakePeerCount += 1
            self.removePeerLocked(peerID: peerID, generation: generation)
        }

        peers[peerID] = PeerSession(
            id: peerID,
            channel: channel,
            isReady: false,
            inFlightWrites: 0,
            handshakeTimeoutItem: timeoutItem
        )
        queue.asyncAfter(deadline: .now() + peerHandshakeTimeoutSeconds, execute: timeoutItem)
        return peerID
    }

    private func acceptPeerLocked(_ connection: NWConnection, generation: UInt64) {
        let channel = NWConnectionPeerChannel(connection: connection)
        guard let peerID = registerPeerChannelLocked(channel, generation: generation) else {
            return
        }

        connection.stateUpdateHandler = { [weak self, weak channel] state in
            guard let self,
                  let channel,
                  self.routeMachine.isRunning,
                  generation == self.generation,
                  self.peers[peerID]?.channel === channel else {
                return
            }

            switch state {
            case .ready:
                // Only reached after mutual TLS-PSK handshake succeeds.
                self.markPeerReadyLocked(peerID: peerID, generation: generation)
                self.monitorPeerClosureLocked(peerID: peerID, channel: channel, generation: generation)

            case .failed, .cancelled:
                self.removePeerLocked(peerID: peerID, generation: generation)

            case .waiting:
                // Drop stalled connections (either post-ready stalls or failed TLS routes).
                self.removePeerLocked(peerID: peerID, generation: generation)

            case .setup, .preparing:
                break

            @unknown default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func markPeerReadyLocked(peerID: UUID, generation: UInt64) {
        guard var peer = peers[peerID] else { return }
        peer.handshakeTimeoutItem?.cancel()
        peer.handshakeTimeoutItem = nil
        peer.isReady = true
        peers[peerID] = peer

        fallbackTimer?.cancel()
        fallbackTimer = nil

        let wasMirroring = routeMachine.isMirroringFallbackActive || isMirroringStartInFlight
        let route = routeMachine.updateReadyLANPeerCount(readyPeerCountLocked())
        emitRouteIfChangedLocked(route)

        if wasMirroring {
            stopMirroringFallbackLocked()
        }

        // Immediately push the freshest sample only if still within the freshness window.
        if let latest = freshLatestSampleLocked(),
           let lineData = try? WatchTelemetryPacketEncoder.encodeNDJSONLine(latest) {
            sendLineLocked(lineData, to: peerID, generation: generation)
        }
    }

    private func monitorPeerClosureLocked(
        peerID: UUID,
        channel: NWConnectionPeerChannel,
        generation: UInt64
    ) {
        channel.connection.receive(minimumIncompleteLength: 1, maximumLength: WatchLinkCodec.maxLineBytes) { [weak self, weak channel] data, _, isComplete, error in
            guard let self,
                  let channel,
                  self.routeMachine.isRunning,
                  generation == self.generation,
                  self.peers[peerID]?.channel === channel else {
                return
            }

            if let data, !data.isEmpty {
                self.ingestInboundLocked(data, from: peerID)
            }

            if error != nil || isComplete {
                self.removePeerLocked(peerID: peerID, generation: generation)
                return
            }

            self.monitorPeerClosureLocked(peerID: peerID, channel: channel, generation: generation)
        }
    }

    /// Frames bytes from a ready, authenticated Mac peer and delivers valid session cues. Anything else the Mac
    /// writes (unknown kinds, malformed lines, samples or commands echoed back) is ignored.
    private func ingestInboundLocked(_ data: Data, from peerID: UUID) {
        guard var peer = peers[peerID], peer.isReady else { return }
        let lines = peer.inbound.append(data)
        peers[peerID] = peer
        for line in lines {
            guard case .cue(let cue)? = try? WatchLinkCodec.decodeLine(line) else { continue }
            cuesReceived += 1
            if let handler = onCue {
                callbackQueue.async {
                    handler(cue)
                }
            }
        }
    }

    private func sendLineLocked(_ lineData: Data, to peerID: UUID, generation: UInt64) {
        guard var peer = peers[peerID], peer.isReady else { return }

        if peer.inFlightWrites >= Self.maxInFlightWritesPerPeer {
            // Peer socket is stalled; drop this tick rather than queuing unbounded memory.
            droppedPackets += 1
            return
        }

        peer.inFlightWrites += 1
        peers[peerID] = peer
        let channel = peer.channel

        channel.send(data: lineData) { [weak self, weak channel] error in
            guard let self, let channel else { return }
            self.queue.async { [weak self, weak channel] in
                guard let self,
                      let channel,
                      self.routeMachine.isRunning,
                      generation == self.generation,
                      self.peers[peerID]?.channel === channel else {
                    return
                }

                if var currentPeer = self.peers[peerID] {
                    currentPeer.inFlightWrites = max(0, currentPeer.inFlightWrites - 1)
                    self.peers[peerID] = currentPeer
                }

                if error != nil {
                    self.removePeerLocked(peerID: peerID, generation: generation)
                } else {
                    self.lanPacketsSent += 1
                }
            }
        }
    }

    private func removePeerLocked(peerID: UUID, generation: UInt64) {
        guard let removed = peers.removeValue(forKey: peerID) else { return }
        removed.handshakeTimeoutItem?.cancel()
        removed.channel.cancelChannel()

        let remainingReady = readyPeerCountLocked()
        let route = routeMachine.updateReadyLANPeerCount(remainingReady)
        emitRouteIfChangedLocked(route)

        if remainingReady == 0, routeMachine.isRunning {
            scheduleFallbackTimerLocked(
                generation: generation,
                reason: "Mac disconnected from local network"
            )
        }
    }

    private func cancelAllPeersLocked() {
        for peer in peers.values {
            peer.handshakeTimeoutItem?.cancel()
            peer.channel.cancelChannel()
        }
        peers.removeAll()
    }

    // MARK: - HealthKit Workout Mirroring Fallback (`queue`-isolated)

    private func scheduleFallbackTimerLocked(generation: UInt64, reason: String) {
        guard routeMachine.isRunning,
              generation == self.generation,
              mirroringFallback != nil,
              readyPeerCountLocked() == 0,
              !routeMachine.isMirroringFallbackActive else {
            return
        }

        fallbackTimer?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  self.routeMachine.isRunning,
                  generation == self.generation else {
                return
            }
            self.fallbackTimer = nil
            guard self.readyPeerCountLocked() == 0 else { return }
            self.activateMirroringFallbackNowLocked(generation: generation, reason: reason)
        }

        fallbackTimer = workItem
        queue.asyncAfter(deadline: .now() + lanFallbackDelaySeconds, execute: workItem)
    }

    private func activateMirroringFallbackNowLocked(generation: UInt64, reason: String) {
        guard routeMachine.isRunning,
              generation == self.generation,
              readyPeerCountLocked() == 0,
              !routeMachine.isMirroringFallbackActive,
              !isMirroringStartInFlight,
              let fallback = mirroringFallback else {
            return
        }

        fallbackTimer?.cancel()
        fallbackTimer = nil
        isMirroringStartInFlight = true
        let activeEpoch = mirroringEpoch

        Task { [weak self] in
            do {
                try await fallback.startMirroring()
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    // Guard generation & epoch BEFORE mutating in-flight flags.
                    guard self.routeMachine.isRunning,
                          generation == self.generation,
                          activeEpoch == self.mirroringEpoch else {
                        Task { await fallback.stopMirroring() }
                        return
                    }

                    self.isMirroringStartInFlight = false
                    guard self.readyPeerCountLocked() == 0 else {
                        Task { await fallback.stopMirroring() }
                        return
                    }

                    let route = self.routeMachine.activateMirroringFallback(reason: reason)
                    self.emitRouteIfChangedLocked(route)

                    if let latest = self.freshLatestSampleLocked(),
                       let payload = try? WatchTelemetryPacketEncoder.encodeMirrorPayload(latest) {
                        self.enqueueMirrorSendLocked(payload: payload, generation: generation)
                    }
                }
            } catch {
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    // Never let a stale generation/epoch failure clobber the active generation's guard.
                    guard self.routeMachine.isRunning,
                          generation == self.generation,
                          activeEpoch == self.mirroringEpoch else {
                        return
                    }
                    self.isMirroringStartInFlight = false

                    if !self.routeMachine.isListenerReady {
                        let route = self.routeMachine.markListenerFailed(error.localizedDescription)
                        self.emitRouteIfChangedLocked(route)
                    }
                }
            }
        }
    }

    private func enqueueMirrorSendLocked(payload: Data, generation: UInt64) {
        // Coalesce back-to-back ticks so only the freshest sample waits if mirroring is slow.
        pendingMirrorPayload = payload
        guard !isMirrorSendInFlight else { return }
        drainNextMirrorSendLocked(generation: generation)
    }

    private func drainNextMirrorSendLocked(generation: UInt64) {
        guard routeMachine.isRunning,
              generation == self.generation,
              routeMachine.isMirroringFallbackActive,
              let fallback = mirroringFallback,
              let nextPayload = pendingMirrorPayload else {
            isMirrorSendInFlight = false
            pendingMirrorPayload = nil
            return
        }

        pendingMirrorPayload = nil
        isMirrorSendInFlight = true
        let activeEpoch = mirroringEpoch

        Task { [weak self] in
            do {
                try await fallback.sendMirroredTelemetry(nextPayload)
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    // Guard generation & mirroringEpoch BEFORE resetting in-flight flag or draining.
                    guard self.routeMachine.isRunning,
                          generation == self.generation,
                          activeEpoch == self.mirroringEpoch else {
                        return
                    }
                    self.isMirrorSendInFlight = false
                    self.mirroredPacketsSent += 1
                    if self.pendingMirrorPayload != nil {
                        self.drainNextMirrorSendLocked(generation: generation)
                    }
                }
            } catch {
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    guard self.routeMachine.isRunning,
                          generation == self.generation,
                          activeEpoch == self.mirroringEpoch else {
                        return
                    }
                    self.isMirrorSendInFlight = false
                    self.droppedPackets += 1
                    if self.pendingMirrorPayload != nil {
                        self.drainNextMirrorSendLocked(generation: generation)
                    }
                }
            }
        }
    }

    private func stopMirroringFallbackLocked() {
        mirroringEpoch &+= 1
        pendingMirrorPayload = nil
        isMirrorSendInFlight = false
        isMirroringStartInFlight = false
        let fallback = mirroringFallback
        if let fallback {
            Task {
                await fallback.stopMirroring()
            }
        }
    }

    private func scheduleListenerRetryLocked(generation: UInt64) {
        guard routeMachine.isRunning, generation == self.generation else { return }

        listenerRetryTimer?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  self.routeMachine.isRunning,
                  generation == self.generation else {
                return
            }
            self.listenerRetryTimer = nil
            if self.listener == nil, let credential = self.resolvePairingCredentialLocked() {
                self.startListenerLocked(credential: credential, generation: generation)
            }
        }
        listenerRetryTimer = workItem
        queue.asyncAfter(deadline: .now() + listenerRetrySeconds, execute: workItem)
    }

    // MARK: - Teardown & Helpers (`queue`-isolated)

    private func freshLatestSampleLocked() -> WatchTelemetrySample? {
        guard let cached = latestSample else { return nil }
        let age = monotonicNow() - cached.monotonicTimestamp
        guard age >= 0 && age <= latestSampleMaxAgeSeconds else {
            latestSample = nil
            return nil
        }
        return cached.sample
    }

    private func cancelListenerLocked() {
        if let existing = listener {
            existing.stateUpdateHandler = nil
            existing.newConnectionHandler = nil
            existing.cancel()
        }
        listener = nil
        currentListeningPort = nil
    }

    private func teardownLocked(emitIdle: Bool) {
        let wasRunning = routeMachine.isRunning
        let previousRouteCallback = onRouteChange
        let wasMirroring = routeMachine.isMirroringFallbackActive || isMirroringStartInFlight
        let activeFallback = mirroringFallback

        mirroringEpoch &+= 1
        fallbackTimer?.cancel()
        fallbackTimer = nil
        listenerRetryTimer?.cancel()
        listenerRetryTimer = nil
        cancelListenerLocked()
        cancelAllPeersLocked()

        pendingMirrorPayload = nil
        isMirrorSendInFlight = false
        isMirroringStartInFlight = false
        mirroringFallback = nil
        latestSample = nil

        let idleRoute = routeMachine.stop()
        onRouteChange = nil

        if wasMirroring, let activeFallback {
            Task {
                await activeFallback.stopMirroring()
            }
        }

        if emitIdle && wasRunning && lastEmittedRoute != idleRoute {
            lastEmittedRoute = idleRoute
            if let previousRouteCallback {
                callbackQueue.async {
                    previousRouteCallback(idleRoute)
                }
            }
        } else {
            lastEmittedRoute = nil
        }
    }

    private func readyPeerCountLocked() -> Int {
        peers.values.reduce(into: 0) { count, peer in
            if peer.isReady {
                count += 1
            }
        }
    }

    private func emitRouteIfChangedLocked(_ route: WatchTransportRoute) {
        guard route != lastEmittedRoute else { return }
        lastEmittedRoute = route
        guard let callback = onRouteChange else { return }
        callbackQueue.async {
            callback(route)
        }
    }

    private static func defaultDeviceServiceName() -> String {
        #if os(watchOS)
        let name = WKInterfaceDevice.current().name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Apple Watch" : name
        #else
        return "CaliLock Watch"
        #endif
    }
}
