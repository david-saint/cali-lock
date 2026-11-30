import Foundation

// MARK: - Sync identifiers

/// Shared CloudKit identifiers used by macOS and iOS unlock sync.
public enum UnlockSyncConstants {
    public static let cloudKitContainer = "iCloud.com.saint.calilock"
}

// MARK: - Transport-neutral record values

/// One field of a `WorkoutCompletionToken` record, limited to the scalar types CloudKit stores natively.
///
/// Keeping the codec free of `CKRecord` lets the Mac, the iPhone and the tests share one mapping; the live
/// CloudKit adapters only translate these values to and from `CKRecordValue`.
public enum UnlockRecordValue: Sendable, Equatable {
    case string(String)
    case int(Int64)
    case double(Double)
    case date(Date)
}

/// Errors raised while decoding a token record.
public enum UnlockRecordCodecError: Error, Sendable, Equatable {
    case wrongRecordType(String)
    case unsupportedSchemaVersion(Int64)
    case missingField(String)
    case invalidField(String)
}

/// Maps `WorkoutCompletionToken` to and from a flat CloudKit-style record in the user's private database.
///
/// One record per workout session: the record name is derived from `sessionId`, so a token re-published after
/// a retry overwrites itself instead of piling up.
public enum UnlockTokenRecordCodec {
    public static let recordType = "WorkoutCompletionToken"
    public static let schemaVersion: Int64 = 1

    public enum Field {
        public static let schemaVersion = "schemaVersion"
        public static let tokenId = "tokenId"
        public static let sessionId = "sessionId"
        public static let kind = "kind"
        public static let stage = "stage"
        public static let completedAt = "completedAt"
        public static let validUntil = "validUntil"
        public static let sourceDeviceName = "sourceDeviceName"
        public static let verifiedDurationSeconds = "verifiedDurationSeconds"
        public static let averageFusedScore = "averageFusedScore"
        public static let sensorMode = "sensorMode"
        public static let signature = "signature"
    }

    /// Stable record name for a token (`token-<sessionId>`).
    public static func recordName(for token: WorkoutCompletionToken) -> String {
        "token-\(token.sessionId.uuidString.lowercased())"
    }

    /// Encodes `token` as record fields.
    public static func fields(for token: WorkoutCompletionToken) -> [String: UnlockRecordValue] {
        [
            Field.schemaVersion: .int(schemaVersion),
            Field.tokenId: .string(token.id.uuidString),
            Field.sessionId: .string(token.sessionId.uuidString),
            Field.kind: .string(token.kind.rawValue),
            Field.stage: .int(Int64(token.stage.rawValue)),
            Field.completedAt: .date(token.completedAt),
            Field.validUntil: .date(token.validUntil),
            Field.sourceDeviceName: .string(token.sourceDeviceName),
            Field.verifiedDurationSeconds: .int(Int64(token.verifiedDurationSeconds)),
            Field.averageFusedScore: .double(token.averageFusedScore),
            Field.sensorMode: .string(token.sensorMode.rawValue),
            Field.signature: .string(token.signature)
        ]
    }

    /// Decodes a token from record fields.
    public static func token(
        fromRecordType type: String = recordType,
        fields: [String: UnlockRecordValue]
    ) throws -> WorkoutCompletionToken {
        guard type == recordType else { throw UnlockRecordCodecError.wrongRecordType(type) }
        let version = try int(Field.schemaVersion, in: fields)
        guard version == schemaVersion else { throw UnlockRecordCodecError.unsupportedSchemaVersion(version) }

        guard let tokenId = UUID(uuidString: try string(Field.tokenId, in: fields)) else {
            throw UnlockRecordCodecError.invalidField(Field.tokenId)
        }
        guard let sessionId = UUID(uuidString: try string(Field.sessionId, in: fields)) else {
            throw UnlockRecordCodecError.invalidField(Field.sessionId)
        }
        guard let kind = SessionKind(rawValue: try string(Field.kind, in: fields)) else {
            throw UnlockRecordCodecError.invalidField(Field.kind)
        }
        guard let stage = ProgressionStage(rawValue: Int(try int(Field.stage, in: fields))) else {
            throw UnlockRecordCodecError.invalidField(Field.stage)
        }
        guard let sensorMode = SensorMode(rawValue: try string(Field.sensorMode, in: fields)) else {
            throw UnlockRecordCodecError.invalidField(Field.sensorMode)
        }

        return WorkoutCompletionToken(
            id: tokenId,
            sessionId: sessionId,
            kind: kind,
            stage: stage,
            completedAt: try date(Field.completedAt, in: fields),
            validUntil: try date(Field.validUntil, in: fields),
            sourceDeviceName: try string(Field.sourceDeviceName, in: fields),
            verifiedDurationSeconds: Int(try int(Field.verifiedDurationSeconds, in: fields)),
            averageFusedScore: try double(Field.averageFusedScore, in: fields),
            sensorMode: sensorMode,
            signature: try string(Field.signature, in: fields)
        )
    }

    private static func string(_ key: String, in fields: [String: UnlockRecordValue]) throws -> String {
        guard let value = fields[key] else { throw UnlockRecordCodecError.missingField(key) }
        guard case let .string(string) = value else { throw UnlockRecordCodecError.invalidField(key) }
        return string
    }

    private static func int(_ key: String, in fields: [String: UnlockRecordValue]) throws -> Int64 {
        guard let value = fields[key] else { throw UnlockRecordCodecError.missingField(key) }
        switch value {
        case let .int(int): return int
        case let .double(double) where double.isFinite && double.rounded() == double: return Int64(double)
        default: throw UnlockRecordCodecError.invalidField(key)
        }
    }

