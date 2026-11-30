#if canImport(CloudKit) && !os(watchOS)
import CloudKit
import Foundation
#if os(macOS)
import Security
#endif

/// `UnlockTokenSyncing` over the user's private CloudKit database (shared by macOS and iOS).
///
/// Records are written with ``UnlockTokenRecordCodec`` (one per session, so retries overwrite). A
/// `CKQuerySubscription` sends a silent push on every new token; the app forwards that push to
/// ``ingestRemoteNotification(now:)``, which fetches and yields anything new.
///
/// Note: The `WorkoutCompletionToken` CloudKit record type requires `completedAt` to be marked
/// queryable and sortable in the CloudKit schema.
public actor CloudKitUnlockSync: UnlockTokenSyncing {
    public static let subscriptionID = "calilock-token-subscription"

    private let database: CKDatabase
    private var continuations: [UUID: AsyncStream<WorkoutCompletionToken>.Continuation] = [:]
    private var seenTokenIds: Set<UUID> = []
    private var lastFetch: Date

    public init(containerIdentifier: String = UnlockSyncConstants.cloudKitContainer, now: Date = Date()) {
        self.database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        self.lastFetch = now.addingTimeInterval(-3_600)
    }

    /// Returns `true` when the running process holds the CloudKit entitlement required to construct
    /// `CKContainer(identifier:)` safely.
    ///
    /// Calling `CKContainer(identifier:)` without `com.apple.developer.icloud-services` (for example in
    /// ad-hoc macOS builds, Personal Team iOS builds, or `swift test`) raises an uncatchable `CKException`.
    public static func hasCloudKitEntitlement() -> Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        guard let services = SecTaskCopyValueForEntitlement(
            task,
            "com.apple.developer.icloud-services" as CFString,
            nil
        ) as? [String] else {
            return false
        }
        return services.contains("CloudKit")
        #elseif os(iOS)
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let raw = String(decoding: data, as: UTF8.self) as String? else {
            return false
        }
        return raw.contains("com.apple.developer.icloud-services")
        #else
        return false
        #endif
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
