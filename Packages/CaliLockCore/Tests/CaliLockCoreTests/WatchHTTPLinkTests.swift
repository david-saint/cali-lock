@testable import CaliLockCore
import Foundation
import Testing

@Suite("Watch HTTP link")
struct WatchHTTPLinkTests {
    private let credential = try! WatchLANPairingCredential(pairingCode: "K7QF9-MX2HD")
    private let otherCredential = try! WatchLANPairingCredential(pairingCode: "23456-789AB")

    private func request(sequence: UInt64 = 1, sentAt: TimeInterval = 1_000) -> WatchHTTPLink.Request {
        WatchHTTPLink.Request(
            sessionID: "watch-session",
            sequence: sequence,
            sentAt: sentAt,
            sample: WatchTelemetrySample(timestamp: sentAt, heartRateBPM: 112, wristAccelRMS: 0.4),
            commands: [.choose(.floor, at: sentAt)]
        )
    }

    @Test("A sealed request opens with the same pairing")
    func roundTrip() throws {
        let body = try WatchHTTPLink.seal(request(), direction: .request, credential: credential)
        let opened = try WatchHTTPLink.open(body, as: WatchHTTPLink.Request.self, direction: .request, credential: credential)
        #expect(opened == request())
    }

    @Test("A different pairing can't open the body")
    func wrongKeyRejected() throws {
        let body = try WatchHTTPLink.seal(request(), direction: .request, credential: credential)
        #expect(throws: WatchHTTPLink.LinkError.unreadable) {
            _ = try WatchHTTPLink.open(body, as: WatchHTTPLink.Request.self, direction: .request, credential: otherCredential)
        }
    }

    @Test("A reply can't be passed off as a request")
    func directionBound() throws {
        let reply = WatchHTTPLink.Reply(sessionID: "watch-session", sequence: 1)
        let body = try WatchHTTPLink.seal(reply, direction: .reply, credential: credential)
        #expect(throws: WatchHTTPLink.LinkError.unreadable) {
            _ = try WatchHTTPLink.open(body, as: WatchHTTPLink.Reply.self, direction: .request, credential: credential)
        }
    }

    @Test("A tampered body is refused")
    func tamperRejected() throws {
        var body = try WatchHTTPLink.seal(request(), direction: .request, credential: credential)
        body[body.count / 2] ^= 0x01
        #expect(throws: WatchHTTPLink.LinkError.unreadable) {
            _ = try WatchHTTPLink.open(body, as: WatchHTTPLink.Request.self, direction: .request, credential: credential)
        }
    }

    @Test("Both devices derive the same Mac host name, and a new code moves it")
    func hostNameFromKey() throws {
        let again = try WatchLANPairingCredential(pairingCode: "k7qf9 mx2hd")
        #expect(WatchHTTPLink.hostName(for: credential) == WatchHTTPLink.hostName(for: again))
        #expect(WatchHTTPLink.hostName(for: credential) != WatchHTTPLink.hostName(for: otherCredential))
        let label = WatchHTTPLink.hostLabel(for: credential)
        #expect(label.hasPrefix("calilock-"))
        #expect(label.count == "calilock-".count + 8)
        #expect(WatchHTTPLink.hostName(for: credential) == "\(label).local")
    }

    @Test("Exchange URLs bracket IPv6 literals")
    func exchangeURLs() {
        #expect(WatchHTTPLink.exchangeURL(host: "calilock-1a2b3c4d.local")?.absoluteString == "http://calilock-1a2b3c4d.local:47821/v1/exchange")
        #expect(WatchHTTPLink.exchangeURL(host: "192.168.2.1")?.absoluteString == "http://192.168.2.1:47821/v1/exchange")
        #expect(WatchHTTPLink.exchangeURL(host: "fe80::1")?.absoluteString == "http://[fe80::1]:47821/v1/exchange")
    }

    @Test("Validation refuses bad samples, missing choices and command floods")
    func validation() throws {
        _ = try WatchHTTPLink.validate(request())

        var bad = request()
        bad.sample = WatchTelemetrySample(timestamp: 1, heartRateBPM: .nan, wristAccelRMS: 0)
        #expect(throws: WatchHTTPLink.LinkError.invalidField("sample")) { _ = try WatchHTTPLink.validate(bad) }

        bad = request()
        bad.commands = [WatchSessionCommand(action: .choose, choice: nil, issuedAt: 1)]
        #expect(throws: WatchHTTPLink.LinkError.invalidField("choice")) { _ = try WatchHTTPLink.validate(bad) }

        bad = request()
        bad.commands = Array(repeating: .snooze(at: 1), count: WatchHTTPLink.maxCommandsPerRequest + 1)
        #expect(throws: WatchHTTPLink.LinkError.invalidField("commands")) { _ = try WatchHTTPLink.validate(bad) }

        bad = request()
        bad.sessionID = ""
        #expect(throws: WatchHTTPLink.LinkError.invalidField("sessionID")) { _ = try WatchHTTPLink.validate(bad) }
    }

    @Test("The replay guard wants rising sequences inside the clock window")
    func replayGuard() {
        var guardrail = WatchHTTPReplayGuard()
        var ok = false
        ok = guardrail.accept(sessionID: "a", sequence: 5, sentAt: 1_000, now: 1_000)
        #expect(ok)
        ok = guardrail.accept(sessionID: "a", sequence: 5, sentAt: 1_001, now: 1_001)
        #expect(!ok)
        ok = guardrail.accept(sessionID: "a", sequence: 4, sentAt: 1_001, now: 1_001)
        #expect(!ok)
        ok = guardrail.accept(sessionID: "a", sequence: 6, sentAt: 1_001, now: 1_001)
        #expect(ok)
        // A restarted watch app starts a new session at sequence 1.
        ok = guardrail.accept(sessionID: "b", sequence: 1, sentAt: 1_002, now: 1_002)
        #expect(ok)
        // Outside the clock window.
        ok = guardrail.accept(sessionID: "c", sequence: 1, sentAt: 1_000, now: 1_000 + WatchHTTPLink.clockToleranceSeconds + 1)
        #expect(!ok)
    }

    @Test("The replay guard forgets the oldest sessions first")
    func replayGuardEviction() {
        var guardrail = WatchHTTPReplayGuard(maxSessions: 2)
        var ok = false
        ok = guardrail.accept(sessionID: "a", sequence: 9, sentAt: 0, now: 0)
        #expect(ok)
        ok = guardrail.accept(sessionID: "b", sequence: 1, sentAt: 0, now: 0)
        #expect(ok)
        ok = guardrail.accept(sessionID: "c", sequence: 1, sentAt: 0, now: 0)
        #expect(ok)
        // "a" was evicted, so its floor is gone; "c" kept its floor.
        ok = guardrail.accept(sessionID: "a", sequence: 1, sentAt: 0, now: 0)
        #expect(ok)
        ok = guardrail.accept(sessionID: "c", sequence: 1, sentAt: 0, now: 0)
        #expect(!ok)
    }
}
