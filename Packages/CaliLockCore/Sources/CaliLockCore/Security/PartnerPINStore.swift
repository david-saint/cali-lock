import CryptoKit
import Foundation
#if canImport(Security)
import Security
#endif

// MARK: - Errors & Stored Record

public enum PartnerPINError: Error, Equatable, Sendable {
    case invalidFormat
    case storageFailure(Int32)
}

/// Salted iterated SHA-256 digest of the optional Stage 4 Mastery Partner PIN.
/// Plaintext PINs are never persisted.
public struct PartnerPINRecord: Codable, Equatable, Sendable {
    public static let defaultIterations = 100_000

    public let saltHex: String
    public let hashHex: String
    public let iterations: Int
    public let updatedAt: Date

    public init(saltHex: String, hashHex: String, iterations: Int = defaultIterations, updatedAt: Date) {
        self.saltHex = saltHex
        self.hashHex = hashHex
        self.iterations = iterations
        self.updatedAt = updatedAt
    }
}

// MARK: - Cryptographic Helpers

public enum PartnerPINHasher {
    public static let minLength = 4
    public static let maxLength = 8

    /// Accepts 4–8 ASCII digits only.
    public static func isValidFormat(_ pin: String) -> Bool {
        let count = pin.utf8.count
        guard (minLength...maxLength).contains(count) else { return false }
        return pin.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    public static func makeRecord(
        for pin: String,
        iterations: Int = PartnerPINRecord.defaultIterations,
        now: Date = Date()
    ) throws -> PartnerPINRecord {
        guard isValidFormat(pin) else { throw PartnerPINError.invalidFormat }
        var rng = SystemRandomNumberGenerator()
        var saltBytes = [UInt8](repeating: 0, count: 16)
        for index in saltBytes.indices {
            saltBytes[index] = UInt8.random(in: 0...255, using: &rng)
        }
        let salt = Data(saltBytes)
        let digest = deriveDigest(pin: pin, salt: salt, iterations: max(1, iterations))
        return PartnerPINRecord(
            saltHex: hexEncode(salt),
            hashHex: hexEncode(digest),
            iterations: max(1, iterations),
            updatedAt: now
        )
    }

    public static func verify(candidate: String, against record: PartnerPINRecord) -> Bool {
        guard isValidFormat(candidate),
              let salt = hexDecode(record.saltHex),
              let expected = hexDecode(record.hashHex),
              record.iterations >= 1 else {
            return false
        }
        let derived = deriveDigest(pin: candidate, salt: salt, iterations: record.iterations)
        return constantTimeEqual(derived, expected)
    }

    private static func deriveDigest(pin: String, salt: Data, iterations: Int) -> Data {
        var current = Data(SHA256.hash(data: salt + Data(pin.utf8)))
        if iterations > 1 {
            for _ in 1..<iterations {
                var input = Data(capacity: salt.count + current.count)
                input.append(salt)
                input.append(current)
                current = Data(SHA256.hash(data: input))
            }
        }
        return current
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    private static func hexEncode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexDecode(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        func nibble(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 0x30...0x39: byte - 0x30
            case 0x61...0x66: byte - 0x61 + 10
            case 0x41...0x46: byte - 0x41 + 10
            default: nil
            }
        }
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            bytes.append((hi << 4) | lo)
        }
        return Data(bytes)
    }
}

// MARK: - Persistence Protocol & Stores

public protocol PartnerPINStoring: Sendable {
    func loadRecord() -> PartnerPINRecord?
    func saveRecord(_ record: PartnerPINRecord) throws
    func deleteRecord() throws
}

public final class InMemoryPartnerPINStore: PartnerPINStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var record: PartnerPINRecord?

    public init(initial: PartnerPINRecord? = nil) {
        self.record = initial
    }

    public func loadRecord() -> PartnerPINRecord? {
        lock.withLock { record }
    }

    public func saveRecord(_ record: PartnerPINRecord) throws {
        lock.withLock { self.record = record }
    }

    public func deleteRecord() throws {
        lock.withLock { self.record = nil }
    }
}

#if canImport(Security)
/// Stores the Partner PIN hash record in the local device Keychain (`AfterFirstUnlockThisDeviceOnly`).
public struct KeychainPartnerPINStore: PartnerPINStoring, Sendable {
    public let service: String
    public let account: String

    public init(
        service: String = "com.saint.calilock.partner-pin",
        account: String = "mastery-partner-pin"
    ) {
        self.service = service
        self.account = account
    }

    public func loadRecord() -> PartnerPINRecord? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PartnerPINRecord.self, from: data)
    }

    public func saveRecord(_ record: PartnerPINRecord) throws {
        let data = try JSONEncoder().encode(record)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw PartnerPINError.storageFailure(addStatus)
            }
            return
        }
        throw PartnerPINError.storageFailure(updateStatus)
    }

    public func deleteRecord() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PartnerPINError.storageFailure(status)
        }
    }
}
#endif

// MARK: - Manager

/// Coordinates Stage 4 Mastery's optional friend-held Partner PIN lifecycle.
public final class PartnerPINManager: Sendable {
    private let store: any PartnerPINStoring
    private let iterations: Int

    public init(
        store: any PartnerPINStoring,
        iterations: Int = PartnerPINRecord.defaultIterations
    ) {
        self.store = store
        self.iterations = max(1, iterations)
    }

    public var isConfigured: Bool {
        store.loadRecord() != nil
    }

    public func setPIN(_ pin: String, now: Date = Date()) throws {
        let record = try PartnerPINHasher.makeRecord(for: pin, iterations: iterations, now: now)
        try store.saveRecord(record)
    }

    public func verifyPIN(_ candidate: String) -> Bool {
        guard let record = store.loadRecord() else { return false }
        return PartnerPINHasher.verify(candidate: candidate, against: record)
    }

    /// Removes the Partner PIN only after verifying the current PIN.
    @discardableResult
    public func clearPIN(verifying candidate: String) throws -> Bool {
        guard verifyPIN(candidate) else { return false }
        try store.deleteRecord()
        return true
    }
}
