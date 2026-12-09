import CaliLockCore
import Foundation
import Testing
@testable import CaliLockMacKit

@Suite("Watch link over HTTP (Mac)")
struct WatchHTTPReceiverTests {
    private let credential = try! WatchLANPairingCredential(pairingCode: "K7QF9-MX2HD")

    private func sealedRequest(
        sequence: UInt64,
        sentAt: TimeInterval = 1_000,
        session: String = "s1",
        commands: [WatchSessionCommand] = [],
        credential: WatchLANPairingCredential? = nil
    ) throws -> WatchHTTPRequestReader.Request {
        let request = WatchHTTPLink.Request(
            sessionID: session,
            sequence: sequence,
            sentAt: sentAt,
            sample: WatchTelemetrySample(timestamp: sentAt, heartRateBPM: 120, wristAccelRMS: 0.3),
            commands: commands
        )
        let body = try WatchHTTPLink.seal(request, direction: .request, credential: credential ?? self.credential)
        return WatchHTTPRequestReader.Request(method: "POST", path: WatchHTTPLink.exchangePath, body: body)
    }

    private func cue(sentAt: TimeInterval, stage: WatchSessionCue.Stage = .work) -> WatchSessionCue {
        WatchSessionCue(stage: stage, sessionTitle: "Ignition · 5 min", secondsRemaining: 30, phaseDurationSeconds: 40, sentAt: sentAt)
    }

    // MARK: Reader

    @Test("The reader waits for the whole body, however the bytes arrive")
    func readerChunked() {
        let raw = Data("POST /v1/exchange HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\nhello".utf8)
        var reader = WatchHTTPRequestReader()
        var outcome = WatchHTTPRequestReader.Outcome.needMore
        for byte in raw {
            outcome = reader.append(Data([byte]))
            if case .complete = outcome { break }
        }
        #expect(outcome == .complete(.init(method: "POST", path: "/v1/exchange", body: Data("hello".utf8))))
    }

    @Test("The reader refuses oversized bodies, chunked encoding and junk")
    func readerRejects() {
        var reader = WatchHTTPRequestReader()
        #expect(reader.append(Data("POST /v1/exchange HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) == .reject(status: 413))
        reader = WatchHTTPRequestReader()
        #expect(reader.append(Data("POST /v1/exchange HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)) == .reject(status: 411))
        reader = WatchHTTPRequestReader()
        #expect(reader.append(Data("garbage\r\n\r\n".utf8)) == .reject(status: 400))
        reader = WatchHTTPRequestReader()
        #expect(reader.append(Data(repeating: 0x41, count: WatchHTTPRequestReader.maxHeaderBytes + 1)) == .reject(status: 431))
    }

    // MARK: Exchange

