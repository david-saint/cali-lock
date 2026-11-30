import CaliLockCore
import Foundation

// MARK: - Applying incoming tokens

/// Applies completion tokens (from this phone or the Mac) to the local lock.
///
/// Every token goes through `UnlockClearingPolicy`; a token that clears is remembered in the App Group so a
/// replay never lifts a later lock, and the shared state records `clearedUntil` so the DeviceActivity monitor
/// does not raise a slot that the token already covers.
@MainActor
public final class UnlockSyncController {
    private let sync: any UnlockTokenSyncing
    private let store: SharedLockStore
    private let policy: UnlockClearingPolicy
    private let onClear: @MainActor (Date) -> Void
    private var listener: Task<Void, Never>?

    public init(
        sync: any UnlockTokenSyncing,
        store: SharedLockStore,
        policy: UnlockClearingPolicy = UnlockClearingPolicy(),
        onClear: @escaping @MainActor (Date) -> Void
    ) {
        self.sync = sync
        self.store = store
        self.policy = policy
        self.onClear = onClear
    }

    deinit {
        listener?.cancel()
    }

    /// Publishes a token earned on this phone.
    public func publish(_ token: WorkoutCompletionToken) async {
        store.markApplied(token.id)
        try? await sync.publish(token)
    }

    /// Starts listening for tokens from the other device.
    public func start() {
        listener?.cancel()
        let sync = self.sync
        listener = Task { [weak self] in
            let updates = await sync.tokenUpdates()
            for await token in updates {
                guard !Task.isCancelled else { return }
                self?.receive(token, now: Date())
            }
        }
    }

    /// Catches up on tokens missed while suspended.
    public func catchUp(now: Date) async {
        let since = now.addingTimeInterval(-6 * 3_600)
        guard let tokens = try? await sync.fetchTokens(completedSince: since) else { return }
        for token in tokens {
            receive(token, now: now)
        }
    }

    /// Applies one token; returns the decision for tests and diagnostics.
    @discardableResult
    public func receive(_ token: WorkoutCompletionToken, now: Date) -> UnlockClearDecision {
        let state = store.loadState()
        let decision = policy.decision(
            for: token,
            now: now,
            lockEngagedAt: state?.lockEngagedAt,
            appliedTokenIds: store.appliedTokenIds()
        )
        if case let .clear(until) = decision {
            store.markApplied(token.id)
            store.updateState(now: now) {
                $0.clearedUntil = max($0.clearedUntil ?? until, until)
                $0.lockEngagedAt = nil
            }
            onClear(until)
        }
        return decision
    }
}

// MARK: - Live CloudKit adapter

#if canImport(CloudKit)
import CloudKit

/// `UnlockTokenSyncing` over the user's private CloudKit database.
///
/// Records are written with ``UnlockTokenRecordCodec`` (one per session, so retries overwrite). A
/// `CKQuerySubscription` sends a silent push on every new token; the app forwards that push to
/// ``ingestRemoteNotification()``, which fetches and yields anything new.
public actor CloudKitUnlockSync: UnlockTokenSyncing {
    public static let subscriptionID = "calilock-token-subscription"

    private let database: CKDatabase
    private var continuations: [UUID: AsyncStream<WorkoutCompletionToken>.Continuation] = [:]
    private var seenTokenIds: Set<UUID> = []
    private var lastFetch: Date

    public init(containerIdentifier: String = CaliLockAppGroup.cloudKitContainer, now: Date = Date()) {
        self.database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        self.lastFetch = now.addingTimeInterval(-3_600)
    }

    public func publish(_ token: WorkoutCompletionToken) async throws {
        let record = CKRecord(
            recordType: UnlockTokenRecordCodec.recordType,
            recordID: CKRecord.ID(recordName: UnlockTokenRecordCodec.recordName(for: token))
        )
        for (key, value) in UnlockTokenRecordCodec.fields(for: token) {
            record[key] = Self.recordValue(value)
        }
        seenTokenIds.insert(token.id)
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
    }

    public func fetchTokens(completedSince date: Date) async throws -> [WorkoutCompletionToken] {
        let predicate = NSPredicate(format: "%K >= %@", UnlockTokenRecordCodec.Field.completedAt, date as NSDate)
        let query = CKQuery(recordType: UnlockTokenRecordCodec.recordType, predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: UnlockTokenRecordCodec.Field.completedAt, ascending: true)]
        let (results, _) = try await database.records(matching: query, resultsLimit: 50)
        return results.compactMap { _, result in
            guard let record = try? result.get() else { return nil }
            return try? UnlockTokenRecordCodec.token(fromRecordType: record.recordType, fields: Self.fields(of: record))
        }
    }

    public func tokenUpdates() async -> AsyncStream<WorkoutCompletionToken> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<WorkoutCompletionToken>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeContinuation(id) }
        }
        return stream
    }

    /// Saves the silent-push subscription (idempotent).
    public func ensureSubscription() async throws {
        let subscription = CKQuerySubscription(
            recordType: UnlockTokenRecordCodec.recordType,
            predicate: NSPredicate(value: true),
            subscriptionID: Self.subscriptionID,
            options: [.firesOnRecordCreation, .firesOnRecordUpdate]
        )
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
    }

    /// Call from the app delegate's silent-push handler (and on foreground) to pull new tokens.
    public func ingestRemoteNotification(now: Date = Date()) async {
        let since = lastFetch.addingTimeInterval(-120)
        guard let tokens = try? await fetchTokens(completedSince: since) else { return }
        lastFetch = now
        for token in tokens where !seenTokenIds.contains(token.id) {
            seenTokenIds.insert(token.id)
            for continuation in continuations.values {
                continuation.yield(token)
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        continuations[id] = nil
    }

    // MARK: Field mapping

    static func recordValue(_ value: UnlockRecordValue) -> any CKRecordValue {
        switch value {
        case let .string(string): string as NSString
        case let .int(int): NSNumber(value: int)
        case let .double(double): NSNumber(value: double)
        case let .date(date): date as NSDate
        }
    }

    static func fields(of record: CKRecord) -> [String: UnlockRecordValue] {
        typealias F = UnlockTokenRecordCodec.Field
        let ints: Set<String> = [F.schemaVersion, F.stage, F.verifiedDurationSeconds]
        let doubles: Set<String> = [F.averageFusedScore]
        let dates: Set<String> = [F.completedAt, F.validUntil]
        var fields: [String: UnlockRecordValue] = [:]
        for key in record.allKeys() {
            let raw = record[key]
            if ints.contains(key), let number = raw as? NSNumber {
                fields[key] = .int(number.int64Value)
            } else if doubles.contains(key), let number = raw as? NSNumber {
                fields[key] = .double(number.doubleValue)
            } else if dates.contains(key), let date = raw as? Date {
                fields[key] = .date(date)
            } else if let string = raw as? String {
                fields[key] = .string(string)
            }
        }
        return fields
    }
}
#endif
