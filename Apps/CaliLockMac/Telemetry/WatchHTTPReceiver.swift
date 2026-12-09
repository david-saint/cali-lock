import CaliLockCore
import Darwin
import Foundation
import Network
import dnssd
import os

private let linkLog = Logger(subsystem: "com.saint.calilock", category: "watch-link")

// MARK: - Watch link over HTTP (Mac side)

/// Receives the watch's telemetry and commands as HTTP requests and answers each with the newest session cue.
///
/// Replaces `WatchLANReceiver` on real hardware: watchOS won't let the watch app run the TLS listener that
/// receiver connects to (Apple TN3135), but it does let the app make `URLSession` requests. See `WatchHTTPLink`
/// for the protocol. The Mac publishes `calilock-<pairing tag>.local` over mDNS so the watch can find it.
///
/// Fails closed like `WatchLANReceiver`: with no pairing key nothing listens. Bodies that don't open with the
/// pairing key get an empty 403.
public final class WatchHTTPReceiver: WatchTelemetryReceiving, @unchecked Sendable {
    public static let pairingRequiredMessage = "Pair your Apple Watch in Preferences"
    public static let peerName = "Apple Watch"
    /// A watch that hasn't been heard from for this long counts as gone.
    public static let linkTimeoutSeconds: TimeInterval = 4
    /// After `stop()`, keep answering this long so the watch still collects the final cue.
    public static let flushGraceSeconds: TimeInterval = 10
    static let maxConcurrentConnections = 4
    static let connectionDeadlineSeconds: TimeInterval = 5

    private let port: UInt16
    private let pairingProvider: any WatchLANPairingProviding
    private let publishesHostAlias: Bool
    private let queue = DispatchQueue(label: "com.saint.calilock.watch.http", qos: .userInitiated)

    // Everything below is touched only on `queue`.
    private var explicitCredential: WatchLANPairingCredential?
    private var hasExplicitCredential = false
    private var exchange = WatchHTTPExchange(credential: nil)
    private var isRunning = false
    private var isStandby = false
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var aliasPublisher: MacHostAliasPublisher?
    private var livenessTimer: DispatchSourceTimer?
    private var flushTeardown: DispatchWorkItem?
    private var lastHeardAt: TimeInterval?
    private var lastState: WatchConnectionState?
    private var onSample: (@Sendable (WatchTelemetrySample) -> Void)?
    private var onStateChange: (@Sendable (WatchConnectionState) -> Void)?
    private var onStandbyStateChange: (@Sendable (WatchConnectionState) -> Void)?
    private var onCommand: (@Sendable (WatchSessionCommand) -> Void)?

    public init(
        port: UInt16 = WatchHTTPLink.port,
        pairingProvider: any WatchLANPairingProviding = KeychainWatchLANPairingStore(),
        publishesHostAlias: Bool = true
    ) {
        self.port = port
        self.pairingProvider = pairingProvider
        self.publishesHostAlias = publishesHostAlias
    }

    deinit {
        livenessTimer?.cancel()
        listener?.cancel()
        connections.values.forEach { $0.cancel() }
        aliasPublisher?.stop()
    }

    // MARK: WatchTelemetryReceiving

    public func start(
        onSample: @escaping @Sendable (WatchTelemetrySample) -> Void,
        onStateChange: @escaping @Sendable (WatchConnectionState) -> Void
    ) {
        queue.async { [self] in
            flushTeardown?.cancel()
            flushTeardown = nil
            self.onSample = onSample
            self.onStateChange = onStateChange
            isRunning = true
            lastState = nil
            let resolved = resolveCredentialLocked()
            if resolved != exchange.credential {
                lastHeardAt = nil
                stopServingLocked()
            }
            exchange.credential = resolved
            guard let credential = exchange.credential else {
                lastHeardAt = nil
                stopServingLocked()
                emitLocked(.failed(Self.pairingRequiredMessage))
                return
            }
            let now = Date().timeIntervalSince1970
            if hasFreshPeerLocked(now: now) {
                emitLocked(.connected(peerName: Self.peerName))
            } else {
                lastHeardAt = nil
                emitLocked(.searching)
            }
            startServingLocked(credential: credential)
        }
    }

