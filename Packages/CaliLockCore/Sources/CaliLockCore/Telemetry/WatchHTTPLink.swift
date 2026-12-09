import CryptoKit
import Foundation

// MARK: - Watch ↔ Mac link over plain HTTP requests

/// The watch ↔ Mac link carried by ordinary HTTP requests from the watch.
///
/// watchOS refuses low-level networking (`NWListener`, `NWConnection`, Bonjour browsing) to apps that aren't
/// streaming audio or handling calls (Apple TN3135), so the watch can't run a listener for the Mac to find.
/// `URLSession` is allowed, so the roles flip: the Mac runs a small HTTP endpoint and the watch posts to it
/// about once a second.
///
/// - **Finding the Mac.** The Mac publishes an mDNS host name derived from the pairing key
///   (`calilock-1a2b3c4d.local`), so the watch can compute it from the code it was given and needs no browsing.
///   Each reply also lists the Mac's IPv4 addresses, which the watch keeps as a fallback.
/// - **Security.** Every body is sealed with AES-GCM under a key derived from the pairing key; a body that fails
///   to open is dropped without a reply body. The direction is bound into the seal so a reply can't be replayed
///   as a request, and the Mac keeps a per-watch-session sequence floor plus a clock window to refuse replays.
/// - **Two-way.** Samples and commands go up in the request; the newest session cue the watch hasn't seen
///   comes back in the reply. A lost reply loses at most one cue, and the Mac re-sends cues every 5 seconds.
public enum WatchHTTPLink {
    /// TCP port the Mac's endpoint listens on.
    public static let port: UInt16 = 47_821
    /// The only path the endpoint answers.
    public static let exchangePath = "/v1/exchange"
    /// Largest request or reply body either side accepts.
    public static let maxBodyBytes = 32_768
    /// How far a request's `sentAt` may drift from the Mac's clock.
    public static let clockToleranceSeconds: TimeInterval = 120
    /// Most commands one request may carry.
    public static let maxCommandsPerRequest = 8
    /// Most Mac addresses one reply may list.
    public static let maxAdvertisedAddresses = 8

    public enum Direction: String, Sendable {
        case request = "calilock.http.v1.request"
        case reply = "calilock.http.v1.reply"
    }

    /// Watch → Mac.
    public struct Request: Codable, Sendable, Equatable {
        /// Random per streamer start, so a restarted watch app gets a fresh sequence floor.
        public var sessionID: String
        /// Strictly increasing within `sessionID`.
        public var sequence: UInt64
        /// Watch clock, seconds since 1970.
        public var sentAt: TimeInterval
        public var sample: WatchTelemetrySample?
        public var commands: [WatchSessionCommand]

        public init(
            sessionID: String,
            sequence: UInt64,
            sentAt: TimeInterval,
            sample: WatchTelemetrySample? = nil,
            commands: [WatchSessionCommand] = []
        ) {
            self.sessionID = sessionID
            self.sequence = sequence
            self.sentAt = sentAt
            self.sample = sample
            self.commands = commands
        }
    }

    /// Mac → watch.
    public struct Reply: Codable, Sendable, Equatable {
        /// Echo of the request this answers.
        public var sessionID: String
        public var sequence: UInt64
        /// The newest cue this watch session hasn't received yet.
        public var cue: WatchSessionCue?
        /// The Mac's current IPv4 addresses, for when the mDNS name doesn't resolve.
        public var macAddresses: [String]

        public init(sessionID: String, sequence: UInt64, cue: WatchSessionCue? = nil, macAddresses: [String] = []) {
            self.sessionID = sessionID
            self.sequence = sequence
            self.cue = cue
            self.macAddresses = macAddresses
        }
    }

    public enum LinkError: Error, Sendable, Equatable, LocalizedError {
        case bodyTooLarge(Int)
        case unreadable
        case invalidField(String)

        public var errorDescription: String? {
            switch self {
            case .bodyTooLarge(let bytes): "Link body is \(bytes) bytes, over the limit."
            case .unreadable: "Link body could not be opened with this pairing."
            case .invalidField(let field): "Link field \(field) is out of range."
            }
        }
    }

    // MARK: Keys and names

