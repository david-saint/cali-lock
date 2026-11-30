import CaliLockCore
@testable import CaliLockWatchKit
import Foundation
import Network
import Testing

// MARK: - Deterministic Mirroring Transport Spy (With Optional Suspension Controls)

private actor FakeMirroringTransport: WorkoutMirroringTransport {
    var shouldFailStart: Bool = false
    var shouldFailSend: Bool = false
    var suspendNextStart: Bool = false
    var suspendNextSend: Bool = false

    private(set) var startCount: Int = 0
    private(set) var stopCount: Int = 0
    private(set) var inFlightSendCount: Int = 0
    private(set) var maxConcurrentSendCount: Int = 0
    private(set) var receivedPayloads: [Data] = []
    private(set) var decodedSamples: [WatchTelemetrySample] = []

    private var pendingStartContinuation: CheckedContinuation<Void, Never>?
    private var pendingSendContinuations: [CheckedContinuation<Void, Never>] = []

    func configure(
        shouldFailStart: Bool = false,
        shouldFailSend: Bool = false,
        suspendNextStart: Bool = false,
        suspendNextSend: Bool = false
    ) {
        self.shouldFailStart = shouldFailStart
        self.shouldFailSend = shouldFailSend
        self.suspendNextStart = suspendNextStart
        self.suspendNextSend = suspendNextSend
    }

    func resumePendingStart() {
        let cont = pendingStartContinuation
        pendingStartContinuation = nil
        cont?.resume()
    }

    func resumeOldestPendingSend() {
        guard !pendingSendContinuations.isEmpty else { return }
        let cont = pendingSendContinuations.removeFirst()
        cont.resume()
    }

    var pendingStartCount: Int {
        pendingStartContinuation == nil ? 0 : 1
    }

    var pendingSendCount: Int {
        pendingSendContinuations.count
    }

    func startMirroring() async throws {
        startCount += 1
        if suspendNextStart {
            suspendNextStart = false
            await withCheckedContinuation { continuation in
                pendingStartContinuation = continuation
            }
        }
        if shouldFailStart {
            throw WatchWorkoutError.mirroringUnavailable("Simulated mirroring offline")
        }
    }

    func sendMirroredTelemetry(_ payload: Data) async throws {
        inFlightSendCount += 1
        maxConcurrentSendCount = max(maxConcurrentSendCount, inFlightSendCount)
        defer { inFlightSendCount -= 1 }

        if suspendNextSend {
            suspendNextSend = false
            await withCheckedContinuation { continuation in
                pendingSendContinuations.append(continuation)
            }
        }
        if shouldFailSend {
            throw WatchWorkoutError.mirroringUnavailable("Simulated send failure")
        }
        receivedPayloads.append(payload)
        if let decoded = try? WatchTelemetryPacketEncoder.decodePayload(payload) {
            decodedSamples.append(decoded)
        }
    }

    func stopMirroring() async {
        stopCount += 1
    }
}

private final class RouteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var history: [WatchTransportRoute] = []

    func append(_ route: WatchTransportRoute) {
        lock.withLock { history.append(route) }
    }

    var routes: [WatchTransportRoute] {
        lock.withLock { history }
    }

    var latest: WatchTransportRoute? {
        lock.withLock { history.last }
    }
}

private final class MutableMonotonicClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: TimeInterval

    init(_ start: TimeInterval = 100.0) {
        self.current = start
    }

    func now() -> TimeInterval {
        lock.withLock { current }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current += seconds }
    }
}

private final class FakeLANPeerChannel: LANPeerChannel, @unchecked Sendable {
    private let lock = NSLock()
    private let holdCompletions: Bool
    private var chunks: [Data] = []
    private var cancelled: Bool = false

    init(holdCompletions: Bool = false) {
        self.holdCompletions = holdCompletions
    }