    public func stop() {
        queue.async { [self] in
            guard isRunning else { return }
            isRunning = false
            if isStandby {
                onSample = nil
                onStateChange = nil
                lastState = nil
                let now = Date().timeIntervalSince1970
                if hasFreshPeerLocked(now: now) {
                    emitLocked(.connected(peerName: Self.peerName))
                } else {
                    lastHeardAt = nil
                    emitLocked(.disconnected)
                }
            } else {
                lastHeardAt = nil
                emitLocked(.disconnected)
                onSample = nil
                onStateChange = nil
                lastState = nil
            }
            // Keep answering briefly so the "go home" cue sent just before stop() still reaches the watch.
            flushTeardown?.cancel()
            let teardown = DispatchWorkItem { [weak self] in
                guard let self, !self.isRunning else { return }
                self.exchange.clearLatestCue()
                if !self.isStandby {
                    self.stopServingLocked()
                }
            }
            flushTeardown = teardown
            queue.asyncAfter(deadline: .now() + Self.flushGraceSeconds, execute: teardown)
        }
    }

    public func startStandby(onStateChange: @escaping @Sendable (WatchConnectionState) -> Void) {
        queue.async { [self] in
            isStandby = true
            onStandbyStateChange = onStateChange
            guard !isRunning else { return }
            let resolved = resolveCredentialLocked()
            if resolved != exchange.credential {
                lastHeardAt = nil
                stopServingLocked()
            }
            exchange.credential = resolved
            guard let credential = exchange.credential else {
                stopServingLocked()
                lastState = nil
                emitLocked(.disconnected)
                return
            }
            startServingLocked(credential: credential)
            lastState = nil
            let now = Date().timeIntervalSince1970
            emitLocked(hasFreshPeerLocked(now: now) ? .connected(peerName: Self.peerName) : .disconnected)
        }
    }

    public func stopStandby() {
        queue.async { [self] in
            isStandby = false
            onStandbyStateChange = nil
            guard !isRunning else { return }
            flushTeardown?.cancel()
            flushTeardown = nil
            lastHeardAt = nil
            lastState = nil
            stopServingLocked()
            exchange.clearLatestCue()
        }
    }

    public func send(cue: WatchSessionCue) {
        queue.async { [self] in
            exchange.setLatestCue(cue)
        }
    }

    public func setCommandHandler(_ handler: (@Sendable (WatchSessionCommand) -> Void)?) {
        queue.async { [self] in
            onCommand = handler
        }
    }

