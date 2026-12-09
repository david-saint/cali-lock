import CaliLockCore
import Foundation

// MARK: - Minimal HTTP/1.1 request reader

/// Reads one HTTP/1.1 request from a TCP byte stream: request line, headers, and a `Content-Length` body.
/// Only what the watch link needs: no chunked bodies, no pipelining, hard caps on every part.
public struct WatchHTTPRequestReader: Sendable, Equatable {
    public struct Request: Sendable, Equatable {
        public let method: String
        public let path: String
        public let body: Data
    }

    public enum Outcome: Sendable, Equatable {
        case needMore
        case complete(Request)
        /// Respond with this status and close.
        case reject(status: Int)
    }

    public static let maxHeaderBytes = 8_192

    private var buffer = Data()
    private var headerEnd: Int?
    private var method = ""
    private var path = ""
    private var contentLength = 0

    public init() {}

    public mutating func append(_ chunk: Data) -> Outcome {
        buffer.append(chunk)

        if headerEnd == nil {
            guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                return buffer.count > Self.maxHeaderBytes ? .reject(status: 431) : .needMore
            }
            let end = range.upperBound - buffer.startIndex
            guard end <= Self.maxHeaderBytes,
                  let head = String(data: buffer.prefix(end), encoding: .utf8) else {
                return .reject(status: 431)
            }
            let lines = head.components(separatedBy: "\r\n")
            let requestLine = lines.first?.split(separator: " ", omittingEmptySubsequences: true) ?? []
            guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .reject(status: 400) }
            method = String(requestLine[0])
            path = String(requestLine[1])

            var length: Int?
            for line in lines.dropFirst() where !line.isEmpty {
                guard let colon = line.firstIndex(of: ":") else { return .reject(status: 400) }
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if name == "transfer-encoding" { return .reject(status: 411) }
                if name == "content-length" {
                    guard let parsed = Int(value), parsed >= 0, length == nil || length == parsed else {
                        return .reject(status: 400)
                    }
                    length = parsed
                }
            }
            contentLength = length ?? 0
            guard contentLength <= WatchHTTPLink.maxBodyBytes else { return .reject(status: 413) }
            headerEnd = end
        }

        guard let headerEnd else { return .needMore }
        let available = buffer.count - headerEnd
        if available < contentLength { return .needMore }
        let bodyStart = buffer.startIndex + headerEnd
        let body = Data(buffer[bodyStart..<(bodyStart + contentLength)])
        return .complete(Request(method: method, path: path, body: body))
    }
}

// MARK: - Exchange handling

/// Turns one sealed watch request into its sealed reply plus the samples and commands to deliver.
/// Pure and clock-injected so it's tested without a network.
public struct WatchHTTPExchange: Sendable {
    public struct Result: Sendable, Equatable {
        public let status: Int
        public let replyBody: Data
        public let sample: WatchTelemetrySample?
        public let commands: [WatchSessionCommand]

        static func refused(_ status: Int) -> Result {
            Result(status: status, replyBody: Data(), sample: nil, commands: [])
        }
    }

    public var credential: WatchLANPairingCredential? {
        didSet {
            if credential != oldValue {
                replayGuard.reset()
                deliveredCueSentAt.removeAll()
            }
        }
    }

    /// The newest cue from the lock session, handed to each watch session once.
    public private(set) var latestCue: WatchSessionCue?
    private var replayGuard = WatchHTTPReplayGuard()
    private var deliveredCueSentAt: [String: TimeInterval] = [:]

    public init(credential: WatchLANPairingCredential?) {
        self.credential = credential
    }

    public mutating func setLatestCue(_ cue: WatchSessionCue) {
        guard let valid = try? cue.validated() else { return }
        latestCue = valid
    }

    public mutating func clearLatestCue() {
        latestCue = nil
    }

    /// - Parameters:
    ///   - acceptsTelemetry: `false` while the link is stopped but still flushing its last cue; samples and
    ///     commands are then answered but not delivered.
    public mutating func handle(
        _ request: WatchHTTPRequestReader.Request,
        now: TimeInterval,
        macAddresses: [String],
        acceptsTelemetry: Bool = true
    ) -> Result {
        guard request.path == WatchHTTPLink.exchangePath else { return .refused(404) }
        guard request.method == "POST" else { return .refused(405) }
        guard let credential else { return .refused(403) }

        let decoded: WatchHTTPLink.Request
        do {
            decoded = try WatchHTTPLink.validate(
                WatchHTTPLink.open(request.body, as: WatchHTTPLink.Request.self, direction: .request, credential: credential)
            )
        } catch {
            return .refused(403)
        }
        guard replayGuard.accept(
            sessionID: decoded.sessionID,
            sequence: decoded.sequence,
            sentAt: decoded.sentAt,
            now: now
        ) else {
            return .refused(403)
        }

        var cue: WatchSessionCue?
        if let latestCue, latestCue.sentAt > (deliveredCueSentAt[decoded.sessionID] ?? -1) {
            cue = latestCue
            deliveredCueSentAt[decoded.sessionID] = latestCue.sentAt
            if deliveredCueSentAt.count > 8, let oldest = deliveredCueSentAt.min(by: { $0.value < $1.value })?.key {
                deliveredCueSentAt.removeValue(forKey: oldest)
            }
        }

        let reply = WatchHTTPLink.Reply(
            sessionID: decoded.sessionID,
            sequence: decoded.sequence,
            cue: cue,
            macAddresses: Array(macAddresses.prefix(WatchHTTPLink.maxAdvertisedAddresses))
        )
        guard let body = try? WatchHTTPLink.seal(reply, direction: .reply, credential: credential) else {
            return .refused(500)
        }
        return Result(
            status: 200,
            replyBody: body,
            sample: acceptsTelemetry ? decoded.sample : nil,
            commands: acceptsTelemetry ? decoded.commands : []
        )
    }

    /// The bytes of an HTTP/1.1 response that closes the connection after it.
    public static func responseBytes(status: Int, body: Data) -> Data {
        let reason: String = switch status {
        case 200: "OK"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 431: "Request Header Fields Too Large"
        default: "Internal Server Error"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        if !body.isEmpty { head += "Content-Type: application/octet-stream\r\n" }
        head += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }
}
