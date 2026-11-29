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
            // Direct LAN takes priority immediately when a Mac connects.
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

// MARK: - Bonjour Direct LAN Streamer with HealthKit Mirroring Fallback

/// Advertises `_calilock._tcp` (`includePeerToPeer = true`) via `NWListener` so `CaliLockMac`'s
/// `WatchLANReceiver` can connect directly over Wi-Fi / AWDL for sub-100ms 1 Hz biometric streaming.
///
/// Automatically falls back to Apple Watch HealthKit Workout Mirroring (`WorkoutMirroringTransport`)
/// when no Mac peer connects within `lanFallbackDelaySeconds` or when the local network listener
/// fails/waits (for example, while exercising away from Wi-Fi), and seamlessly promotes back to
/// direct LAN as soon as a Mac reconnects.
public final class MacBonjourStreamer: WatchTelemetryStreaming, @unchecked Sendable {
    public static let bonjourServiceType = WatchTelemetryPacketEncoder.bonjourServiceType
    public static let defaultFallbackDelaySeconds: TimeInterval = 5.0
    public static let defaultListenerRetrySeconds: TimeInterval = 10.0
    public static let maxInFlightWritesPerPeer = 4

    private struct PeerSession {
        let id: UUID
        let channel: any LANPeerChannel
        var isReady: Bool = false
        var inFlightWrites: Int = 0
    }

    private let serviceType: String
    private let serviceName: String
    private let fixedPort: NWEndpoint.Port?
    private let lanFallbackDelaySeconds: TimeInterval
    private let listenerRetrySeconds: TimeInterval

    private let queue = DispatchQueue(
        label: "com.saint.calilock.watch.bonjour.streamer",
        qos: .userInitiated
    )

    // All mutable properties below are accessed exclusively on `queue`.
    private var generation: UInt64 = 0
    private var routeMachine = WatchTransportRouteStateMachine()
    private var lastEmittedRoute: WatchTransportRoute?
    private var onRouteChange: (@Sendable (WatchTransportRoute) -> Void)?
    private var mirroringFallback: (any WorkoutMirroringTransport)?
    private var isMirroringStartInFlight: Bool = false
    private var isMirrorSendInFlight: Bool = false
    private var pendingMirrorPayload: Data?

    private var listener: NWListener?
    private var peers: [UUID: PeerSession] = [:]
    private var fallbackTimer: DispatchWorkItem?
    private var listenerRetryTimer: DispatchWorkItem?
    private var latestSample: WatchTelemetrySample?

    private var currentListeningPort: UInt16?
    private var lanPacketsSent: Int = 0
    private var mirroredPacketsSent: Int = 0
    private var droppedPackets: Int = 0

    public init(
        serviceName: String? = nil,
        serviceType: String = MacBonjourStreamer.bonjourServiceType,
        port: UInt16? = nil,
        lanFallbackDelaySeconds: TimeInterval = MacBonjourStreamer.defaultFallbackDelaySeconds,
        listenerRetrySeconds: TimeInterval = MacBonjourStreamer.defaultListenerRetrySeconds
    ) {
        self.serviceName = serviceName ?? Self.defaultDeviceServiceName()
        self.serviceType = serviceType
        self.fixedPort = port.flatMap { NWEndpoint.Port(rawValue: $0) }
        self.lanFallbackDelaySeconds = max(0.05, lanFallbackDelaySeconds)
        self.listenerRetrySeconds = max(0.5, listenerRetrySeconds)
    }

    deinit {
        fallbackTimer?.cancel()
        listenerRetryTimer?.cancel()
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        for peer in peers.values {
            peer.channel.cancelChannel()
        }
    }

    // MARK: - Internal Test Injection Seams

    /// Registers a synthetic ready peer channel on the streamer's serial queue for deterministic unit tests.
    internal func attachSyntheticPeerForTesting(_ channel: any LANPeerChannel) -> UUID {
        let peerID = UUID()
        queue.sync {
            guard routeMachine.isRunning else { return }
            let activeGeneration = generation
            peers[peerID] = PeerSession(id: peerID, channel: channel, isReady: false)
            markPeerReadyLocked(peerID: peerID, generation: activeGeneration)
        }
        return peerID
    }

    /// Simulates closure/drop of a synthetic peer channel on the streamer's serial queue.
    internal func detachSyntheticPeerForTesting(_ peerID: UUID) {
        queue.sync {
            guard routeMachine.isRunning else { return }
            removePeerLocked(peerID: peerID, generation: generation)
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

    /// Current transport route snapshot.
    public var currentRoute: WatchTransportRoute {
        queue.sync { routeMachine.currentRoute }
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
            let activeGeneration = self.generation
            self.mirroringFallback = mirroringFallback
            self.onRouteChange = onRouteChange
            self.lastEmittedRoute = nil
            self.latestSample = nil
            self.lanPacketsSent = 0
            self.mirroredPacketsSent = 0
            self.droppedPackets = 0

            let route = self.routeMachine.start()
            self.emitRouteIfChangedLocked(route)

            self.startListenerLocked(generation: activeGeneration)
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

            self.latestSample = sample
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

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.teardownLocked(emitIdle: true)
        }
    }

    // MARK: - Network Parameters Matching WatchLANReceiver

    /// Builds `NWParameters` matching `CaliLockMac`'s `WatchLANReceiver`: plaintext low-latency TCP
    /// with keepalive probes and peer-to-peer AWDL enabled.
    public static func makeNetworkParameters() -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 10
        tcpOptions.keepaliveInterval = 5
        tcpOptions.keepaliveCount = 3

        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        parameters.includePeerToPeer = true
        return parameters
    }