    public func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        queue.async { [self] in
            explicitCredential = credential
            hasExplicitCredential = true
            exchange.credential = credential
            lastHeardAt = nil
            guard isRunning || isStandby else {
                stopServingLocked()
                return
            }
            stopServingLocked()
            guard let credential else {
                emitLocked(isRunning ? .failed(Self.pairingRequiredMessage) : .disconnected)
                return
            }
            emitLocked(idleStateLocked())
            startServingLocked(credential: credential)
        }
    }

    // MARK: Serving

    private func resolveCredentialLocked() -> WatchLANPairingCredential? {
        hasExplicitCredential ? explicitCredential : pairingProvider.loadCredential()
    }

    private func startServingLocked(credential: WatchLANPairingCredential) {
        if listener == nil {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: port),
                  let newListener = try? NWListener(using: parameters, on: nwPort) else {
                linkLog.error("Watch link: could not open port \(self.port, privacy: .public)")
                emitLocked(.failed("Watch link port \(port) is unavailable"))
                return
            }
            // Keep NWListener's default infinite connection limit: `newConnectionLimit` is a decrementing
            // lifetime budget, NOT a concurrent-connection cap, so setting it to `maxConcurrentConnections`
            // permanently stops accepting requests after 4 HTTP polls. Concurrency is capped in `acceptLocked`.
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self, let newListener else { return }
                self.queue.async {
                    guard self.listener === newListener else { return }
                    linkLog.info("Watch link listener: \(String(describing: state), privacy: .public)")
                    if case .failed(let error) = state {
                        self.stopServingLocked()
                        if self.isRunning || self.isStandby {
                            self.emitLocked(.failed("Watch link stopped: \(error.localizedDescription)"))
                        }
                    }
                }
            }
            // The listener runs on `queue`, so its handlers are already queue-isolated.
            newListener.newConnectionHandler = { [weak self] connection in
                self?.acceptLocked(connection)
            }
            newListener.start(queue: queue)
            listener = newListener
        }

        if publishesHostAlias {
            let label = WatchHTTPLink.hostLabel(for: credential)
            if aliasPublisher?.label != label {
                aliasPublisher?.stop()
                let publisher = MacHostAliasPublisher(label: label, queue: queue)
                publisher.start()
                aliasPublisher = publisher
            }
        }

        if livenessTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.checkLivenessLocked() }
            timer.resume()
            livenessTimer = timer
        }
    }

    private func stopServingLocked() {
        if listener != nil { linkLog.info("Watch link listener stopped") }
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        aliasPublisher?.stop()
        aliasPublisher = nil
        livenessTimer?.cancel()
        livenessTimer = nil
    }

    private func acceptLocked(_ connection: NWConnection) {
        linkLog.info("Watch link: connection from \(String(describing: connection.endpoint), privacy: .public)")
        guard connections.count < Self.maxConcurrentConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                // Started on `queue`, so this runs there.
                self?.connections.removeValue(forKey: id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectionDeadlineSeconds) { [weak connection] in
            connection?.cancel()
        }
        receiveLocked(on: connection, reader: WatchHTTPRequestReader())
    }

    private func receiveLocked(on connection: NWConnection, reader: WatchHTTPRequestReader) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var reader = reader
            if let data, !data.isEmpty {
                switch reader.append(data) {
                case .needMore:
                    break
                case .reject(let status):
                    self.respond(on: connection, status: status, body: Data())
                    return
                case .complete(let request):
                    self.serve(request, on: connection)
                    return
                }
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receiveLocked(on: connection, reader: reader)
        }
    }

    private func serve(_ request: WatchHTTPRequestReader.Request, on connection: NWConnection) {
        let now = Date().timeIntervalSince1970
        let result = exchange.handle(
            request,
            now: now,
            macAddresses: MacHostAliasPublisher.currentIPv4Addresses().map(\.address),
            acceptsTelemetry: isRunning
        )
        linkLog.info("Watch link: \(request.method, privacy: .public) \(request.path, privacy: .public) -> \(result.status, privacy: .public)")
        if result.status == 200, isRunning || isStandby {
            lastHeardAt = now
            emitLocked(.connected(peerName: Self.peerName))
            if isRunning {
                if let sample = result.sample { onSample?(sample) }
                if let onCommand {
                    result.commands.forEach(onCommand)
                }
            }
        }
        respond(on: connection, status: result.status, body: result.replyBody)
    }

    private func respond(on connection: NWConnection, status: Int, body: Data) {
        connection.send(
            content: WatchHTTPExchange.responseBytes(status: status, body: body),
            isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }

    private func hasFreshPeerLocked(now: TimeInterval) -> Bool {
        guard let lastHeardAt else { return false }
        return now - lastHeardAt <= Self.linkTimeoutSeconds
    }

    private func idleStateLocked() -> WatchConnectionState {
        isRunning ? .searching : .disconnected
    }

    private func checkLivenessLocked() {
        guard isRunning || isStandby, let lastHeardAt else { return }
        if Date().timeIntervalSince1970 - lastHeardAt > Self.linkTimeoutSeconds {
            self.lastHeardAt = nil
            emitLocked(idleStateLocked())
        }
    }

    private func emitLocked(_ state: WatchConnectionState) {
        guard state != lastState else { return }
        lastState = state
        if isRunning {
            onStateChange?(state)
        } else if isStandby {
            onStandbyStateChange?(state)
        }
    }
}

