import Foundation
import Testing
@testable import CaliLockCore

@Suite("Unlock token sync: record codec, clearing policy and in-memory database")
struct UnlockTokenSyncTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func signedToken(
        completedAt: Date? = nil,
        validFor seconds: TimeInterval = 3_600,
        device: String = "Saint's Mac"
    ) -> WorkoutCompletionToken {
        let completedAt = completedAt ?? now
        let sessionId = UUID()
        let validUntil = completedAt.addingTimeInterval(seconds)
        let signature = LockPolicyEngine.computeTokenSignature(
            sessionId: sessionId,
            kind: .anchor,
            stage: .ignition,
            completedAt: completedAt,
            validUntil: validUntil,
            sourceDeviceName: device,
            verifiedDurationSeconds: 300,
            averageFusedScore: 0.91,
            sensorMode: .bothActive
        )
        return WorkoutCompletionToken(
            sessionId: sessionId,
            kind: .anchor,
            stage: .ignition,
            completedAt: completedAt,
            validUntil: validUntil,
            sourceDeviceName: device,
            verifiedDurationSeconds: 300,
            averageFusedScore: 0.91,
            sensorMode: .bothActive,
            signature: signature
        )
    }

    @Test("A token survives the record round trip and still verifies")
    func roundTrip() throws {
        let token = signedToken()
        let fields = UnlockTokenRecordCodec.fields(for: token)
        let decoded = try UnlockTokenRecordCodec.token(fields: fields)
        #expect(decoded == token)
        #expect(LockPolicyEngine.verifyToken(decoded))
        #expect(UnlockTokenRecordCodec.recordName(for: token) == "token-\(token.sessionId.uuidString.lowercased())")
    }

    @Test("Decoding rejects other record types, future schemas and missing or mistyped fields")
    func decodeFailures() {
        let fields = UnlockTokenRecordCodec.fields(for: signedToken())
        #expect(throws: UnlockRecordCodecError.wrongRecordType("Other")) {
            try UnlockTokenRecordCodec.token(fromRecordType: "Other", fields: fields)
        }

        var future = fields
        future[UnlockTokenRecordCodec.Field.schemaVersion] = .int(2)
        #expect(throws: UnlockRecordCodecError.unsupportedSchemaVersion(2)) {
            try UnlockTokenRecordCodec.token(fields: future)
        }

        var missing = fields
        missing[UnlockTokenRecordCodec.Field.signature] = nil
        #expect(throws: UnlockRecordCodecError.missingField(UnlockTokenRecordCodec.Field.signature)) {
            try UnlockTokenRecordCodec.token(fields: missing)
        }

        var mistyped = fields
        mistyped[UnlockTokenRecordCodec.Field.completedAt] = .string("yesterday")
        #expect(throws: UnlockRecordCodecError.invalidField(UnlockTokenRecordCodec.Field.completedAt)) {
            try UnlockTokenRecordCodec.token(fields: mistyped)
        }

        var badKind = fields
        badKind[UnlockTokenRecordCodec.Field.kind] = .string("nap")
        #expect(throws: UnlockRecordCodecError.invalidField(UnlockTokenRecordCodec.Field.kind)) {
            try UnlockTokenRecordCodec.token(fields: badKind)
        }
    }

    @Test("A valid fresh token clears the lock until it expires")
    func clears() {
        let token = signedToken()
        let decision = UnlockClearingPolicy().decision(
            for: token, now: now.addingTimeInterval(60), lockEngagedAt: now.addingTimeInterval(-30), appliedTokenIds: []
        )
        #expect(decision == .clear(until: token.validUntil))
    }

    @Test("Tampered, expired, future-dated, replayed and stale tokens are ignored")
    func ignores() {
        let policy = UnlockClearingPolicy()
        let token = signedToken()

        let tampered = WorkoutCompletionToken(
            id: token.id, sessionId: token.sessionId, kind: token.kind, stage: token.stage,
            completedAt: token.completedAt, validUntil: token.validUntil.addingTimeInterval(86_400),
            sourceDeviceName: token.sourceDeviceName, verifiedDurationSeconds: token.verifiedDurationSeconds,
            averageFusedScore: token.averageFusedScore, sensorMode: token.sensorMode, signature: token.signature
        )
        #expect(policy.decision(for: tampered, now: now, lockEngagedAt: nil, appliedTokenIds: []) == .ignoreBadSignature)

        #expect(policy.decision(for: token, now: now.addingTimeInterval(3_601), lockEngagedAt: nil, appliedTokenIds: []) == .ignoreExpired)
        #expect(policy.decision(for: token, now: now.addingTimeInterval(-600), lockEngagedAt: nil, appliedTokenIds: []) == .ignoreFromTheFuture)
        #expect(policy.decision(for: token, now: now, lockEngagedAt: nil, appliedTokenIds: [token.id]) == .ignoreAlreadyApplied)

        let stale = signedToken(completedAt: now.addingTimeInterval(-1_200), validFor: 7_200)
        #expect(policy.decision(for: stale, now: now, lockEngagedAt: now, appliedTokenIds: []) == .ignoreStale)
    }

    @Test("Finishing on the Mac just before the phone's slot starts still clears it (grace window)")
    func graceWindow() {
        let token = signedToken(completedAt: now.addingTimeInterval(-120))
        let decision = UnlockClearingPolicy().decision(for: token, now: now, lockEngagedAt: now, appliedTokenIds: [])
        #expect(decision == .clear(until: token.validUntil))
    }

    @Test("Two fakes sharing one database see each other's tokens, deduplicated by session")
    func sharedDatabase() async throws {
        let database = InMemoryUnlockTokenDatabase()
        let mac = InMemoryUnlockTokenSync(database: database)
        let phone = InMemoryUnlockTokenSync(database: database)

        let updates = await phone.tokenUpdates()
        let token = signedToken()
        try await mac.publish(token)
        try await mac.publish(token)

        var iterator = updates.makeAsyncIterator()
        let received = await iterator.next()
        #expect(received == token)

        let fetched = try await phone.fetchTokens(completedSince: now.addingTimeInterval(-60))
        #expect(fetched == [token])
        #expect(await database.recordCount == 1)
        #expect(try await phone.fetchTokens(completedSince: now.addingTimeInterval(60)).isEmpty)
    }
}
