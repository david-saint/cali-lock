#if canImport(CloudKit) && !os(watchOS)
import CloudKit
import Foundation

/// `ProfileSyncing` over the user's private CloudKit database (shared by macOS and iOS).
///
/// Stores a single `UserScheduleProfile` record (`primary-profile`) carrying the user's active hours,
/// equipment, resting heart rate, progression stage, and recent workout history so Mac and iPhone
/// stay aligned without overwriting each other's completed sessions.
public actor CloudKitProfileSync: ProfileSyncing {
    public static let subscriptionID = "calilock-profile-subscription"

    private let database: CKDatabase

    public init(containerIdentifier: String = UnlockSyncConstants.cloudKitContainer) {
        self.database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
    }

    public func publish(_ snapshot: SyncedProfileSnapshot) async throws {
        let recordID = CKRecord.ID(recordName: ProfileRecordCodec.singletonRecordName)
        let record = CKRecord(recordType: ProfileRecordCodec.recordType, recordID: recordID)
        for (key, value) in try ProfileRecordCodec.fields(for: snapshot) {
            record[key] = CloudKitUnlockSync.recordValue(value)
        }
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
    }

    public func fetchLatest() async throws -> SyncedProfileSnapshot? {
        let recordID = CKRecord.ID(recordName: ProfileRecordCodec.singletonRecordName)
        do {
            let record = try await database.record(for: recordID)
            let fields = Self.fields(of: record)
            return try ProfileRecordCodec.snapshot(fromRecordType: record.recordType, fields: fields)
        } catch let ckError as CKError where ckError.code == .unknownItem {
            return nil
        }
    }

    /// Saves a silent-push subscription on `UserScheduleProfile` updates (idempotent).
    public func ensureSubscription() async throws {
        let subscription = CKQuerySubscription(
            recordType: ProfileRecordCodec.recordType,
            predicate: NSPredicate(value: true),
            subscriptionID: Self.subscriptionID,
            options: [.firesOnRecordCreation, .firesOnRecordUpdate]
        )
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
    }

    private static func fields(of record: CKRecord) -> [String: UnlockRecordValue] {
        typealias F = ProfileRecordCodec.Field
        var mapped: [String: UnlockRecordValue] = [:]
        for key in record.allKeys() {
            let raw = record[key]
            if key == F.schemaVersion, let number = raw as? NSNumber {
                mapped[key] = .int(number.int64Value)
            } else if key == F.updatedAt, let date = raw as? Date {
                mapped[key] = .date(date)
            } else if let string = raw as? String {
                mapped[key] = .string(string)
            }
        }
        return mapped
    }
}
#endif
