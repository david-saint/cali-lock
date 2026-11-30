import CaliLockCore
import Foundation
import Network

// MARK: - Newline-Delimited Watch Telemetry Parser

/// Pure, bounded newline-delimited (`\n`) JSON stream parser for `WatchTelemetrySample` packets
/// received over TCP from `CaliLockWatch`.
///
/// Handles arbitrary TCP chunk splits, multi-packet bursts, CRLF line endings, malformed JSON lines
/// (skipped safely without tearing down the stream), and runaway non-terminated lines via a strict
/// `maxLineBytes` guard.
public struct WatchPacketLineParser: Sendable, Equatable {
    public static let defaultMaxLineBytes = 16_384

    /// Maximum permitted bytes for a single newline-delimited JSON line before discarding until `\n`.
    public let maxLineBytes: Int

    /// Total number of valid `WatchTelemetrySample` packets decoded since creation or last `reset()`.
    public private(set) var decodedPacketCount: Int = 0

    /// Total number of malformed or oversized lines safely skipped since creation or last `reset()`.
    public private(set) var droppedPacketCount: Int = 0

    /// Total number of valid `WatchSessionCommand` lines (circuit choices, snoozes) decoded.
    public private(set) var decodedCommandCount: Int = 0

    private var buffer = Data()
    private var discardingUntilNewline: Bool = false

    private static let newlineByte: UInt8 = 0x0A // '\n'
    private static let carriageReturnByte: UInt8 = 0x0D // '\r'

    public init(maxLineBytes: Int = WatchPacketLineParser.defaultMaxLineBytes) {
        self.maxLineBytes = max(64, maxLineBytes)
    }

    /// Number of incomplete line bytes currently buffered awaiting a `\n` terminator.
    public var bufferedByteCount: Int {
        buffer.count
    }

    /// Indicates whether the parser is currently draining an oversized runaway line until `\n`.
    public var isDiscardingRunawayLine: Bool {
        discardingUntilNewline
    }

    /// Appends raw TCP chunk bytes and returns all complete, valid `WatchTelemetrySample` packets
    /// framed within the stream so far. Command lines are consumed but not returned; use
    /// `appendMessages(_:)` to receive them too.
    public mutating func append(_ chunk: Data) -> [WatchTelemetrySample] {
        appendMessages(chunk).compactMap { message in
            if case .sample(let sample) = message { return sample }
            return nil
        }
    }

    /// Appends raw TCP chunk bytes and returns every complete, valid link message in stream order:
    /// telemetry samples (legacy untagged lines) and `WatchSessionCommand`s. A cue line is invalid from
    /// the watch and counts as dropped.
    public mutating func appendMessages(_ chunk: Data) -> [WatchLinkMessage] {
        guard !chunk.isEmpty else { return [] }

        var decodedSamples: [WatchLinkMessage] = []
        var cursor = chunk.startIndex

        while cursor < chunk.endIndex {
            if discardingUntilNewline {
                if let newlineIndex = chunk[cursor...].firstIndex(of: Self.newlineByte) {
                    discardingUntilNewline = false
                    cursor = chunk.index(after: newlineIndex)
                } else {
                    // Entire remainder belongs to the runaway line; discard cleanly.
                    return decodedSamples
                }
                continue
            }

            if let newlineIndex = chunk[cursor...].firstIndex(of: Self.newlineByte) {
                let segment = chunk[cursor..<newlineIndex]
                cursor = chunk.index(after: newlineIndex)

                let totalLength = buffer.count + segment.count
                if totalLength > maxLineBytes {
                    buffer.removeAll(keepingCapacity: true)
                    droppedPacketCount += 1
                    continue
                }

                var lineData: Data
                if buffer.isEmpty {
                    lineData = Data(segment)
                } else {
                    lineData = buffer
                    lineData.append(segment)
                    buffer.removeAll(keepingCapacity: true)
                }

                // Strip optional trailing '\r' for CRLF framing.
                if lineData.last == Self.carriageReturnByte {
                    lineData.removeLast()
                }

                // Ignore blank / whitespace-only separator lines without counting them as errors.
                if Self.isASCIIWhitespaceOnly(lineData) {
                    continue
                }

                switch try? WatchLinkCodec.decodeLine(lineData) {
                case .sample(let sample)?
                    where sample.timestamp.isFinite
                    && sample.heartRateBPM.isFinite
                    && sample.wristAccelRMS.isFinite
                    && sample.activeKcal.isFinite:
                    decodedPacketCount += 1
                    decodedSamples.append(.sample(sample))
                case .command(let command)?:
                    decodedCommandCount += 1
                    decodedSamples.append(.command(command))
                default:
                    droppedPacketCount += 1
                }
            } else {
                let remaining = chunk[cursor...]
                if buffer.count + remaining.count > maxLineBytes {
                    buffer.removeAll(keepingCapacity: true)
                    discardingUntilNewline = true
                    droppedPacketCount += 1
                } else {
                    buffer.append(remaining)
                }
                break
            }
        }

        return decodedSamples
    }

