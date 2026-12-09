import Foundation

// MARK: - Synced Profile Snapshot

/// Cross-device schedule, settings, and progression snapshot stored in the user's private CloudKit database.
public struct SyncedProfileSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maxSyncedHistoryEntries = 180

    public let schemaVersion: Int
    public let updatedAt: Date
    public let sourceDeviceName: String
    public let activeHours: ActiveHoursSchedule
    public let equipment: UserEquipmentConfig
    public let restingHeartRateBPM: Double
    public let customSnackIntervalMinutes: Int?
    public let partnerPINEnabled: Bool
    public let currentStage: ProgressionStage
    public let startedAt: Date
    public let exerciseDebtMinutes: Int
    public let history: [SessionLogEntry]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        updatedAt: Date,
        sourceDeviceName: String,
        activeHours: ActiveHoursSchedule,
        equipment: UserEquipmentConfig,
        restingHeartRateBPM: Double,
        customSnackIntervalMinutes: Int?,
        partnerPINEnabled: Bool,
        currentStage: ProgressionStage,
        startedAt: Date,
        exerciseDebtMinutes: Int,
        history: [SessionLogEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.sourceDeviceName = sourceDeviceName
        self.activeHours = activeHours
        self.equipment = equipment
        self.restingHeartRateBPM = restingHeartRateBPM
        self.customSnackIntervalMinutes = customSnackIntervalMinutes
        self.partnerPINEnabled = partnerPINEnabled
        self.currentStage = currentStage
        self.startedAt = startedAt
        self.exerciseDebtMinutes = exerciseDebtMinutes
        self.history = Array(history.suffix(Self.maxSyncedHistoryEntries))
    }

    public init(from profile: UserProgressionProfile, deviceName: String, updatedAt: Date) {
        self.init(
            updatedAt: updatedAt,
            sourceDeviceName: deviceName,
            activeHours: profile.activeHours,
            equipment: profile.equipment,
            restingHeartRateBPM: profile.restingHeartRateBPM,
            customSnackIntervalMinutes: profile.customSnackIntervalMinutes,
            partnerPINEnabled: profile.partnerPINEnabled,
            currentStage: profile.currentStage,
            startedAt: profile.startedAt,
            exerciseDebtMinutes: profile.exerciseDebtMinutes,
            history: profile.history
        )
    }
}

// MARK: - Deterministic Conflict-Free Merger

public struct ProfileMergeResult: Equatable, Sendable {
    public let profile: UserProgressionProfile
    public let changed: Bool
    public let adoptedRemoteSchedule: Bool

    public init(profile: UserProgressionProfile, changed: Bool, adoptedRemoteSchedule: Bool) {
        self.profile = profile
        self.changed = changed
        self.adoptedRemoteSchedule = adoptedRemoteSchedule
    }
}

