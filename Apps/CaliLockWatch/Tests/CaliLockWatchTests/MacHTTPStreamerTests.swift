import CaliLockCore
import Foundation
import Testing
@testable import CaliLockWatchKit

@Suite("Watch link over HTTP (watch)")
struct MacHTTPStreamerTests {
    private static let credential = try! WatchLANPairingCredential(pairingCode: "K7QF9-MX2HD")

    /// Plays the Mac: opens each request with the pairing key and answers with a sealed reply.
    final class FakeMac: @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [(host: String, request: WatchHTTPLink.Request)] = []
        private var _cue: WatchSessionCue?
        var reachableHosts: Set<String>
        var isUp = true
        var addresses: [String] = []

        init(reachableHosts: Set<String>) { self.reachableHosts = reachableHosts }

        var requests: [(host: String, request: WatchHTTPLink.Request)] { lock.withLock { _requests } }
        func queueCue(_ cue: WatchSessionCue) { lock.withLock { _cue = cue } }
        func setUp(_ up: Bool) { lock.withLock { isUp = up } }

        func handle(_ request: URLRequest) throws -> (Data, Int) {
            let host = request.url?.host ?? ""
            let up = lock.withLock { isUp && reachableHosts.contains(host) }
            guard up else { throw URLError(.cannotFindHost) }
            let decoded = try WatchHTTPLink.open(
                request.httpBody ?? Data(), as: WatchHTTPLink.Request.self, direction: .request, credential: MacHTTPStreamerTests.credential
            )
            let cue: WatchSessionCue? = lock.withLock {
                _requests.append((host, decoded))
                defer { _cue = nil }
                return _cue
            }
            let reply = WatchHTTPLink.Reply(sessionID: decoded.sessionID, sequence: decoded.sequence, cue: cue, macAddresses: addresses)
            return (try WatchHTTPLink.seal(reply, direction: .reply, credential: MacHTTPStreamerTests.credential), 200)
        }
    }

    final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Value
        init(_ value: Value) { stored = value }
        var value: Value { lock.withLock { stored } }
        func mutate(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
    }

    private func makeDefaults() -> UserDefaults {
        let name = "MacHTTPStreamerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func makeStreamer(
        mac: FakeMac,
        defaults: UserDefaults,
        credential: WatchLANPairingCredential? = MacHTTPStreamerTests.credential,
        clock: Box<TimeInterval> = Box(100)
    ) -> MacHTTPStreamer {
        MacHTTPStreamer(
            pairingProvider: InMemoryWatchLANPairingStore(credential: credential),
            pollInterval: 0.02,
            defaults: defaults,
            wallClock: { Date().timeIntervalSince1970 },
            monotonicClock: { clock.value },
            transport: { request in try mac.handle(request) }
        )
    }

    @Test("Finds the Mac by its pairing name, links up, and hands each sample over once")
    func linksAndSendsOnce() async throws {
        let mac = FakeMac(reachableHosts: [WatchHTTPLink.hostName(for: Self.credential)])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults())
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        streamer.publish(WatchTelemetrySample(timestamp: 1, heartRateBPM: 118, wristAccelRMS: 0.2))
        try await waitUntil { mac.requests.count >= 4 }

        #expect(routes.value.contains(.directLAN(peerCount: 1)))
        let withSample = mac.requests.filter { $0.request.sample != nil }
        #expect(withSample.count == 1)
        #expect(withSample.first?.request.sample?.heartRateBPM == 118)
        let sequences = mac.requests.map(\.request.sequence)
        #expect(sequences == sequences.sorted() && Set(sequences).count == sequences.count)
    }

    @Test("Cues in replies reach the link handler")
    func deliversCues() async throws {
        let mac = FakeMac(reachableHosts: [WatchHTTPLink.hostName(for: Self.credential)])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults())
        let cues = Box<[WatchSessionCue]>([])
        streamer.setLinkHandler { cue in cues.mutate { $0.append(cue) } }
        mac.queueCue(WatchSessionCue(stage: .headsUp, sessionTitle: "Reset", secondsRemaining: 120, phaseDurationSeconds: 120, sentAt: 5))
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }

        try await waitUntil { !cues.value.isEmpty }
        #expect(cues.value.map(\.stage) == [.headsUp])
    }

    @Test("Commands ride the next request and are sent once")
    func sendsCommands() async throws {
        let mac = FakeMac(reachableHosts: [WatchHTTPLink.hostName(for: Self.credential)])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults())
        streamer.start(mirroringFallback: nil) { _ in }
        defer { streamer.stop() }
        try await waitUntil { !mac.requests.isEmpty }

        let command = WatchSessionCommand.choose(.gentle, at: Date().timeIntervalSince1970)
        streamer.send(command)
        try await waitUntil { mac.requests.contains { !$0.request.commands.isEmpty } }
        try await Task.sleep(for: .milliseconds(150))
        #expect(mac.requests.flatMap(\.request.commands) == [command])
    }

    @Test("Falls back to the Mac addresses learned from earlier replies")
    func fallsBackToKnownAddresses() async throws {
        let defaults = makeDefaults()
        defaults.set(["192.168.2.1"], forKey: MacHTTPStreamer.knownAddressesKey)
        let mac = FakeMac(reachableHosts: ["192.168.2.1"])
        mac.addresses = ["192.168.2.1", "10.0.0.4"]
        let streamer = makeStreamer(mac: mac, defaults: defaults)
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await waitUntil { routes.value.contains(.directLAN(peerCount: 1)) }
        #expect(routes.value.contains(.directLAN(peerCount: 1)))
        #expect(mac.requests.allSatisfy { $0.host == "192.168.2.1" })
        #expect(defaults.stringArray(forKey: MacHTTPStreamer.knownAddressesKey) == ["192.168.2.1", "10.0.0.4"])
    }

    @Test("With no learned addresses, the Internet Sharing address is still tried")
    func triesInternetSharingAddress() async throws {
        let mac = FakeMac(reachableHosts: [MacHTTPStreamer.internetSharingAddress])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults())
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await waitUntil { routes.value.contains(.directLAN(peerCount: 1)) }
        #expect(routes.value.contains(.directLAN(peerCount: 1)))
    }

    @Test("When every address fails, the watch says which and why")
    func explainsFailure() async throws {
        let mac = FakeMac(reachableHosts: [])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults())
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await waitUntil {
            if case .failed = routes.value.last { return true }
            return false
        }
        guard case .failed(let message) = routes.value.last else {
            Issue.record("expected an explained failure, got \(routes.value)")
            return
        }
        #expect(message.contains("name not found"))
    }

    @Test("A Mac that refuses connections between sessions reads as waiting, not broken")
    func refusedIsWaiting() async throws {
        let streamer = MacHTTPStreamer(
            pairingProvider: InMemoryWatchLANPairingStore(credential: Self.credential),
            pollInterval: 0.02,
            defaults: makeDefaults(),
            transport: { _ in throw URLError(.cannotConnectToHost) }
        )
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await Task.sleep(for: .milliseconds(250))
        #expect(routes.value == [.advertisingLAN])
    }

    @Test("Without a pairing key nothing is sent and the link says so")
    func unpairedFailsClosed() async throws {
        let mac = FakeMac(reachableHosts: [])
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults(), credential: nil)
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await Task.sleep(for: .milliseconds(150))
        #expect(routes.value == [.failed(MacHTTPStreamer.pairingRequiredMessage)])
        #expect(mac.requests.isEmpty)
    }

    @Test("When the Mac stops answering, the link drops back to searching")
    func dropsWhenMacGoesAway() async throws {
        let mac = FakeMac(reachableHosts: [WatchHTTPLink.hostName(for: Self.credential)])
        let clock = Box<TimeInterval>(100)
        let streamer = makeStreamer(mac: mac, defaults: makeDefaults(), clock: clock)
        let routes = Box<[WatchTransportRoute]>([])
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await waitUntil { routes.value.last == .directLAN(peerCount: 1) }
        mac.setUp(false)
        // Let any request already in flight finish before time moves on (the fake clock doesn't tick by itself).
        try await Task.sleep(for: .milliseconds(100))
        clock.mutate { $0 += MacHTTPStreamer.linkTimeoutSeconds + 1 }
        try await waitUntil { routes.value.last != .directLAN(peerCount: 1) }
        #expect(routes.value.last != .directLAN(peerCount: 1))
    }

    @Test("A reply sealed with another pairing doesn't count as the Mac")
    func strangerRepliesIgnored() async throws {
        let stranger = try WatchLANPairingCredential(pairingCode: "23456-789AB")
        let routes = Box<[WatchTransportRoute]>([])
        let streamer = MacHTTPStreamer(
            pairingProvider: InMemoryWatchLANPairingStore(credential: Self.credential),
            pollInterval: 0.02,
            defaults: makeDefaults(),
            transport: { request in
                let decoded = try WatchHTTPLink.open(request.httpBody ?? Data(), as: WatchHTTPLink.Request.self, direction: .request, credential: Self.credential)
                let reply = WatchHTTPLink.Reply(sessionID: decoded.sessionID, sequence: decoded.sequence)
                return (try WatchHTTPLink.seal(reply, direction: .reply, credential: stranger), 200)
            }
        )
        streamer.start(mirroringFallback: nil) { route in routes.mutate { $0.append(route) } }
        defer { streamer.stop() }

        try await Task.sleep(for: .milliseconds(200))
        #expect(!routes.value.contains(.directLAN(peerCount: 1)))
    }
}
