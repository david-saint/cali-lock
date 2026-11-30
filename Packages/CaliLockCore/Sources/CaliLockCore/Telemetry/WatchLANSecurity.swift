import CryptoKit
import Foundation
import Network
import Security

// MARK: - Watch LAN Pairing Security (TLS-PSK)

/// Errors thrown while deriving or persisting a Watch ↔ Mac LAN pairing credential.
public enum WatchLANPairingError: Error, Sendable, Equatable, LocalizedError {
    case passcodeTooShort(minimumLength: Int)
    case rawKeyTooShort(minimumBytes: Int)
    case keychainFailure(status: OSStatus)

    public var errorDescription: String? {
        switch self {
        case .passcodeTooShort(let minimumLength):
            return "Pairing passcode must contain at least \(minimumLength) non-whitespace characters."
        case .rawKeyTooShort(let minimumBytes):
            return "Pre-shared pairing key must be at least \(minimumBytes) bytes."
        case .keychainFailure(let status):
            return "Keychain operation failed with status \(status)."
        }
    }
}

/// Mutually authenticated TLS-PSK credential shared between `CaliLockWatch` (`MacBonjourStreamer`)
/// and `CaliLockMac` (`WatchLANReceiver`) over `_calilock._tcp`.
public struct WatchLANPairingCredential: Sendable, Equatable {
    /// Default PSK identity advertised during the TLS-PSK handshake.
    public static let defaultIdentity = "calilock-watch-lan-v1"
    /// Minimum passcode length for derived pairing secrets.
    public static let minimumPasscodeLength = 6
    /// Minimum raw pre-shared key byte length (128-bit floor).
    public static let minimumRawKeyBytes = 16

    public let preSharedKey: Data
    public let identity: String

    /// Derives a 256-bit pre-shared key from a user pairing passcode using HMAC-SHA256 domain separation.
    public init(
        passcode: String,
        identity: String = WatchLANPairingCredential.defaultIdentity
    ) throws {
        let normalized = passcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count >= Self.minimumPasscodeLength else {
            throw WatchLANPairingError.passcodeTooShort(minimumLength: Self.minimumPasscodeLength)
        }
        let cleanIdentity = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveIdentity = cleanIdentity.isEmpty ? Self.defaultIdentity : cleanIdentity

        let key = SymmetricKey(data: Data(normalized.utf8))
        let domainInput = Data("calilock.lan.psk.v1:\(effectiveIdentity)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: domainInput, using: key)
        self.preSharedKey = Data(mac)
        self.identity = effectiveIdentity
    }

    /// Creates a credential directly from a high-entropy pre-shared key blob (at least 16 bytes).
    public init(
        rawKey: Data,
        identity: String = WatchLANPairingCredential.defaultIdentity
    ) throws {
        guard rawKey.count >= Self.minimumRawKeyBytes else {
            throw WatchLANPairingError.rawKeyTooShort(minimumBytes: Self.minimumRawKeyBytes)
        }
        let cleanIdentity = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preSharedKey = rawKey
        self.identity = cleanIdentity.isEmpty ? Self.defaultIdentity : cleanIdentity
    }

    /// Generates a cryptographically random 256-bit pre-shared pairing key.
    public static func generateRandom(
        identity: String = WatchLANPairingCredential.defaultIdentity
    ) -> WatchLANPairingCredential {
        let key = SymmetricKey(size: .bits256)
        let rawData = key.withUnsafeBytes { Data($0) }
        // Safe because 256 bits == 32 bytes >= 16 bytes.
        return try! WatchLANPairingCredential(rawKey: rawData, identity: identity)
    }
}

/// Builds mutually authenticated, encrypted TLS-PSK `NWParameters` for `_calilock._tcp` peer-to-peer links.
public enum WatchLANSecurity {
    /// RFC 5487 TLS 1.2 PSK AEAD cipher suite codepoints supported by Apple's Security.framework.
    public static let pskCipherSuiteCodepoints: [UInt16] = [
        UInt16(TLS_PSK_WITH_AES_256_GCM_SHA384),
        UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)
    ]

