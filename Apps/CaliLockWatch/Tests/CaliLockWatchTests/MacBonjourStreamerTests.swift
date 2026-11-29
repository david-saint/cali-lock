import CaliLockCore
@testable import CaliLockWatchKit
import Foundation
import Network
import Testing

// MARK: - Deterministic Mirroring Transport Spy

private actor FakeMirroringTransport: WorkoutMirroringTransport {
    var shouldFailStart: Bool = false
    var shouldFailSend: Bool = false

    private(set) var startCount: Int = 0
    private(set) var stopCount: Int = 0
    private(set) var receivedPayloads: [Data] = []
    private(set) var decodedSamples: [WatchTelemetrySample] = []

    func configure(shouldFailStart: Bool = false, shouldFailSend: Bool = false) {
        self.shouldFailStart = shouldFailStart
        self.shouldFailSend = shouldFailSend
    }

    func startMirroring() async throws {
        startCount += 1
        if shouldFailStart {
            throw WatchWorkoutError.mirroringUnavailable("Simulated mirroring offline")
        }
    }

    func sendMirroredTelemetry(_ payload: Data) async throws {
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

@Suite("MacBonjourStreamer Framing, Route State Machine & Fallback Tests")
struct MacBonjourStreamerTests {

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
        #expect(lineData.last == 0x0A) // Must end in '\n'

        // No embedded newlines inside JSON body.
        let bodyData = lineData.dropLast()
        #expect(!bodyData.contains(0x0A))
        #expect(bodyData.count <= WatchTelemetryPacketEncoder.maxLineBytes)

        let decoded = try JSONDecoder().decode(WatchTelemetrySample.self, from: Data(bodyData))
        #expect(decoded == sample)

        // Optional restingHeartRateBPM == nil round-trips cleanly.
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

        // Non-finite fields throw WatchTelemetryEncodingError.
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

    @Test("WatchTransportRouteStateMachine prioritizes direct LAN, falls back to HealthKit mirroring, and recovers")
    func routeStateMachineTransitions() {
        var machine = WatchTransportRouteStateMachine()
        #expect(machine.currentRoute == .idle)

        #expect(machine.start() == .advertisingLAN)
        #expect(machine.markListenerReady() == .advertisingLAN)

        // Away from Wi-Fi / timeout -> engages HealthKit Workout Mirroring fallback.
        let fallback = machine.activateMirroringFallback(reason: "No Mac on LAN")
        #expect(fallback == .healthKitMirroringFallback(reason: "No Mac on LAN"))
        #expect(fallback.isDeliveringTelemetry == true)
        #expect(fallback.isMirroringFallback == true)

        // Mac connects over Bonjour LAN -> direct LAN preempts mirroring immediately.
        let lan = machine.updateReadyLANPeerCount(1)
        #expect(lan == .directLAN(peerCount: 1))
        #expect(lan.isDirectLAN == true)
        #expect(machine.isMirroringFallbackActive == false)

        // Attempting fallback while LAN peer is active is ignored.
        #expect(machine.activateMirroringFallback(reason: "Ignored") == .directLAN(peerCount: 1))

        // Peer disconnects -> returns to advertisingLAN until fallback timer re-engages.
        #expect(machine.updateReadyLANPeerCount(0) == .advertisingLAN)
        #expect(machine.activateMirroringFallback(reason: "Mac disconnected").isMirroringFallback == true)

        // Stop resets cleanly to idle.
        #expect(machine.stop() == .idle)
    }

    @Test("MacBonjourStreamer automatically engages HealthKit Workout Mirroring fallback when no Mac connects")
    func automaticMirroringFallbackAndTelemetryDelivery() async throws {
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()

        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchFallback",
            lanFallbackDelaySeconds: 0.12,
            listenerRetrySeconds: 1.0
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }

        // Wait for fallback delay to expire and mirroring to activate.
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(recorder.latest?.isMirroringFallback == true)
        #expect(await mirroring.startCount == 1)

        // Publish 2 samples and confirm both are delivered over the mirroring fallback.
        let sample1 = WatchTelemetrySample(
            timestamp: 1001.0,
            heartRateBPM: 124.0,
            restingHeartRateBPM: 60.0,
            wristAccelRMS: 0.28,
            activeKcal: 6.5,
            isWristArtifactSuspected: false
        )
        let sample2 = WatchTelemetrySample(
            timestamp: 1002.0,
            heartRateBPM: 127.0,
            restingHeartRateBPM: 60.0,
            wristAccelRMS: 0.31,
            activeKcal: 7.0,
            isWristArtifactSuspected: false
        )

        streamer.publish(sample1)
        try await Task.sleep(for: .milliseconds(60))
        streamer.publish(sample2)

        let deliveryDeadline = Date().addingTimeInterval(2.0)
        while Date() < deliveryDeadline {
            if await mirroring.decodedSamples.count >= 2 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        let received = await mirroring.decodedSamples
        #expect(received == [sample1, sample2])
        #expect(streamer.deliveryStats.mirroredSent >= 2)

        streamer.stop()
        let stopDeadline = Date().addingTimeInterval(1.0)
        while Date() < stopDeadline {
            let stops = await mirroring.stopCount
            if recorder.latest == .idle && stops >= 1 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(recorder.latest == .idle)
        #expect(await mirroring.stopCount >= 1)
    }

    @Test("NWParameters matches WatchLANReceiver peer-to-peer plaintext TCP configuration")
    func networkParametersMatchMacReceiver() {
        let params = MacBonjourStreamer.makeNetworkParameters()
        #expect(params.includePeerToPeer == true)
    }

    @Test("Direct LAN peer receives NDJSON lines, preempts mirroring fallback, and drops back to mirroring on disconnect")
    func directLANDeliveryMirroringPreemptionAndDisconnectFallback() async throws {
        let mirroring = FakeMirroringTransport()
        let recorder = RouteRecorder()
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchDirectLAN",
            lanFallbackDelaySeconds: 0.12,
            listenerRetrySeconds: 1.0
        )

        streamer.start(mirroringFallback: mirroring) { route in
            recorder.append(route)
        }
        defer { streamer.stop() }

        // Wait for fallback to engage when no Mac LAN peer is connected yet.
        let fallbackDeadline = Date().addingTimeInterval(2.0)
        while Date() < fallbackDeadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(recorder.latest?.isMirroringFallback == true)

        // Publish sample 1 while on mirroring fallback -> cached & delivered via HealthKit mirroring.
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

        // Mac LAN peer connects -> immediately preempts mirroring, stops mirroring, and flushes cached sample1!
        let peerChannel = FakeLANPeerChannel()
        let peerID = streamer.attachSyntheticPeerForTesting(peerChannel)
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

        // Publish sample 2 -> delivered exclusively over direct LAN NDJSON (not mirrored).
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
        #expect(await mirroring.decodedSamples.count == 1) // Sample 2 went over LAN, not mirror

        // Mac peer disconnects -> route returns to advertisingLAN, then automatically re-engages mirroring.
        streamer.detachSyntheticPeerForTesting(peerID)
        #expect(peerChannel.wasCancelled == true)

        let reFallbackDeadline = Date().addingTimeInterval(2.0)
        while Date() < reFallbackDeadline {
            if recorder.latest?.isMirroringFallback == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(recorder.latest?.isMirroringFallback == true)
        #expect(await mirroring.startCount >= 2)
    }

    @Test("Stalled LAN peer triggers bounded backpressure drop guard without unbounded queuing")
    func stalledPeerBackpressureDropGuard() async throws {
        let streamer = MacBonjourStreamer(
            serviceName: "TestWatchBackpressure",
            lanFallbackDelaySeconds: 5.0
        )
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        let stalledPeer = FakeLANPeerChannel(holdCompletions: true)
        _ = streamer.attachSyntheticPeerForTesting(stalledPeer)

        // Publish 7 samples while peer never acknowledges writes (limit is maxInFlightWritesPerPeer == 4).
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