    private static func double(_ key: String, in fields: [String: UnlockRecordValue]) throws -> Double {
        guard let value = fields[key] else { throw UnlockRecordCodecError.missingField(key) }
        switch value {
        case let .double(double) where double.isFinite: return double
        case let .int(int): return Double(int)
        default: throw UnlockRecordCodecError.invalidField(key)
        }
    }

    private static func date(_ key: String, in fields: [String: UnlockRecordValue]) throws -> Date {
        guard let value = fields[key] else { throw UnlockRecordCodecError.missingField(key) }
        guard case let .date(date) = value else { throw UnlockRecordCodecError.invalidField(key) }
        return date
    }
}

// MARK: - Clearing policy

/// Why an incoming token does or does not clear the local lock.
public enum UnlockClearDecision: Sendable, Equatable {
    /// Clear the shield until `until` (the token's `validUntil`).
    case clear(until: Date)
    case ignoreBadSignature
    case ignoreExpired
    case ignoreFromTheFuture
    case ignoreAlreadyApplied
    /// The token predates the lock that is currently engaged (it was spent on an earlier lock).
    case ignoreStale
}

/// Decides whether a completion token, from this device or the other one, clears the local lock.
///
/// A token clears when its signature verifies, it has not expired, it is not dated in the future beyond clock
/// skew, it has not been applied before, and it was earned no earlier than the start of the currently engaged
/// lock (less a grace window, so finishing on the Mac a moment before the phone's slot starts still counts).
public struct UnlockClearingPolicy: Sendable, Equatable {
    public var allowedClockSkewSeconds: TimeInterval
    public var lockStartGraceSeconds: TimeInterval

    public init(allowedClockSkewSeconds: TimeInterval = 120, lockStartGraceSeconds: TimeInterval = 300) {
        self.allowedClockSkewSeconds = max(0, allowedClockSkewSeconds)
        self.lockStartGraceSeconds = max(0, lockStartGraceSeconds)
    }

    public func decision(
        for token: WorkoutCompletionToken,
        now: Date,
        lockEngagedAt: Date?,
        appliedTokenIds: Set<UUID>
    ) -> UnlockClearDecision {
        guard LockPolicyEngine.verifyToken(token) else { return .ignoreBadSignature }
        guard !appliedTokenIds.contains(token.id) else { return .ignoreAlreadyApplied }
        guard token.completedAt <= now.addingTimeInterval(allowedClockSkewSeconds) else { return .ignoreFromTheFuture }
        guard token.validUntil > now else { return .ignoreExpired }
        if let lockEngagedAt, token.completedAt < lockEngagedAt.addingTimeInterval(-lockStartGraceSeconds) {
            return .ignoreStale
        }
        return .clear(until: token.validUntil)
    }
}

// MARK: - Sync protocol & in-memory fake

/// Writes and observes `WorkoutCompletionToken` records in the user's private database, so finishing a workout
/// on either device clears the lock on both.
public protocol UnlockTokenSyncing: Sendable {
    /// Saves (or overwrites) the token record.
    func publish(_ token: WorkoutCompletionToken) async throws
    /// Tokens completed at or after `date`, oldest first.
    func fetchTokens(completedSince date: Date) async throws -> [WorkoutCompletionToken]
    /// A stream of tokens as they arrive from any device (the live adapter feeds it from a push subscription).
    func tokenUpdates() async -> AsyncStream<WorkoutCompletionToken>
}

/// A shared in-memory "private database" so two fakes can stand in for the Mac and the iPhone.
public actor InMemoryUnlockTokenDatabase {
    private var records: [String: [String: UnlockRecordValue]] = [:]
    private var continuations: [UUID: AsyncStream<WorkoutCompletionToken>.Continuation] = [:]

    public init() {}

    public var recordCount: Int { records.count }

    func save(_ token: WorkoutCompletionToken) {
        records[UnlockTokenRecordCodec.recordName(for: token)] = UnlockTokenRecordCodec.fields(for: token)
        for continuation in continuations.values {
            continuation.yield(token)
        }
    }

    func tokens(completedSince date: Date) -> [WorkoutCompletionToken] {
        records.values
            .compactMap { try? UnlockTokenRecordCodec.token(fields: $0) }
            .filter { $0.completedAt >= date }
            .sorted { $0.completedAt < $1.completedAt }
    }

    func subscribe() -> AsyncStream<WorkoutCompletionToken> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<WorkoutCompletionToken>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        return stream
    }

    private func unsubscribe(_ id: UUID) {
        continuations[id] = nil
    }
}

/// In-memory `UnlockTokenSyncing` for tests, previews and the simulator demo. Records round-trip through
/// ``UnlockTokenRecordCodec`` exactly as they would through CloudKit.
public struct InMemoryUnlockTokenSync: UnlockTokenSyncing {
    public let database: InMemoryUnlockTokenDatabase

    public init(database: InMemoryUnlockTokenDatabase = InMemoryUnlockTokenDatabase()) {
        self.database = database
    }

    public func publish(_ token: WorkoutCompletionToken) async throws {
        await database.save(token)
    }

    public func fetchTokens(completedSince date: Date) async throws -> [WorkoutCompletionToken] {
        await database.tokens(completedSince: date)
    }

    public func tokenUpdates() async -> AsyncStream<WorkoutCompletionToken> {
        await database.subscribe()
    }
}