    /// Clears any buffered partial line, runaway discard state, and packet counters.
    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
        discardingUntilNewline = false
        decodedPacketCount = 0
        droppedPacketCount = 0
        decodedCommandCount = 0
    }

    private static func isASCIIWhitespaceOnly(_ data: Data) -> Bool {
        for byte in data {
            switch byte {
            case 0x20, 0x09, 0x0D, 0x0A: // space, tab, CR, LF
                continue
            default:
                return false
            }
        }
        return true
    }
}

// MARK: - Bonjour Watch LAN Receiver

/// Discovers Apple Watch `_calilock._tcp` Bonjour endpoints (`includePeerToPeer = true`)
/// via `NWBrowser`, streams newline-delimited JSON `WatchTelemetrySample` packets over
/// mutually authenticated TLS-PSK TCP, and automatically reconnects if the Watch disconnects while running.
///
/// Fails closed if no `WatchLANPairingCredential` is configured so biometric packets are never
/// accepted over unencrypted or unauthenticated local connections.
public final class WatchLANReceiver: WatchTelemetryReceiving, @unchecked Sendable {
    public static let bonjourServiceType = "_calilock._tcp"
    public static let pairingRequiredMessage = "Watch LAN pairing key required"

    private let serviceType: String
    private let reconnectDelaySeconds: TimeInterval
    private let maxLineBytes: Int
    private let pairingProvider: any WatchLANPairingProviding
    private let queue = DispatchQueue(
        label: "com.saint.calilock.watch.lan",
        qos: .userInitiated
    )

    // All properties below are accessed exclusively on `queue`.
    private var explicitPairingCredential: WatchLANPairingCredential?
    private var isRunning: Bool = false
    private var generation: UInt64 = 0
    private var browser: NWBrowser?
    private var activeConnection: NWConnection?
    private var discoveredEndpoints: [NWEndpoint] = []
    private var reconnectWorkItem: DispatchWorkItem?
    private var parser: WatchPacketLineParser
    private var lastReportedState: WatchConnectionState?
    private var onSampleCallback: (@Sendable (WatchTelemetrySample) -> Void)?
    private var onStateChangeCallback: (@Sendable (WatchConnectionState) -> Void)?
    /// Watch actions (heads-up choice, snooze). Survives `start()`/`stop()`; set with `setCommandHandler(_:)`.
    private var onCommandCallback: (@Sendable (WatchSessionCommand) -> Void)?
    private var cuesSent: Int = 0

    public init() {
        self.serviceType = Self.bonjourServiceType
        self.reconnectDelaySeconds = 2.0
        self.maxLineBytes = WatchPacketLineParser.defaultMaxLineBytes
        self.pairingProvider = KeychainWatchLANPairingStore()
        self.explicitPairingCredential = nil
        self.parser = WatchPacketLineParser(maxLineBytes: WatchPacketLineParser.defaultMaxLineBytes)
    }

    public init(
        serviceType: String = WatchLANReceiver.bonjourServiceType,
        reconnectDelaySeconds: TimeInterval = 2.0,
        maxLineBytes: Int = WatchPacketLineParser.defaultMaxLineBytes,
        pairingCredential: WatchLANPairingCredential? = nil,
        pairingProvider: (any WatchLANPairingProviding)? = nil
    ) {
        self.serviceType = serviceType
        self.reconnectDelaySeconds = max(0.25, reconnectDelaySeconds)
        self.maxLineBytes = max(64, maxLineBytes)
        self.pairingProvider = pairingProvider ?? KeychainWatchLANPairingStore()
        self.explicitPairingCredential = pairingCredential
        self.parser = WatchPacketLineParser(maxLineBytes: self.maxLineBytes)
    }