    @Test("A paired request delivers its sample and commands and gets a sealed reply")
    func exchangeDelivers() throws {
        var exchange = WatchHTTPExchange(credential: credential)
        let result = exchange.handle(
            try sealedRequest(sequence: 1, commands: [.choose(.floor, at: 1_000)]),
            now: 1_000,
            macAddresses: ["192.168.2.1"]
        )
        #expect(result.status == 200)
        #expect(result.sample?.heartRateBPM == 120)
        #expect(result.commands == [.choose(.floor, at: 1_000)])
        let reply = try WatchHTTPLink.open(result.replyBody, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
        #expect(reply.sequence == 1)
        #expect(reply.macAddresses == ["192.168.2.1"])
    }

    @Test("Unpaired, wrong-key, replayed and misrouted requests get nothing")
    func exchangeRefuses() throws {
        var unpaired = WatchHTTPExchange(credential: nil)
        #expect(unpaired.handle(try sealedRequest(sequence: 1), now: 1_000, macAddresses: []).status == 403)

        var exchange = WatchHTTPExchange(credential: credential)
        let stranger = try WatchLANPairingCredential(pairingCode: "23456-789AB")
        let wrongKey = exchange.handle(try sealedRequest(sequence: 1, credential: stranger), now: 1_000, macAddresses: [])
        #expect(wrongKey.status == 403)
        #expect(wrongKey.replyBody.isEmpty && wrongKey.sample == nil)

        let first = try sealedRequest(sequence: 2)
        #expect(exchange.handle(first, now: 1_000, macAddresses: []).status == 200)
        #expect(exchange.handle(first, now: 1_000, macAddresses: []).status == 403)

        let stale = try sealedRequest(sequence: 3, sentAt: 1_000)
        #expect(exchange.handle(stale, now: 1_000 + WatchHTTPLink.clockToleranceSeconds + 5, macAddresses: []).status == 403)

        var wrongPath = try sealedRequest(sequence: 4)
        wrongPath = .init(method: "POST", path: "/", body: wrongPath.body)
        #expect(exchange.handle(wrongPath, now: 1_000, macAddresses: []).status == 404)
        let wrongMethod = WatchHTTPRequestReader.Request(method: "GET", path: WatchHTTPLink.exchangePath, body: Data())
        #expect(exchange.handle(wrongMethod, now: 1_000, macAddresses: []).status == 405)
    }

    @Test("Each watch session gets each cue once, and newer cues replace older ones")
    func cuesDeliveredOnce() throws {
        var exchange = WatchHTTPExchange(credential: credential)
        exchange.setLatestCue(cue(sentAt: 999))

        func reply(_ result: WatchHTTPExchange.Result) throws -> WatchHTTPLink.Reply {
            try WatchHTTPLink.open(result.replyBody, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
        }

        #expect(try reply(exchange.handle(try sealedRequest(sequence: 1), now: 1_000, macAddresses: [])).cue?.sentAt == 999)
        #expect(try reply(exchange.handle(try sealedRequest(sequence: 2), now: 1_000, macAddresses: [])).cue == nil)
        // A second watch session (a restarted watch app) still gets the current cue.
        #expect(try reply(exchange.handle(try sealedRequest(sequence: 1, session: "s2"), now: 1_000, macAddresses: [])).cue?.sentAt == 999)

        exchange.setLatestCue(cue(sentAt: 1_001, stage: .rest))
        let next = try reply(exchange.handle(try sealedRequest(sequence: 3), now: 1_001, macAddresses: []))
        #expect(next.cue?.stage == .rest)
    }

    @Test("While flushing after stop, replies still carry the cue but telemetry isn't delivered")
    func flushingDropsTelemetry() throws {
        var exchange = WatchHTTPExchange(credential: credential)
        exchange.setLatestCue(cue(sentAt: 999, stage: .idle))
        let result = exchange.handle(
            try sealedRequest(sequence: 1, commands: [.snooze(at: 1_000)]),
            now: 1_000,
            macAddresses: [],
            acceptsTelemetry: false
        )
        #expect(result.status == 200)
        #expect(result.sample == nil && result.commands.isEmpty)
        let reply = try WatchHTTPLink.open(result.replyBody, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
        #expect(reply.cue?.stage == .idle)
    }

    @Test("Responses close the connection and state their length")
    func responseShape() {
        let text = String(decoding: WatchHTTPExchange.responseBytes(status: 403, body: Data()), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 403 Forbidden\r\n"))
        #expect(text.contains("Content-Length: 0\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.hasSuffix("\r\n\r\n"))
    }

    // MARK: Live loopback

    @Test("A real request over loopback reaches the Mac and brings back the cue")
    func loopbackRoundTrip() async throws {
        let port = UInt16.random(in: 49_200...60_000)
        let receiver = WatchHTTPReceiver(
            port: port,
            pairingProvider: InMemoryWatchLANPairingStore(credential: credential),
            publishesHostAlias: false
        )
        let samples = LockedBox<[WatchTelemetrySample]>([])
        let states = LockedBox<[WatchConnectionState]>([])
        let commands = LockedBox<[WatchSessionCommand]>([])
        receiver.setCommandHandler { command in commands.mutate { $0.append(command) } }
        receiver.start(
            onSample: { sample in samples.mutate { $0.append(sample) } },
            onStateChange: { state in states.mutate { $0.append(state) } }
        )
        defer { receiver.stop() }
        let now = Date().timeIntervalSince1970
        receiver.send(cue: cue(sentAt: now))
        try await Task.sleep(for: .milliseconds(300))

        let request = WatchHTTPLink.Request(
            sessionID: "loopback",
            sequence: 1,
            sentAt: now,
            sample: WatchTelemetrySample(timestamp: now, heartRateBPM: 131, wristAccelRMS: 0.5),
            commands: [.snooze(at: now)]
        )
        var urlRequest = URLRequest(url: try #require(WatchHTTPLink.exchangeURL(host: "127.0.0.1", port: port)))
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = try WatchHTTPLink.seal(request, direction: .request, credential: credential)
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: urlRequest)

        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let reply = try WatchHTTPLink.open(data, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
        #expect(reply.cue?.stage == .work)
        try await Task.sleep(for: .milliseconds(200))
        #expect(samples.value.map(\.heartRateBPM) == [131])
        #expect(commands.value == [.snooze(at: now)])
        #expect(states.value.contains(.connected(peerName: WatchHTTPReceiver.peerName)))
    }

    @Test("The listener keeps accepting sequential polls past maxConcurrentConnections")
    func sequentialRequestsBeyondConnectionCap() async throws {
        let port = UInt16.random(in: 49_200...60_000)
        let receiver = WatchHTTPReceiver(
            port: port,
            pairingProvider: InMemoryWatchLANPairingStore(credential: credential),
            publishesHostAlias: false
        )
        let samples = LockedBox<[WatchTelemetrySample]>([])
        receiver.start(
            onSample: { sample in samples.mutate { $0.append(sample) } },
            onStateChange: { _ in }
        )
        defer { receiver.stop() }
        try await Task.sleep(for: .milliseconds(300))

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(WatchHTTPLink.exchangeURL(host: "127.0.0.1", port: port))
        let now = Date().timeIntervalSince1970

        // Send more sequential HTTP exchanges than `maxConcurrentConnections` (4) to guard against
        // NWListener.newConnectionLimit exhausting and silently stalling subsequent polls.
        let totalRequests = WatchHTTPReceiver.maxConcurrentConnections + 3
        for seq in 1...totalRequests {
            let request = WatchHTTPLink.Request(
                sessionID: "seq-test",
                sequence: UInt64(seq),
                sentAt: now,
                sample: WatchTelemetrySample(timestamp: now + Double(seq), heartRateBPM: Double(100 + seq), wristAccelRMS: 0.2)
            )
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.timeoutInterval = 3
            urlRequest.httpBody = try WatchHTTPLink.seal(request, direction: .request, credential: credential)
            let (data, response) = try await session.data(for: urlRequest)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            let reply = try WatchHTTPLink.open(data, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
            #expect(reply.sequence == UInt64(seq))
        }

        try await Task.sleep(for: .milliseconds(200))
        #expect(samples.value.count == totalRequests)
    }

    @Test("Standby answers paired polls without delivering telemetry, then upgrades seamlessly into a session")
    func standbyAnswersAndUpgrades() async throws {
        let port = UInt16.random(in: 49_200...60_000)
        let receiver = WatchHTTPReceiver(
            port: port,
            pairingProvider: InMemoryWatchLANPairingStore(credential: credential),
            publishesHostAlias: false
        )
        let standbyStates = LockedBox<[WatchConnectionState]>([])
        let sessionSamples = LockedBox<[WatchTelemetrySample]>([])
        let sessionCommands = LockedBox<[WatchSessionCommand]>([])
        let sessionStates = LockedBox<[WatchConnectionState]>([])
        receiver.setCommandHandler { command in sessionCommands.mutate { $0.append(command) } }
        receiver.startStandby { state in standbyStates.mutate { $0.append(state) } }
        defer {
            receiver.stop()
            receiver.stopStandby()
        }
        try await Task.sleep(for: .milliseconds(300))

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(WatchHTTPLink.exchangeURL(host: "127.0.0.1", port: port))
        let now = Date().timeIntervalSince1970

        func post(sequence: UInt64, hr: Double) async throws -> WatchHTTPLink.Reply {
            let req = WatchHTTPLink.Request(
                sessionID: "standby-test",
                sequence: sequence,
                sentAt: now,
                sample: WatchTelemetrySample(timestamp: now, heartRateBPM: hr, wristAccelRMS: 0.4),
                commands: [.snooze(at: now)]
            )
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.timeoutInterval = 3
            urlRequest.httpBody = try WatchHTTPLink.seal(req, direction: .request, credential: credential)
            let (data, response) = try await session.data(for: urlRequest)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            return try WatchHTTPLink.open(data, as: WatchHTTPLink.Reply.self, direction: .reply, credential: credential)
        }

        // 1. In standby, the Mac authenticates and answers 200 OK, marks itself connected, and ignores telemetry/commands.
        let standbyReply = try await post(sequence: 1, hr: 118)
        #expect(standbyReply.cue == nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(standbyStates.value.contains(.connected(peerName: WatchHTTPReceiver.peerName)))
        #expect(sessionSamples.value.isEmpty)
        #expect(sessionCommands.value.isEmpty)

        // 2. Starting a session reuses the open listener, delivers telemetry/commands, and returns the cue.
        receiver.start(
            onSample: { sample in sessionSamples.mutate { $0.append(sample) } },
            onStateChange: { state in sessionStates.mutate { $0.append(state) } }
        )
        receiver.send(cue: cue(sentAt: now + 1))
        try await Task.sleep(for: .milliseconds(150))

        let liveReply = try await post(sequence: 2, hr: 134)
        #expect(liveReply.cue?.stage == .work)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sessionSamples.value.map(\.heartRateBPM) == [134])
        #expect(sessionCommands.value == [.snooze(at: now)])
        #expect(sessionStates.value.contains(.connected(peerName: WatchHTTPReceiver.peerName)))

        // 3. Stopping the session returns to standby without closing the port.
        receiver.stop()
        try await Task.sleep(for: .milliseconds(150))
        let postStopReply = try await post(sequence: 3, hr: 122)
        #expect(postStopReply.sequence == 3)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sessionSamples.value.count == 1)
    }
}

/// Minimal thread-safe box for collecting callback values in tests.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}