    func send(
        data: Data,
        completion: @escaping @Sendable ((any Error)?) -> Void
    ) {
        lock.withLock { chunks.append(data) }
        if !holdCompletions {
            completion(nil)
        }
    }

    func cancelChannel() {
        lock.withLock { cancelled = true }
    }

    var sentChunks: [Data] {
        lock.withLock { chunks }
    }

    var wasCancelled: Bool {
        lock.withLock { cancelled }
    }

    var allChunksEndWithNewline: Bool {
        lock.withLock {
            !chunks.isEmpty && chunks.allSatisfy { $0.last == 0x0A }
        }
    }

    func decodedSamples() -> [WatchTelemetrySample] {
        let joined = lock.withLock { chunks.reduce(into: Data()) { $0.append($1) } }
        guard let text = String(data: joined, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                try? decoder.decode(WatchTelemetrySample.self, from: Data(line.utf8))
            }
    }
}

@Suite("MacBonjourStreamer Security, Framing, Route State Machine & Fallback Tests")
struct MacBonjourStreamerTests {

    private static func testCredential() throws -> WatchLANPairingCredential {
        try WatchLANPairingCredential(passcode: "cali-pair-2026")
    }

    @Test("WatchTelemetryPacketEncoder produces single-line NDJSON compatible with WatchLANReceiver")
    func ndjsonPacketEncodingAndValidation() throws {
        #expect(WatchTelemetryPacketEncoder.bonjourServiceType == "_calilock._tcp")

        let sample = WatchTelemetrySample(
            timestamp: 1_767_600_123.5,
            heartRateBPM: 134.0,
            restingHeartRateBPM: 58.0,
            wristAccelRMS: 0.37,
            activeKcal: 18.4,
            isWristArtifactSuspected: true
        )

        let lineData = try WatchTelemetryPacketEncoder.encodeNDJSONLine(sample)
        #expect(lineData.last == 0x0A)

        let bodyData = lineData.dropLast()
        #expect(!bodyData.contains(0x0A))
        #expect(bodyData.count <= WatchTelemetryPacketEncoder.maxLineBytes)

        let decoded = try JSONDecoder().decode(WatchTelemetrySample.self, from: Data(bodyData))
        #expect(decoded == sample)

        let minimal = WatchTelemetrySample(
            timestamp: 100.0,
            heartRateBPM: 112.0,
            restingHeartRateBPM: nil,
            wristAccelRMS: 0.20,
            activeKcal: 4.5,
            isWristArtifactSuspected: false
        )
        let minimalLine = try WatchTelemetryPacketEncoder.encodeNDJSONLine(minimal)
        let decodedMinimal = try JSONDecoder().decode(WatchTelemetrySample.self, from: Data(minimalLine.dropLast()))
        #expect(decodedMinimal == minimal)

        let invalid = WatchTelemetrySample(
            timestamp: 100.0,
            heartRateBPM: .nan,
            restingHeartRateBPM: 60.0,
            wristAccelRMS: 0.20,
            activeKcal: 1.0
        )
        #expect(throws: WatchTelemetryEncodingError.nonFiniteField("heartRateBPM")) {
            _ = try WatchTelemetryPacketEncoder.encodeNDJSONLine(invalid)
        }
    }

    @Test("WatchLANPairingCredential enforces secret strength and configures TLS-PSK NWParameters")
    func tlsPSKCredentialValidationAndNetworkParameters() throws {
        #expect(throws: WatchLANPairingError.passcodeTooShort(minimumLength: 6)) {
            _ = try WatchLANPairingCredential(passcode: "12345")
        }
        #expect(throws: WatchLANPairingError.rawKeyTooShort(minimumBytes: 16)) {
            _ = try WatchLANPairingCredential(rawKey: Data([1, 2, 3, 4]))
        }

        let credA = try WatchLANPairingCredential(passcode: "987654")
        let credB = try WatchLANPairingCredential(passcode: " 987654 ")
        let credC = try WatchLANPairingCredential(passcode: "111111")
        #expect(credA == credB)
        #expect(credA != credC)
        #expect(credA.preSharedKey.count == 32)

        let params = MacBonjourStreamer.makeNetworkParameters(credential: credA)
        #expect(params.includePeerToPeer == true)
        // TLS option MUST be attached to the protocol stack (never plaintext TCP).
        #expect(params.defaultProtocolStack.applicationProtocols.contains { $0 is NWProtocolTLS.Options })
        #expect(params.defaultProtocolStack.transportProtocol is NWProtocolTCP.Options)
    }

    @Test("Unpaired MacBonjourStreamer fails closed without opening plaintext LAN and falls back to HealthKit mirroring")
    func unpairedStreamerFailsClosedToMirroringOrError() async throws {
        let emptyStore = InMemoryWatchLANPairingStore(credential: nil)
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()

        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchUnpaired",
            lanFallbackDelaySeconds: 5.0,
            pairingCredential: nil,
            pairingProvider: emptyStore
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }
        defer { streamer.stop() }

        // Must immediately engage HealthKit mirroring without waiting 5s or binding a plaintext port.
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(recorder.latest?.isMirroringFallback == true)
        #expect(streamer.listeningPort == nil)
        #expect(await mirroring.startCount == 1)

        // Without mirroring fallback AND unpaired -> fails closed with pairing required error.
        let noFallbackRecorder = RouteRecorder()
        let noFallbackStreamer = MacBonjourStreamer(
            serviceName: "TestWatchUnpairedNoMirror",
            pairingCredential: nil,
            pairingProvider: emptyStore
        )
        noFallbackStreamer.start(mirroringFallback: nil) { route in
            noFallbackRecorder.append(route)
        }
        defer { noFallbackStreamer.stop() }

        let failDeadline = Date().addingTimeInterval(1.0)
        while Date() < failDeadline {
            if case .failed = noFallbackRecorder.latest {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(noFallbackRecorder.latest == .failed(MacBonjourStreamer.pairingRequiredMessage))
    }

    @Test("WatchTransportRouteStateMachine prioritizes direct LAN, falls back to HealthKit mirroring, and recovers")
    func routeStateMachineTransitions() {
        var machine = WatchTransportRouteStateMachine()
        #expect(machine.currentRoute == .idle)

        #expect(machine.start() == .advertisingLAN)
        #expect(machine.markListenerReady() == .advertisingLAN)

        let fallback = machine.activateMirroringFallback(reason: "No Mac on LAN")
        #expect(fallback == .healthKitMirroringFallback(reason: "No Mac on LAN"))
        #expect(fallback.isDeliveringTelemetry == true)
        #expect(fallback.isMirroringFallback == true)

        let lan = machine.updateReadyLANPeerCount(1)
        #expect(lan == .directLAN(peerCount: 1))
        #expect(lan.isDirectLAN == true)
        #expect(machine.isMirroringFallbackActive == false)

        #expect(machine.activateMirroringFallback(reason: "Ignored") == .directLAN(peerCount: 1))
        #expect(machine.updateReadyLANPeerCount(0) == .advertisingLAN)
        #expect(machine.activateMirroringFallback(reason: "Mac disconnected").isMirroringFallback == true)
        #expect(machine.stop() == .idle)
    }

    @Test("Enforces maxConcurrentPeers cap and evicts stalled pre-ready peers after handshake timeout")
    func peerCapacityCapAndStalledHandshakeEviction() async throws {
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchPeerLimits",
            lanFallbackDelaySeconds: 0.08,
            maxConcurrentPeers: 2,
            peerHandshakeTimeoutSeconds: 0.12,
            pairingCredential: try Self.testCredential()
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }
        defer { streamer.stop() }

        // Wait for mirroring fallback to activate while no authenticated peer is ready.
        let fbDeadline = Date().addingTimeInterval(1.5)
        while Date() < fbDeadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(recorder.latest?.isMirroringFallback == true)

        // Two unauthenticated/pending peers stall before `.ready`.
        let pending1 = FakeLANPeerChannel()
        let pending2 = FakeLANPeerChannel()
        let overflow = FakeLANPeerChannel()

        let id1 = streamer.attachPendingSyntheticPeerForTesting(pending1)
        let id2 = streamer.attachPendingSyntheticPeerForTesting(pending2)
        let id3 = streamer.attachPendingSyntheticPeerForTesting(overflow)

        #expect(id1 != nil)
        #expect(id2 != nil)
        // Third peer exceeds maxConcurrentPeers == 2 -> rejected and cancelled immediately.
        #expect(id3 == nil)
        #expect(overflow.wasCancelled == true)
        #expect(streamer.securityStats.rejectedOverflowPeers == 1)

        // Unauthenticated pending peers MUST NOT shut off HealthKit mirroring fallback!
        #expect(streamer.currentRoute.isMirroringFallback == true)

        // Wait for handshake timeout (120 ms) -> stalled pending peers must be evicted and cancelled.
        let evictDeadline = Date().addingTimeInterval(1.5)
        while Date() < evictDeadline {
            if streamer.securityStats.timedOutHandshakes >= 2 && streamer.securityStats.trackedPeers == 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(pending1.wasCancelled == true)
        #expect(pending2.wasCancelled == true)
        #expect(streamer.securityStats.timedOutHandshakes == 2)
        #expect(streamer.securityStats.trackedPeers == 0)
    }

    @Test("Direct LAN peer receives NDJSON lines, preempts mirroring fallback, and drops back on disconnect")
    func directLANDeliveryMirroringPreemptionAndDisconnectFallback() async throws {
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()
        let clock = MutableMonotonicClock(100.0)
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchDirectLAN",
            lanFallbackDelaySeconds: 0.12,
            listenerRetrySeconds: 1.0,
            latestSampleMaxAgeSeconds: 4.0,
            pairingCredential: try Self.testCredential(),
            monotonicNow: { clock.now() }
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }
        defer { streamer.stop() }

        let fallbackDeadline = Date().addingTimeInterval(2.0)
        while Date() < fallbackDeadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(recorder.latest?.isMirroringFallback == true)

        let sample1 = WatchTelemetrySample(
            timestamp: 2001.0,
            heartRateBPM: 118.0,
            restingHeartRateBPM: 59.0,
            wristAccelRMS: 0.24,
            activeKcal: 3.2,
            isWristArtifactSuspected: false
        )
        streamer.publish(sample1)
        let mirrorDeadline = Date().addingTimeInterval(1.0)
        while Date() < mirrorDeadline {
            if await mirroring.decodedSamples.count >= 1 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await mirroring.decodedSamples == [sample1])

        // Advance clock by only 1.0s (still fresh <= 4.0s) -> peer receives cached sample1 immediately.
        clock.advance(by: 1.0)
        let peerChannel = FakeLANPeerChannel()
        let peerID = try #require(streamer.attachSyntheticPeerForTesting(peerChannel))
        #expect(streamer.currentRoute == .directLAN(peerCount: 1))

        let stopMirrorDeadline = Date().addingTimeInterval(1.0)
        while Date() < stopMirrorDeadline {
            let stopCount = await mirroring.stopCount
            if stopCount >= 1 && peerChannel.decodedSamples().count >= 1 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await mirroring.stopCount >= 1)
        #expect(peerChannel.decodedSamples() == [sample1])

        let sample2 = WatchTelemetrySample(
            timestamp: 2002.0,
            heartRateBPM: 123.5,
            restingHeartRateBPM: 59.0,
            wristAccelRMS: 0.31,
            activeKcal: 3.9,
            isWristArtifactSuspected: true
        )
        streamer.publish(sample2)

        let lanDeadline = Date().addingTimeInterval(1.0)
        while Date() < lanDeadline {
            if peerChannel.decodedSamples().count >= 2 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(peerChannel.decodedSamples() == [sample1, sample2])
        #expect(peerChannel.allChunksEndWithNewline)
        #expect(streamer.deliveryStats.lanSent >= 2)
        #expect(await mirroring.decodedSamples.count == 1)

        streamer.detachSyntheticPeerForTesting(peerID)
        #expect(peerChannel.wasCancelled == true)

        let reFallbackDeadline = Date().addingTimeInterval(2.0)
        while Date() < reFallbackDeadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(recorder.latest?.isMirroringFallback == true)
        #expect(await mirroring.startCount >= 2)
    }

    @Test("Never replays stale cached samples beyond freshness horizon or after clearLatestSample()")
    func staleAndClearedCachedSamplesAreNotReplayed() async throws {
        let clock = MutableMonotonicClock(500.0)
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchFreshCache",
            lanFallbackDelaySeconds: 5.0,
            latestSampleMaxAgeSeconds: 4.0,
            pairingCredential: try Self.testCredential(),
            monotonicNow: { clock.now() }
        )
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        let oldSample = WatchTelemetrySample(
            timestamp: 500.0,
            heartRateBPM: 130.0,
            restingHeartRateBPM: 60.0,
            wristAccelRMS: 0.30,
            activeKcal: 10.0
        )
        streamer.publish(oldSample)
        _ = streamer.currentRoute // flush queue

        // Advance monotonic clock past 4.0s freshness horizon -> must NOT replay on peer connect.
        clock.advance(by: 5.0)
        let peer1 = FakeLANPeerChannel()
        let id1 = try #require(streamer.attachSyntheticPeerForTesting(peer1))
        try await Task.sleep(for: .milliseconds(40))
        #expect(peer1.decodedSamples().isEmpty)
        streamer.detachSyntheticPeerForTesting(id1)

        // Publish a fresh sample then explicitly clearLatestSample() (e.g. pause) -> must NOT replay.
        streamer.publish(oldSample)
        streamer.clearLatestSample()
        _ = streamer.currentRoute

        let peer2 = FakeLANPeerChannel()
        _ = try #require(streamer.attachSyntheticPeerForTesting(peer2))
        try await Task.sleep(for: .milliseconds(40))
        #expect(peer2.decodedSamples().isEmpty)
    }

    @Test("Mirroring epoch prevents stale send completions across LAN cycles from overlapping sends")
    func mirroringEpochPreventsOverlappingSendsAcrossLANCycles() async throws {
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchMirrorEpoch",
            lanFallbackDelaySeconds: 0.08,
            pairingCredential: try Self.testCredential()
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }
        defer { streamer.stop() }

        // Wait for epoch 1 mirroring to become active.
        let fb1Deadline = Date().addingTimeInterval(1.5)
        while Date() < fb1Deadline {
            if recorder.latest?.isMirroringFallback == true { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(recorder.latest?.isMirroringFallback == true)

        // Suspend epoch 1's mirror send in flight.
        await mirroring.configure(suspendNextSend: true)
        streamer.publish(
            WatchTelemetrySample(timestamp: 1.0, heartRateBPM: 115, wristAccelRMS: 0.2, activeKcal: 1.0)
        )
        let inFlight1Deadline = Date().addingTimeInterval(1.0)
        while Date() < inFlight1Deadline {
            if await mirroring.pendingSendCount == 1 { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(await mirroring.pendingSendCount == 1)

        // Briefly attach & detach a LAN peer (bumping mirroringEpoch) and wait for epoch 2 mirroring.
        let peer = FakeLANPeerChannel()
        let peerID = try #require(streamer.attachSyntheticPeerForTesting(peer))
        streamer.detachSyntheticPeerForTesting(peerID)

        let fb2Deadline = Date().addingTimeInterval(1.5)
        while Date() < fb2Deadline {
            if await mirroring.startCount >= 2 && streamer.currentRoute.isMirroringFallback {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(await mirroring.startCount >= 2)

        // Suspend epoch 2's mirror send too, and queue a follow-up sample behind it.
        await mirroring.configure(suspendNextSend: true)
        streamer.publish(
            WatchTelemetrySample(timestamp: 2.0, heartRateBPM: 120, wristAccelRMS: 0.25, activeKcal: 2.0)
        )
        let inFlight2Deadline = Date().addingTimeInterval(1.0)
        while Date() < inFlight2Deadline {
            if await mirroring.pendingSendCount == 2 { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        // Queue sample 3 while epoch 2's send is still in flight.
        streamer.publish(
            WatchTelemetrySample(timestamp: 3.0, heartRateBPM: 125, wristAccelRMS: 0.30, activeKcal: 3.0)
        )
        _ = streamer.currentRoute

        // Now complete the STALE epoch 1 send! It must NOT clear epoch 2's in-flight guard or start sample 3 early.
        await mirroring.resumeOldestPendingSend()
        try await Task.sleep(for: .milliseconds(60))
        #expect(await mirroring.pendingSendCount == 1) // Only epoch 2's send remains in flight; sample 3 is still queued!

        // Complete epoch 2's send -> sample 3 now drains cleanly.
        await mirroring.resumeOldestPendingSend()
        let drainDeadline = Date().addingTimeInterval(1.0)
        while Date() < drainDeadline {
            if await mirroring.decodedSamples.contains(where: { $0.timestamp == 3.0 }) {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(await mirroring.decodedSamples.contains(where: { $0.timestamp == 3.0 }))
    }

    @Test("Route observer callbacks execute off-queue so re-entrant streamer getters never deadlock")
    func reentrantRouteObserverDoesNotDeadlock() async throws {
        let mirroring = FakeMirroringTransport()
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchNoDeadlock",
            lanFallbackDelaySeconds: 0.08,
            pairingCredential: try Self.testCredential()
        )

        let observerCalls = RouteRecorder()
        streamer.start(mirroringFallback: mirroring) { route in
            // Re-entrant synchronous getters on the streamer inside onRouteChange MUST NOT deadlock.
            _ = streamer.currentRoute
            _ = streamer.listeningPort
            _ = streamer.deliveryStats
            observerCalls.append(route)
        }
        defer { streamer.stop() }

        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if observerCalls.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(observerCalls.latest?.isMirroringFallback == true)
    }

    @Test("Stalled LAN peer triggers bounded backpressure drop guard without unbounded queuing")
    func stalledPeerBackpressureDropGuard() async throws {
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchBackpressure",
            lanFallbackDelaySeconds: 5.0,
            pairingCredential: try Self.testCredential()
        )
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        let stalledPeer = FakeLANPeerChannel(holdCompletions: true)
        _ = try #require(streamer.attachSyntheticPeerForTesting(stalledPeer))

        for idx in 1...7 {
            streamer.publish(
                WatchTelemetrySample(
                    timestamp: Double(3000 + idx),
                    heartRateBPM: 120.0,
                    restingHeartRateBPM: 60.0,
                    wristAccelRMS: 0.25,
                    activeKcal: Double(idx)
                )
            )
        }

        let waitDeadline = Date().addingTimeInterval(1.0)
        while Date() < waitDeadline {
            if streamer.deliveryStats.dropped >= 3 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(stalledPeer.sentChunks.count == MacBonjourStreamer.maxInFlightWritesPerPeer)
        #expect(streamer.deliveryStats.dropped == 3)
    }
}

// MARK: - Session Link (Mac cues down, watch commands up)

private final class CueRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var received: [WatchSessionCue] = []

    func append(_ cue: WatchSessionCue) {
        lock.withLock { received.append(cue) }
    }

    var cues: [WatchSessionCue] {
        lock.withLock { received }
    }
}

@Suite("MacBonjourStreamer session link")
struct MacBonjourStreamerSessionLinkTests {
    private func makeStreamer(name: String) throws -> MacBonjourStreamer {
        MacBonjourStreamer(
            serviceName: name,
            lanFallbackDelaySeconds: 0.12,
            listenerRetrySeconds: 1.0,
            pairingCredential: try WatchLANPairingCredential(passcode: "cali-pair-2026")
        )
    }

    private func headsUpCue() -> WatchSessionCue {
        WatchSessionCue(
            stage: .headsUp,
            sessionTitle: "Reset",
            secondsRemaining: 108,
            phaseDurationSeconds: 120,
            sentAt: 1_796_000_000
        )
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @Test("Cues split across chunks reach the handler; junk and echoed samples are ignored")
    func cuesAreFramedAndFiltered() async throws {
        let streamer = try makeStreamer(name: "TestWatchLinkCues")
        let recorder = CueRecorder()
        streamer.setLinkHandler { recorder.append($0) }
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        let peerID = try #require(streamer.attachSyntheticPeerForTesting(FakeLANPeerChannel()))
        let line = try WatchLinkCodec.encodeLine(headsUpCue())
        let cut = line.count / 2
        streamer.injectInboundDataForTesting(Data(line.prefix(cut)), from: peerID)
        streamer.injectInboundDataForTesting(Data(line.dropFirst(cut)), from: peerID)
        streamer.injectInboundDataForTesting(Data("{not json}\n{\"kind\":\"reboot\"}\n".utf8), from: peerID)
        let sample = WatchTelemetrySample(timestamp: 1, heartRateBPM: 100, restingHeartRateBPM: 60, wristAccelRMS: 0.1, activeKcal: 1)
        streamer.injectInboundDataForTesting(try WatchTelemetryPacketEncoder.encodeNDJSONLine(sample), from: peerID)

        try await waitUntil { recorder.cues.count >= 1 }
        #expect(recorder.cues == [headsUpCue()])
        #expect(streamer.linkStats.cuesReceived == 1)
    }

    @Test("Commands go to every ready peer as tagged lines and are dropped when no Mac is connected")
    func commandsReachReadyPeers() async throws {
        let streamer = try makeStreamer(name: "TestWatchLinkCommands")
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        streamer.send(.snooze(at: 10))
        try await waitUntil { streamer.deliveryStats.dropped >= 1 }
        #expect(streamer.linkStats.commandsSent == 0)

        let peer = FakeLANPeerChannel()
        _ = try #require(streamer.attachSyntheticPeerForTesting(peer))
        let command = WatchSessionCommand.choose(.gentle, at: 11)
        streamer.send(command)
        try await waitUntil { streamer.linkStats.commandsSent == 1 }

        let lines = peer.sentChunks.compactMap { try? WatchLinkCodec.decodeLine($0.dropLast()) }
        #expect(lines.contains(.command(command)))
    }

    @Test("Adding a mirroring fallback to an idle link starts it; removing it keeps the listener up")
    func fallbackSwapKeepsLinkRunning() async throws {
        let streamer = try makeStreamer(name: "TestWatchLinkFallbackSwap")
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()
        streamer.start(mirroringFallback: nil) { recorder.append($0) }
        defer { streamer.stop() }

        streamer.setMirroringFallback(mirroring)
        try await waitUntil { recorder.latest?.isMirroringFallback == true }
        #expect(await mirroring.startCount == 1)

        streamer.setMirroringFallback(nil)
        try await waitUntil { await mirroring.stopCount >= 1 }
        #expect(await mirroring.stopCount >= 1)
        #expect(streamer.currentRoute.isMirroringFallback == false)

        // The listener is still running: a Mac can still connect and get a direct route.
        _ = try #require(streamer.attachSyntheticPeerForTesting(FakeLANPeerChannel()))
        #expect(streamer.currentRoute == .directLAN(peerCount: 1))
    }
}