    /// Updates the active TLS-PSK pairing credential. If already running, restarts discovery/connection
    /// using the new credential (or disconnects cleanly if cleared).
    public func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        queue.async { [weak self] in
            guard let self else { return }
            self.explicitPairingCredential = credential
            guard self.isRunning else { return }

            self.generation &+= 1
            let activeGeneration = self.generation
            self.reconnectWorkItem?.cancel()
            self.reconnectWorkItem = nil
            self.cancelActiveConnectionLocked()
            self.cancelBrowserLocked()
            self.discoveredEndpoints.removeAll()

            if let resolved = self.resolvePairingCredentialLocked() {
                self.emitStateLocked(.searching)
                self.startBrowserLocked(credential: resolved, generation: activeGeneration)
            } else {
                self.emitStateLocked(.failed(Self.pairingRequiredMessage))
            }
        }
    }

    deinit {
        reconnectWorkItem?.cancel()
        activeConnection?.stateUpdateHandler = nil
        activeConnection?.cancel()
        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
    }

    public func start(
        onSample: @escaping @Sendable (WatchTelemetrySample) -> Void,
        onStateChange: @escaping @Sendable (WatchConnectionState) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked(emitDisconnected: false)

            self.generation &+= 1
            let currentGeneration = self.generation
            self.isRunning = true
            self.onSampleCallback = onSample
            self.onStateChangeCallback = onStateChange
            self.lastReportedState = nil
            self.parser = WatchPacketLineParser(maxLineBytes: self.maxLineBytes)

            guard let credential = self.resolvePairingCredentialLocked() else {
                // Fail closed: never open an unauthenticated/plaintext Watch LAN connection.
                self.emitStateLocked(.failed(Self.pairingRequiredMessage))
                return
            }

            self.emitStateLocked(.searching)
            self.startBrowserLocked(credential: credential, generation: currentGeneration)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.teardownLocked(emitDisconnected: true)
        }
    }

    // MARK: - Session Link (cues down, commands up)

    /// Registers the handler for commands the watch sends (`nil` to clear). Called on the receiver queue.
    public func setCommandHandler(_ handler: (@Sendable (WatchSessionCommand) -> Void)?) {
        queue.async { [weak self] in
            self?.onCommandCallback = handler
        }
    }

    /// Pushes the lock session's state to the connected watch. Dropped silently when no watch is connected
    /// or the cue fails validation; the next cue repairs any gap. Send on every stage change and at least
    /// every 5 seconds while a phase runs.
    public func send(cue: WatchSessionCue) {
        guard let line = try? WatchLinkCodec.encodeLine(cue) else { return }
        queue.async { [weak self] in
            guard let self,
                  self.isRunning,
                  let connection = self.activeConnection,
                  self.lastReportedState?.isConnected == true else { return }
            self.cuesSent += 1
            connection.send(content: line, completion: .contentProcessed { _ in })
        }
    }

    /// Number of cues written to a connected watch since creation.
    public var sentCueCount: Int {
        queue.sync { cuesSent }
    }

    // MARK: - Internal Networking State Machine (`queue`-isolated)

    private func resolvePairingCredentialLocked() -> WatchLANPairingCredential? {
        explicitPairingCredential ?? pairingProvider.loadCredential()
    }

    private func makeNetworkParameters(credential: WatchLANPairingCredential) -> NWParameters {
        WatchLANSecurity.makeTLSNetworkParameters(credential: credential)
    }

    private func cancelBrowserLocked() {
        if let activeBrowser = browser {
            activeBrowser.stateUpdateHandler = nil
            activeBrowser.browseResultsChangedHandler = nil
            activeBrowser.cancel()
        }
        browser = nil
    }

    private func startBrowserLocked(credential: WatchLANPairingCredential, generation: UInt64) {
        guard isRunning, generation == self.generation else { return }

        cancelBrowserLocked()

        let descriptor = NWBrowser.Descriptor.bonjour(type: serviceType, domain: nil)
        let newBrowser = NWBrowser(for: descriptor, using: makeNetworkParameters(credential: credential))

        newBrowser.stateUpdateHandler = { [weak self] state in
            guard let self, self.isRunning, generation == self.generation else { return }
            switch state {
            case .ready:
                if self.activeConnection == nil {
                    self.emitStateLocked(.searching)
                }
            case .failed(let error):
                self.cancelBrowserLocked()
                self.emitStateLocked(.failed(error.localizedDescription))
                self.scheduleReconnectLocked(generation: generation, restartBrowser: true)
            case .waiting:
                if self.activeConnection == nil {
                    self.emitStateLocked(.searching)
                }
            case .setup, .cancelled:
                break
            @unknown default:
                break
            }
        }

        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.isRunning, generation == self.generation else { return }
            let sortedEndpoints = results
                .map(\.endpoint)
                .sorted { Self.peerName(for: $0) < Self.peerName(for: $1) }
            self.discoveredEndpoints = sortedEndpoints

            if self.activeConnection == nil,
               self.reconnectWorkItem == nil,
               let nextEndpoint = sortedEndpoints.first,
               let activeCredential = self.resolvePairingCredentialLocked() {
                self.connectLocked(to: nextEndpoint, credential: activeCredential, generation: generation)
            }
        }

        browser = newBrowser
        newBrowser.start(queue: queue)
    }

    private func connectLocked(
        to endpoint: NWEndpoint,
        credential: WatchLANPairingCredential,
        generation: UInt64
    ) {
        guard isRunning, generation == self.generation else { return }

        cancelActiveConnectionLocked()
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil

        let peerName = Self.peerName(for: endpoint)
        let connection = NWConnection(to: endpoint, using: makeNetworkParameters(credential: credential))
        activeConnection = connection
        parser.reset()

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self,
                  let connection,
                  self.isRunning,
                  generation == self.generation,
                  self.activeConnection === connection else {
                return
            }

            switch state {
            case .ready:
                self.parser.reset()
                self.emitStateLocked(.connected(peerName: peerName))
                self.receiveNextChunkLocked(on: connection, generation: generation)

            case .failed(let error):
                self.cancelActiveConnectionLocked()
                self.emitStateLocked(.failed(error.localizedDescription))
                self.scheduleReconnectLocked(generation: generation, restartBrowser: false)

            case .waiting:
                // Connection stalled awaiting peer/route; surface searching if not yet connected.
                if self.lastReportedState?.isConnected == true {
                    self.cancelActiveConnectionLocked()
                    self.emitStateLocked(.disconnected)
                    self.scheduleReconnectLocked(generation: generation, restartBrowser: false)
                }

            case .cancelled:
                break

            case .setup, .preparing:
                break

            @unknown default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func receiveNextChunkLocked(on connection: NWConnection, generation: UInt64) {
        guard isRunning,
              generation == self.generation,
              activeConnection === connection else {
            return
        }

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self, weak connection] data, _, isComplete, error in
            guard let self,
                  let connection,
                  self.isRunning,
                  generation == self.generation,
                  self.activeConnection === connection else {
                return
            }

            if let data, !data.isEmpty {
                for message in self.parser.appendMessages(data) {
                    switch message {
                    case .sample(let sample):
                        self.onSampleCallback?(sample)
                    case .command(let command):
                        self.onCommandCallback?(command)
                    case .cue:
                        break
                    }
                }
            }

            if let error {
                self.cancelActiveConnectionLocked()
                self.emitStateLocked(.failed(error.localizedDescription))
                self.scheduleReconnectLocked(generation: generation, restartBrowser: false)
                return
            }

            if isComplete {
                self.cancelActiveConnectionLocked()
                self.emitStateLocked(.disconnected)
                self.scheduleReconnectLocked(generation: generation, restartBrowser: false)
                return
            }

            self.receiveNextChunkLocked(on: connection, generation: generation)
        }
    }

    private func scheduleReconnectLocked(generation: UInt64, restartBrowser: Bool) {
        guard isRunning, generation == self.generation else { return }

        reconnectWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, generation == self.generation else { return }
            self.reconnectWorkItem = nil

            guard let credential = self.resolvePairingCredentialLocked() else {
                self.emitStateLocked(.failed(Self.pairingRequiredMessage))
                return
            }

            if restartBrowser || self.browser == nil {
                self.emitStateLocked(.searching)
                self.startBrowserLocked(credential: credential, generation: generation)
                return
            }

            if self.activeConnection == nil {
                self.emitStateLocked(.searching)
                if let endpoint = self.discoveredEndpoints.first {
                    self.connectLocked(to: endpoint, credential: credential, generation: generation)
                }
            }
        }

        reconnectWorkItem = workItem
        queue.asyncAfter(deadline: .now() + reconnectDelaySeconds, execute: workItem)
    }

    private func cancelActiveConnectionLocked() {
        if let connection = activeConnection {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        activeConnection = nil
        parser.reset()
    }

    private func teardownLocked(emitDisconnected: Bool) {
        let wasRunning = isRunning
        let previousStateCallback = onStateChangeCallback

        isRunning = false
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil

        cancelActiveConnectionLocked()

        if let activeBrowser = browser {
            activeBrowser.stateUpdateHandler = nil
            activeBrowser.browseResultsChangedHandler = nil
            activeBrowser.cancel()
        }
        browser = nil
        discoveredEndpoints.removeAll()

        onSampleCallback = nil
        onStateChangeCallback = nil

        if emitDisconnected && wasRunning && lastReportedState != .disconnected {
            lastReportedState = .disconnected
            previousStateCallback?(.disconnected)
        } else {
            lastReportedState = nil
        }
    }

    private func emitStateLocked(_ state: WatchConnectionState) {
        guard state != lastReportedState else { return }
        lastReportedState = state
        onStateChangeCallback?(state)
    }

    private static func peerName(for endpoint: NWEndpoint) -> String {
        switch endpoint {
        case .service(let name, _, _, _):
            return name
        case .hostPort(let host, _):
            return "\(host)"
        default:
            return endpoint.debugDescription
        }
    }
}