/// Deterministically merges a remote `SyncedProfileSnapshot` into a local `UserProgressionProfile`.
///
/// - `history`: union by `SessionLogEntry.id` (preferring an entry that has `reportedRPE` logged).
/// - `startedAt`: earliest start date across devices so tendon-prep progress is never lost.
/// - Schedule & settings (`activeHours`, `equipment`, `restingHeartRateBPM`, `customSnackIntervalMinutes`,
///   `partnerPINEnabled`, `currentStage`, `exerciseDebtMinutes`): last-writer-wins by `updatedAt`.
public enum ProfileSyncMerger {
    public static func merge(
        local: UserProgressionProfile,
        localUpdatedAt: Date,
        remote: SyncedProfileSnapshot
    ) -> ProfileMergeResult {
        var merged = local
        let remoteIsNewer = remote.updatedAt > localUpdatedAt

        // Always keep the earliest tendon-prep origin date.
        if remote.startedAt < merged.startedAt {
            merged.startedAt = remote.startedAt
        }

        // Union history entries by ID, preferring whichever side recorded RPE.
        var byId: [UUID: SessionLogEntry] = [:]
        byId.reserveCapacity(local.history.count + remote.history.count)
        for entry in local.history {
            byId[entry.id] = entry
        }
        for remoteEntry in remote.history {
            if let existing = byId[remoteEntry.id] {
                if existing.reportedRPE == nil && remoteEntry.reportedRPE != nil {
                    byId[remoteEntry.id] = remoteEntry
                }
            } else {
                byId[remoteEntry.id] = remoteEntry
            }
        }
        let sortedHistory = byId.values.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        merged.history = sortedHistory

        var adoptedRemoteSchedule = false
        if remoteIsNewer {
            if merged.activeHours != remote.activeHours
                || merged.customSnackIntervalMinutes != remote.customSnackIntervalMinutes {
                adoptedRemoteSchedule = true
            }
            merged.activeHours = remote.activeHours
            merged.equipment = remote.equipment
            merged.restingHeartRateBPM = remote.restingHeartRateBPM
            merged.customSnackIntervalMinutes = remote.customSnackIntervalMinutes
            merged.partnerPINEnabled = remote.partnerPINEnabled
            merged.currentStage = remote.currentStage
            merged.exerciseDebtMinutes = min(
                max(0, remote.exerciseDebtMinutes),
                merged.maxExerciseDebtMinutes
            )
        } else if remote.currentStage > merged.currentStage {
            merged.currentStage = remote.currentStage
        }

        let changed = merged != local
        return ProfileMergeResult(
            profile: merged,
            changed: changed,
            adoptedRemoteSchedule: adoptedRemoteSchedule
        )
    }
}

// MARK: - CloudKit Field Codec

public enum ProfileRecordCodecError: Error, Equatable, Sendable {
    case wrongRecordType(String)
    case missingField(String)
    case invalidPayload
}

/// Maps `SyncedProfileSnapshot` to and from a flat CloudKit-style dictionary free of `CKRecord`.
public enum ProfileRecordCodec {
    public static let recordType = "UserScheduleProfile"
    public static let singletonRecordName = "primary-profile"

    public enum Field {
        public static let schemaVersion = "schemaVersion"
        public static let updatedAt = "updatedAt"
        public static let sourceDeviceName = "sourceDeviceName"
        public static let payloadJSON = "payloadJSON"
    }

    public static func fields(for snapshot: SyncedProfileSnapshot) throws -> [String: UnlockRecordValue] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        guard let json = String(data: data, encoding: .utf8) else {
            throw ProfileRecordCodecError.invalidPayload
        }
        return [
            Field.schemaVersion: .int(Int64(snapshot.schemaVersion)),
            Field.updatedAt: .date(snapshot.updatedAt),
            Field.sourceDeviceName: .string(snapshot.sourceDeviceName),
            Field.payloadJSON: .string(json)
        ]
    }

    public static func snapshot(
        fromRecordType type: String = recordType,
        fields: [String: UnlockRecordValue]
    ) throws -> SyncedProfileSnapshot {
        guard type == recordType else {
            throw ProfileRecordCodecError.wrongRecordType(type)
        }
        guard case let .string(json)? = fields[Field.payloadJSON],
              let data = json.data(using: .utf8) else {
            throw ProfileRecordCodecError.missingField(Field.payloadJSON)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(SyncedProfileSnapshot.self, from: data)
        } catch {
            throw ProfileRecordCodecError.invalidPayload
        }
    }
}

// MARK: - Transport Protocol & In-Memory Test Double

public protocol ProfileSyncing: Sendable {
    func publish(_ snapshot: SyncedProfileSnapshot) async throws
    func fetchLatest() async throws -> SyncedProfileSnapshot?
}

public actor InMemoryProfileSync: ProfileSyncing {
    private var latest: SyncedProfileSnapshot?
    private var publishCount = 0

    public init(initial: SyncedProfileSnapshot? = nil) {
        self.latest = initial
    }

    public func publish(_ snapshot: SyncedProfileSnapshot) async throws {
        publishCount += 1
        if let existing = latest, existing.updatedAt > snapshot.updatedAt {
            return
        }
        latest = snapshot
    }

    public func fetchLatest() async throws -> SyncedProfileSnapshot? {
        latest
    }

    public func publishedSnapshotCount() -> Int {
        publishCount
    }
}
