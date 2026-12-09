import CaliLockCore
import Foundation

// MARK: - Watch → Mac link over HTTP requests

/// Sends the watch's telemetry and commands to the Mac as HTTP requests and picks up session cues from the
/// replies. Replaces `MacBonjourStreamer` on real hardware: watchOS refuses the low-level networking that
/// streamer's listener needs (Apple TN3135), but lets the app use `URLSession`. See `WatchHTTPLink`.
///
/// About once a second (every two seconds while the Mac is missing) the streamer posts the newest unsent sample
/// and any queued commands to `calilock-<pairing tag>.local`, falling back to the Mac IPv4 addresses learned from
/// earlier replies. The link counts as up while replies keep arriving.
public final class MacHTTPStreamer: WatchTelemetryStreaming, @unchecked Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    public static let pairingRequiredMessage = "Pair Mac code to enable direct LAN"
    public static let macMissingReason = "Mac not found on local network"
    /// The Mac counts as gone once replies stop for this long.
    public static let linkTimeoutSeconds: TimeInterval = 4
    /// How long the Mac may be missing before the HealthKit mirroring fallback takes over.
    public static let fallbackDelaySeconds: TimeInterval = 5
    /// A sample older than this isn't worth sending.
    public static let sampleMaxAgeSeconds: TimeInterval = 4
    /// Commands not delivered within this long are dropped.
    public static let commandMaxAgeSeconds: TimeInterval = 30
    static let knownAddressesKey = "calilock.watch.http.macAddresses"
    /// macOS Internet Sharing always gives the Mac this address on the network it shares.
    public static let internetSharingAddress = "192.168.2.1"

    private let transport: Transport
    private let pollInterval: TimeInterval
    private let pairingProvider: any WatchLANPairingProviding
    private let defaults: UserDefaults
    private let wallClock: @Sendable () -> TimeInterval
    private let monotonicClock: @Sendable () -> TimeInterval
    private let queue = DispatchQueue(label: "com.saint.calilock.watch.http.streamer", qos: .userInitiated)

    // Everything below is touched only on `queue`.
    private var isRunning = false
    private var generation: UInt64 = 0
    private var explicitCredential: WatchLANPairingCredential?
    private var hasExplicitCredential = false
    private var credential: WatchLANPairingCredential?
    private var sessionID = UUID().uuidString
    private var sequence: UInt64 = 0
    private var hostIndex = 0
    private var inFlight = false
    private var tick: UInt64 = 0
    private var timer: DispatchSourceTimer?
    private var latestSample: (sample: WatchTelemetrySample, at: TimeInterval, sent: Bool)?
    private var pendingCommands: [WatchSessionCommand] = []
    private var lastReplyAt: TimeInterval?
    private var missingSince: TimeInterval?
    /// Failed exchanges in a row, and the last reason, shown on the watch so a broken link explains itself.
    private var consecutiveFailures = 0
    private var lastFailure: String?
    private var mirroringFallback: (any WorkoutMirroringTransport)?
    private var isMirroring = false
    private var onRouteChange: (@Sendable (WatchTransportRoute) -> Void)?
    private var lastRoute: WatchTransportRoute?
    private var onCue: (@Sendable (WatchSessionCue) -> Void)?

    public init(
        pairingProvider: any WatchLANPairingProviding = KeychainWatchLANPairingStore(),
        pollInterval: TimeInterval = 1,
        defaults: UserDefaults = .standard,
        wallClock: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 },
        monotonicClock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        transport: Transport? = nil
    ) {
        self.pairingProvider = pairingProvider
        self.pollInterval = max(0.01, pollInterval)
        self.defaults = defaults
        self.wallClock = wallClock
        self.monotonicClock = monotonicClock
        self.transport = transport ?? Self.urlSessionTransport()
    }

    deinit {
        timer?.cancel()
    }

    /// `URLSession` with short timeouts and no caching, cookies or waiting for connectivity.
    public static func urlSessionTransport() -> Transport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 4
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: configuration)
        return { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    // MARK: WatchTelemetryStreaming

    public func start(
        mirroringFallback: (any WorkoutMirroringTransport)?,
        onRouteChange: @escaping @Sendable (WatchTransportRoute) -> Void
    ) {
        queue.async { [self] in
            stopLocked(emitIdle: false)
            generation &+= 1
            isRunning = true
            self.mirroringFallback = mirroringFallback
            self.onRouteChange = onRouteChange
            lastRoute = nil
            sessionID = UUID().uuidString
            sequence = 0
            hostIndex = 0
            latestSample = nil
            pendingCommands = []
            lastReplyAt = nil
            missingSince = monotonicClock()
            consecutiveFailures = 0
            lastFailure = nil
            credential = resolveCredentialLocked()
            updateRouteLocked()

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: pollInterval)
            timer.setEventHandler { [weak self] in self?.tickLocked() }
            timer.resume()
            self.timer = timer
        }
    }

    public func publish(_ sample: WatchTelemetrySample) {
        queue.async { [self] in
            guard isRunning else { return }
            latestSample = (sample, monotonicClock(), false)
            if isMirroring, let payload = try? WatchTelemetryPacketEncoder.encodeMirrorPayload(sample),
               let fallback = mirroringFallback {
                Task { try? await fallback.sendMirroredTelemetry(payload) }
            }
            if isLinkedLocked() { exchangeLocked() }
        }
    }

    public func clearLatestSample() {
        queue.async { [self] in latestSample = nil }
    }

    public func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        queue.async { [self] in
            explicitCredential = credential
            hasExplicitCredential = true
            guard isRunning else { return }
            self.credential = credential
            sessionID = UUID().uuidString
            sequence = 0
            hostIndex = 0
            lastReplyAt = nil
            missingSince = monotonicClock()
            consecutiveFailures = 0
            lastFailure = nil
            updateRouteLocked()
            exchangeLocked()
        }
    }

    public func stop() {
        queue.async { [self] in stopLocked(emitIdle: true) }
    }

    public func setLinkHandler(_ onCue: (@Sendable (WatchSessionCue) -> Void)?) {
        queue.async { [self] in self.onCue = onCue }
    }

    public func send(_ command: WatchSessionCommand) {
        queue.async { [self] in
            guard isRunning else { return }
            pendingCommands.append(command)
            if pendingCommands.count > WatchHTTPLink.maxCommandsPerRequest {
                pendingCommands.removeFirst(pendingCommands.count - WatchHTTPLink.maxCommandsPerRequest)
            }
            exchangeLocked()
        }
    }

    public func setMirroringFallback(_ fallback: (any WorkoutMirroringTransport)?) {
        queue.async { [self] in
            if fallback == nil, isMirroring { stopMirroringLocked() }
            mirroringFallback = fallback
            updateRouteLocked()
        }
    }

    // MARK: Hosts

    /// The mDNS name first, then addresses the Mac reported in earlier replies.
    func candidateHostsLocked() -> [String] {
        guard let credential else { return [] }
        var hosts = [WatchHTTPLink.hostName(for: credential)]
        let known = defaults.stringArray(forKey: Self.knownAddressesKey) ?? []
        for host in known.prefix(WatchHTTPLink.maxAdvertisedAddresses) + [Self.internetSharingAddress]
        where !hosts.contains(host) {
            hosts.append(host)
        }
        return hosts
    }

    // MARK: Exchange loop

    private func resolveCredentialLocked() -> WatchLANPairingCredential? {
        hasExplicitCredential ? explicitCredential : pairingProvider.loadCredential()
    }

    private func isLinkedLocked() -> Bool {
        guard let lastReplyAt else { return false }
        return monotonicClock() - lastReplyAt <= Self.linkTimeoutSeconds
    }

    private func tickLocked() {
        guard isRunning else { return }
        tick &+= 1
        if lastReplyAt != nil, !isLinkedLocked() {
            lastReplyAt = nil
            missingSince = monotonicClock()
        }
        updateRouteLocked()
        // Every tick while linked; every other tick while the Mac is missing.
        if isLinkedLocked() || tick % 2 == 0 {
            exchangeLocked()
        }
    }

    private func exchangeLocked() {
        guard isRunning, !inFlight, let credential else { return }
        let hosts = candidateHostsLocked()
        guard !hosts.isEmpty else { return }
        let host = hosts[hostIndex % hosts.count]
        guard let url = WatchHTTPLink.exchangeURL(host: host) else { return }

        let now = monotonicClock()
        var sample: WatchTelemetrySample?
        if let latest = latestSample, !latest.sent, now - latest.at <= Self.sampleMaxAgeSeconds {
            sample = latest.sample
        }
        let wallNow = wallClock()
        pendingCommands.removeAll { wallNow - $0.issuedAt > Self.commandMaxAgeSeconds }
        let commands = pendingCommands
        sequence &+= 1
        let request = WatchHTTPLink.Request(
            sessionID: sessionID,
            sequence: sequence,
            sentAt: wallNow,
            sample: sample,
            commands: commands
        )
        guard let body = try? WatchHTTPLink.seal(request, direction: .request, credential: credential) else { return }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = body
        urlRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 3

        inFlight = true
        let activeGeneration = generation
        let sentSessionID = sessionID
        let sentSequence = sequence
        let transport = self.transport
        Task { [weak self] in
            let outcome: Result<(Data, Int), Error>
            do {
                outcome = .success(try await transport(urlRequest))
            } catch {
                outcome = .failure(error)
            }
            self?.queue.async {
                self?.finishExchangeLocked(
                    outcome,
                    generation: activeGeneration,
                    sessionID: sentSessionID,
                    sequence: sentSequence,
                    sentSample: sample,
                    sentCommands: commands,
                    host: host,
                    hostCount: hosts.count
                )
            }
        }
    }

    private func finishExchangeLocked(
        _ outcome: Result<(Data, Int), Error>,
        generation activeGeneration: UInt64,
        sessionID sentSessionID: String,
        sequence sentSequence: UInt64,
        sentSample: WatchTelemetrySample?,
        sentCommands: [WatchSessionCommand],
        host: String,
        hostCount: Int
    ) {
        inFlight = false
        guard isRunning, activeGeneration == generation, sentSessionID == sessionID, let credential else { return }

        let reply: WatchHTTPLink.Reply
        switch outcome {
        case .failure(let error):
            if (error as? URLError)?.code == .cannotConnectToHost {
                // The Mac answered but isn't listening: it only does during a heads-up or a lock. This host is
                // right, so stay on it and keep "waiting" rather than reporting a fault.
                consecutiveFailures = 0
                lastFailure = nil
                updateRouteLocked()
                return
            }
            recordFailureLocked(host: host, reason: Self.describe(error), hostCount: hostCount)
            return
        case .success(let (data, status)):
            guard status == 200 else {
                let reason = status == 403 ? "Mac refused it (pair again?)" : "Mac answered \(status)"
                recordFailureLocked(host: host, reason: reason, hostCount: hostCount)
                return
            }
            guard let opened = try? WatchHTTPLink.open(data, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential),
                  opened.sessionID == sentSessionID, opened.sequence == sentSequence else {
                recordFailureLocked(host: host, reason: "reply didn't match this pairing", hostCount: hostCount)
                return
            }
            reply = opened
        }

        consecutiveFailures = 0
        lastFailure = nil

        lastReplyAt = monotonicClock()
        missingSince = nil
        if let sentSample, latestSample?.sample == sentSample {
            latestSample?.sent = true
        }
        pendingCommands.removeAll { sentCommands.contains($0) }
        let addresses = reply.macAddresses.filter { !$0.isEmpty && $0.count <= 45 }
        if !addresses.isEmpty {
            defaults.set(Array(addresses.prefix(WatchHTTPLink.maxAdvertisedAddresses)), forKey: Self.knownAddressesKey)
        }
        if isMirroring { stopMirroringLocked() }
        updateRouteLocked()
        if let cue = reply.cue, let valid = try? cue.validated() {
            onCue?(valid)
        }
    }

    private func recordFailureLocked(host: String, reason: String, hostCount: Int) {
        consecutiveFailures += 1
        lastFailure = "\(Self.shortHost(host)): \(reason)"
        // Try the next candidate host on the following exchange.
        hostIndex = (hostIndex + 1) % max(1, hostCount)
        updateRouteLocked()
    }

    /// `calilock-a8d2db8c.local` → `calilock-a8d2db8c`; addresses unchanged.
    static func shortHost(_ host: String) -> String {
        host.hasSuffix(".local") ? String(host.dropLast(".local".count)) : host
    }

    /// A few words a person can act on.
    static func describe(_ error: Error) -> String {
        guard let urlError = error as? URLError else { return "failed" }
        switch urlError.code {
        case .cannotFindHost, .dnsLookupFailed: return "name not found"
        case .timedOut: return "no answer"
        case .cannotConnectToHost: return "Mac not listening"
        case .notConnectedToInternet: return "no network"
        case .networkConnectionLost: return "connection dropped"
        case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed: return "blocked by watchOS"
        default: return "error \(urlError.code.rawValue)"
        }
    }

    // MARK: Route and fallback

    private func updateRouteLocked() {
        guard isRunning else { return }
        let route: WatchTransportRoute
        if isLinkedLocked() {
            route = .directLAN(peerCount: 1)
        } else if credential == nil {
            if mirroringFallback != nil {
                startMirroringLocked()
                route = .healthKitMirroringFallback(reason: Self.pairingRequiredMessage)
            } else {
                route = .failed(Self.pairingRequiredMessage)
            }
        } else if mirroringFallback != nil,
                  let missingSince, monotonicClock() - missingSince >= Self.fallbackDelaySeconds {
            startMirroringLocked()
            route = .healthKitMirroringFallback(reason: Self.macMissingReason)
        } else if let lastFailure, consecutiveFailures >= max(1, candidateHostsLocked().count) {
            // Every address has failed at least once: say why instead of "waiting".
            route = .failed(lastFailure)
        } else {
            route = .advertisingLAN
        }
        guard route != lastRoute else { return }
        lastRoute = route
        onRouteChange?(route)
    }

    private func startMirroringLocked() {
        guard !isMirroring, let fallback = mirroringFallback else { return }
        isMirroring = true
        Task { try? await fallback.startMirroring() }
    }

    private func stopMirroringLocked() {
        guard isMirroring else { return }
        isMirroring = false
        if let fallback = mirroringFallback {
            Task { await fallback.stopMirroring() }
        }
    }

    private func stopLocked(emitIdle: Bool) {
        generation &+= 1
        timer?.cancel()
        timer = nil
        inFlight = false
        if isMirroring { stopMirroringLocked() }
        let wasRunning = isRunning
        isRunning = false
        latestSample = nil
        pendingCommands = []
        lastReplyAt = nil
        if emitIdle, wasRunning {
            onRouteChange?(.idle)
        }
        lastRoute = nil
    }
}