    /// AES-GCM key for link bodies, separated from the TLS-PSK key by HKDF.
    public static func bodyKey(for credential: WatchLANPairingCredential) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: credential.preSharedKey),
            salt: Data("calilock.http.v1".utf8),
            info: Data("body-key".utf8),
            outputByteCount: 32
        )
    }

    /// The mDNS host label the Mac publishes for this pairing, e.g. `calilock-1a2b3c4d`. Derived from the key, so
    /// only a paired watch knows it, and a new pairing code moves the Mac to a new name.
    public static func hostLabel(for credential: WatchLANPairingCredential) -> String {
        let tag = HMAC<SHA256>.authenticationCode(
            for: Data("calilock.http.v1.host".utf8),
            using: SymmetricKey(data: credential.preSharedKey)
        )
        let hex = tag.prefix(4).map { String(format: "%02x", $0) }.joined()
        return "calilock-\(hex)"
    }

    /// `calilock-1a2b3c4d.local`
    public static func hostName(for credential: WatchLANPairingCredential) -> String {
        "\(hostLabel(for: credential)).local"
    }

    /// `http://<host>:47821/v1/exchange`, bracketing IPv6 literals.
    public static func exchangeURL(host: String, port: UInt16 = WatchHTTPLink.port) -> URL? {
        let literal = host.contains(":") ? "[\(host)]" : host
        return URL(string: "http://\(literal):\(port)\(exchangePath)")
    }

    // MARK: Sealing

    public static func seal<T: Encodable>(
        _ value: T,
        direction: Direction,
        credential: WatchLANPairingCredential
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(value)
        let box = try AES.GCM.seal(
            plaintext,
            using: bodyKey(for: credential),
            authenticating: Data(direction.rawValue.utf8)
        )
        guard let combined = box.combined else { throw LinkError.unreadable }
        guard combined.count <= maxBodyBytes else { throw LinkError.bodyTooLarge(combined.count) }
        return combined
    }

    public static func open<T: Decodable>(
        _ body: Data,
        as type: T.Type,
        direction: Direction,
        credential: WatchLANPairingCredential
    ) throws -> T {
        guard body.count <= maxBodyBytes else { throw LinkError.bodyTooLarge(body.count) }
        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: body)
            plaintext = try AES.GCM.open(
                box,
                using: bodyKey(for: credential),
                authenticating: Data(direction.rawValue.utf8)
            )
        } catch {
            throw LinkError.unreadable
        }
        do {
            return try JSONDecoder().decode(type, from: plaintext)
        } catch {
            throw LinkError.unreadable
        }
    }

    // MARK: Validation

    /// Checks a decoded request is safe to act on (finite numbers, bounded lists, valid commands).
    public static func validate(_ request: Request) throws -> Request {
        guard !request.sessionID.isEmpty, request.sessionID.count <= 64 else {
            throw LinkError.invalidField("sessionID")
        }
        guard request.sentAt.isFinite, request.sentAt >= 0 else { throw LinkError.invalidField("sentAt") }
        if let sample = request.sample {
            guard sample.timestamp.isFinite, sample.heartRateBPM.isFinite, sample.wristAccelRMS.isFinite,
                  sample.activeKcal.isFinite else { throw LinkError.invalidField("sample") }
        }
        guard request.commands.count <= maxCommandsPerRequest else { throw LinkError.invalidField("commands") }
        for command in request.commands {
            guard command.issuedAt.isFinite, command.issuedAt >= 0 else { throw LinkError.invalidField("issuedAt") }
            if command.action == .choose, command.choice == nil { throw LinkError.invalidField("choice") }
        }
        return request
    }
}

// MARK: - Replay guard (Mac side)

/// Refuses replayed or stale watch requests: each watch session's sequence must rise, and `sentAt` must sit within
/// `WatchHTTPLink.clockToleranceSeconds` of the Mac's clock. Remembers a handful of sessions, oldest dropped first.
public struct WatchHTTPReplayGuard: Sendable, Equatable {
    public let maxSessions: Int
    private var floors: [String: UInt64] = [:]
    private var order: [String] = []

    public init(maxSessions: Int = 8) {
        self.maxSessions = max(1, maxSessions)
    }

    /// Records the request and returns `true` when it's fresh.
    public mutating func accept(sessionID: String, sequence: UInt64, sentAt: TimeInterval, now: TimeInterval) -> Bool {
        guard sentAt.isFinite, abs(now - sentAt) <= WatchHTTPLink.clockToleranceSeconds else { return false }
        if let floor = floors[sessionID] {
            guard sequence > floor else { return false }
            floors[sessionID] = sequence
            order.removeAll { $0 == sessionID }
            order.append(sessionID)
            return true
        }
        floors[sessionID] = sequence
        order.append(sessionID)
        while order.count > maxSessions {
            floors.removeValue(forKey: order.removeFirst())
        }
        return true
    }

    public mutating func reset() {
        floors.removeAll()
        order.removeAll()
    }
}