// MARK: - mDNS host alias

/// Publishes `<label>.local` A records pointing at this Mac's IPv4 address on each active interface, so the
/// watch can reach the Mac by a name it derives from the pairing key. Re-checks addresses every 10 seconds.
final class MacHostAliasPublisher: @unchecked Sendable {
    struct InterfaceAddress: Equatable, Hashable {
        let interface: String
        let address: String
        let bytes: [UInt8]
    }

    let label: String
    private let fullName: String
    private let queue: DispatchQueue
    private var connection: DNSServiceRef?
    private var published: Set<InterfaceAddress> = []
    private var refreshTimer: DispatchSourceTimer?

    init(label: String, queue: DispatchQueue) {
        self.label = label
        self.fullName = "\(label).local."
        self.queue = queue
    }

    /// Call on `queue`.
    func start() {
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        refreshTimer = timer
    }

    /// Call on `queue`.
    func stop() {
        refreshTimer?.cancel()
        refreshTimer = nil
        unpublish()
    }

    private func refresh() {
        let current = Set(Self.currentIPv4Addresses())
        guard current != published else { return }
        unpublish()
        guard !current.isEmpty else { return }

        var ref: DNSServiceRef?
        guard DNSServiceCreateConnection(&ref) == kDNSServiceErr_NoError, let ref else { return }
        DNSServiceSetDispatchQueue(ref, queue)
        for entry in current {
            let index = if_nametoindex(entry.interface)
            guard index != 0 else { continue }
            var record: DNSRecordRef?
            let status = entry.bytes.withUnsafeBytes { raw in
                DNSServiceRegisterRecord(
                    ref,
                    &record,
                    DNSServiceFlags(kDNSServiceFlagsUnique),
                    index,
                    fullName,
                    UInt16(kDNSServiceType_A),
                    UInt16(kDNSServiceClass_IN),
                    UInt16(raw.count),
                    raw.baseAddress,
                    120,
                    { _, _, _, errorCode, _ in
                        if errorCode != kDNSServiceErr_NoError {
                            linkLog.error("Watch link: mDNS name registration failed (\(errorCode, privacy: .public))")
                        }
                    },
                    nil
                )
            }
            linkLog.info("Watch link: publishing \(self.fullName, privacy: .public) -> \(entry.address, privacy: .public) on \(entry.interface, privacy: .public) (\(status, privacy: .public))")
        }
        connection = ref
        published = current
    }

    private func unpublish() {
        if let connection {
            DNSServiceRefDeallocate(connection)
        }
        connection = nil
        published = []
    }

    /// IPv4 addresses on active Ethernet, Wi-Fi and Internet Sharing interfaces. VPN tunnels and loopback are
    /// left out: the watch can't reach them.
    static func currentIPv4Addresses() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var results: [InterfaceAddress] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let sockaddr = entry.pointee.ifa_addr, sockaddr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            let bytes: [UInt8] = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                withUnsafeBytes(of: pointer.pointee.sin_addr.s_addr) { Array($0) }
            }
            // Skip link-local 169.254/16.
            guard bytes.count == 4, !(bytes[0] == 169 && bytes[1] == 254) else { continue }
            results.append(InterfaceAddress(
                interface: name,
                address: bytes.map(String.init).joined(separator: "."),
                bytes: bytes
            ))
        }
        // Internet Sharing's bridge first: that's the network the watch is most likely on.
        return results.sorted { lhs, rhs in
            let lhsBridge = lhs.interface.hasPrefix("bridge"), rhsBridge = rhs.interface.hasPrefix("bridge")
            return lhsBridge != rhsBridge ? lhsBridge : lhs.interface < rhs.interface
        }
    }
}