    /// Constructs TLS-PSK + TCP `NWParameters` with peer-to-peer AWDL enabled.
    ///
    /// Both `MacBonjourStreamer` (listener) and `WatchLANReceiver` (client) MUST use matching
    /// credentials; any peer lacking the pre-shared key fails during the TLS handshake before
    /// `NWConnection` reaches `.ready`, preventing biometric eavesdropping and fallback hijacking.
    public static func makeTLSNetworkParameters(
        credential: WatchLANPairingCredential
    ) -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 10
        tcpOptions.keepaliveInterval = 5
        tcpOptions.keepaliveCount = 3

        let tlsOptions = makeTLSOptions(credential: credential)
        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        parameters.includePeerToPeer = true
        return parameters
    }

    /// Configures `NWProtocolTLS.Options` for mutual TLS 1.2 PSK AEAD authentication.
    public static func makeTLSOptions(
        credential: WatchLANPairingCredential
    ) -> NWProtocolTLS.Options {
        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions

        let pskDispatchData = credential.preSharedKey.withUnsafeBytes { bytes in
            DispatchData(bytes: bytes)
        }
        let identityBytes = Data(credential.identity.utf8)
        let identityDispatchData = identityBytes.withUnsafeBytes { bytes in
            DispatchData(bytes: bytes)
        }

        sec_protocol_options_add_pre_shared_key(
            secOptions,
            pskDispatchData as __DispatchData,
            identityDispatchData as __DispatchData
        )
        sec_protocol_options_set_tls_pre_shared_key_identity_hint(
            secOptions,
            identityDispatchData as __DispatchData
        )

        for codepoint in pskCipherSuiteCodepoints {
            if let suite = tls_ciphersuite_t(rawValue: codepoint) {
                sec_protocol_options_append_tls_ciphersuite(secOptions, suite)
            }
        }

        // Apple Security.framework PSK cipher suites negotiate over TLS 1.2.
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(secOptions, .TLSv12)

        return tlsOptions
    }
}

// MARK: - Pairing Key Storage Protocol & Keychain Store

/// Abstraction for loading and persisting the Watch ↔ Mac TLS-PSK pairing credential.
public protocol WatchLANPairingProviding: Sendable {
    func loadCredential() -> WatchLANPairingCredential?
    func saveCredential(_ credential: WatchLANPairingCredential) throws
    func clearCredential() throws
}

/// Keychain-backed store for the Watch ↔ Mac TLS-PSK pairing key.
public final class KeychainWatchLANPairingStore: WatchLANPairingProviding, Sendable {
    public static let defaultService = "com.saint.calilock.watch.lan.psk"
    public static let defaultAccount = "pairing-key-v1"

    public let service: String
    public let account: String

    public init(
        service: String = KeychainWatchLANPairingStore.defaultService,
        account: String = KeychainWatchLANPairingStore.defaultAccount
    ) {
        self.service = service
        self.account = account
    }

    public func loadCredential() -> WatchLANPairingCredential? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? WatchLANPairingCredential(rawKey: data)
    }

    public func saveCredential(_ credential: WatchLANPairingCredential) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: credential.preSharedKey
        ]

        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            attributesToUpdate as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = credential.preSharedKey
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw WatchLANPairingError.keychainFailure(status: addStatus)
            }
            return
        }

        throw WatchLANPairingError.keychainFailure(status: updateStatus)
    }

    public func clearCredential() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WatchLANPairingError.keychainFailure(status: status)
        }
    }
}

/// In-memory pairing store for deterministic unit tests and ephemeral preview environments.
public final class InMemoryWatchLANPairingStore: WatchLANPairingProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: WatchLANPairingCredential?

    public init(credential: WatchLANPairingCredential? = nil) {
        self.stored = credential
    }

    public func loadCredential() -> WatchLANPairingCredential? {
        lock.withLock { stored }
    }

    public func saveCredential(_ credential: WatchLANPairingCredential) throws {
        lock.withLock { stored = credential }
    }

    public func clearCredential() throws {
        lock.withLock { stored = nil }
    }
}