    // MARK: - Listener Lifecycle (`queue`-isolated)

    private func startListenerLocked(generation: UInt64) {
        guard routeMachine.isRunning, generation == self.generation else { return }

        cancelListenerLocked()

        let newListener: NWListener
        do {
            let parameters = Self.makeNetworkParameters()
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

    private func acceptPeerLocked(_ connection: NWConnection, generation: UInt64) {
        let peerID = UUID()
        let channel = NWConnectionPeerChannel(connection: connection)
        peers[peerID] = PeerSession(id: peerID, channel: channel)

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
                self.markPeerReadyLocked(peerID: peerID, generation: generation)
                // Drain/monitor inbound FIN so peer closure is noticed promptly.
                self.monitorPeerClosureLocked(peerID: peerID, channel: channel, generation: generation)

            case .failed, .cancelled:
                self.removePeerLocked(peerID: peerID, generation: generation)

            case .waiting:
                // If an established LAN peer stalls, drop it and let WatchLANReceiver reconnect cleanly.
                if self.peers[peerID]?.isReady == true {
                    self.removePeerLocked(peerID: peerID, generation: generation)
                }

            case .setup, .preparing:
                break

            @unknown default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func markPeerReadyLocked(peerID: UUID, generation: UInt64) {
        guard peers[peerID] != nil else { return }
        peers[peerID]?.isReady = true
        fallbackTimer?.cancel()
        fallbackTimer = nil

        let wasMirroring = routeMachine.isMirroringFallbackActive
        let route = routeMachine.updateReadyLANPeerCount(readyPeerCountLocked())
        emitRouteIfChangedLocked(route)

        if wasMirroring {
            stopMirroringFallbackLocked()
        }

        // Immediately push the freshest sample so Mac sees live BPM without a 1-second lag.
        if let latest = latestSample,
           let lineData = try? WatchTelemetryPacketEncoder.encodeNDJSONLine(latest) {
            sendLineLocked(lineData, to: peerID, generation: generation)
        }
    }

    private func monitorPeerClosureLocked(
        peerID: UUID,
        channel: NWConnectionPeerChannel,
        generation: UInt64
    ) {
        channel.connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self, weak channel] _, _, isComplete, error in
            guard let self,
                  let channel,
                  self.routeMachine.isRunning,
                  generation == self.generation,
                  self.peers[peerID]?.channel === channel else {
                return
            }

            if error != nil || isComplete {
                self.removePeerLocked(peerID: peerID, generation: generation)
                return
            }

            self.monitorPeerClosureLocked(peerID: peerID, channel: channel, generation: generation)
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

        Task { [weak self] in
            do {
                try await fallback.startMirroring()
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.isMirroringStartInFlight = false
                    guard self.routeMachine.isRunning, generation == self.generation else {
                        Task { await fallback.stopMirroring() }
                        return
                    }
                    guard self.readyPeerCountLocked() == 0 else {
                        Task { await fallback.stopMirroring() }
                        return
                    }
                    let route = self.routeMachine.activateMirroringFallback(reason: reason)
                    self.emitRouteIfChangedLocked(route)

                    if let latest = self.latestSample,
                       let payload = try? WatchTelemetryPacketEncoder.encodeMirrorPayload(latest) {
                        self.enqueueMirrorSendLocked(payload: payload, generation: generation)
                    }
                }
            } catch {
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.isMirroringStartInFlight = false
                    // Keep advertising LAN cleanly; mirroring failed (e.g. companion iPhone unreachable).
                    if self.routeMachine.isRunning,
                       generation == self.generation,
                       !self.routeMachine.isListenerReady {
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

        Task { [weak self] in
            do {
                try await fallback.sendMirroredTelemetry(nextPayload)
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.isMirrorSendInFlight = false
                    if self.routeMachine.isRunning && generation == self.generation {
                        self.mirroredPacketsSent += 1
                        if self.pendingMirrorPayload != nil {
                            self.drainNextMirrorSendLocked(generation: generation)
                        }
                    }
                }
            } catch {
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.isMirrorSendInFlight = false
                    if self.routeMachine.isRunning && generation == self.generation {
                        self.droppedPackets += 1
                        if self.pendingMirrorPayload != nil {
                            self.drainNextMirrorSendLocked(generation: generation)
                        }
                    }
                }
            }
        }
    }

    private func stopMirroringFallbackLocked() {
        pendingMirrorPayload = nil
        isMirrorSendInFlight = false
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
            if self.listener == nil {
                self.startListenerLocked(generation: generation)
            }
        }
        listenerRetryTimer = workItem
        queue.asyncAfter(deadline: .now() + listenerRetrySeconds, execute: workItem)
    }

    // MARK: - Teardown & Helpers (`queue`-isolated)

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

        fallbackTimer?.cancel()
        fallbackTimer = nil
        listenerRetryTimer?.cancel()
        listenerRetryTimer = nil
        cancelListenerLocked()

        for peer in peers.values {
            peer.channel.cancelChannel()
        }
        peers.removeAll()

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
            previousRouteCallback?(idleRoute)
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
        onRouteChange?(route)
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
