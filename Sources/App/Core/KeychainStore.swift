import Foundation
import OSLog
import Security
import SharedKit

/// Names of the secrets WideAwake keeps in the Keychain.
public enum SecretKey: String, CaseIterable, Sendable {
    case ntfyAuthToken = "ntfy_auth_token"
    case discordWebhookURL = "discord_webhook_url"
    case telegramBotToken = "telegram_bot_token"
}

/// Failures reported by a secret store.
public enum SecretStoreError: Error, Equatable {
    case encodingFailed
    case keychainFailure(status: Int32)
}

/// Abstraction over the place where secrets live so tests can avoid the real Keychain.
public protocol SecretStoring: AnyObject {
    /// Returns the secret stored for the key, or `nil` when none exists.
    func secret(for key: SecretKey) -> String?

    /// Stores or replaces the secret for the key.
    /// - Throws: `SecretStoreError` when the value cannot be stored.
    func setSecret(_ value: String, for key: SecretKey) throws

    /// Removes the secret for the key. Removing a missing secret is not an error.
    /// - Throws: `SecretStoreError` when the removal fails.
    func removeSecret(for key: SecretKey) throws
}

/// Keychain backed secret store using generic password items.
public final class KeychainStore: SecretStoring {
    private let service: String
    private let logger: Logger

    /// Creates a Keychain store.
    /// - Parameters:
    ///   - service: Value of `kSecAttrService` shared by all items.
    ///   - logger: Logger that receives Keychain failures.
    public init(
        service: String = WideAwakeConstants.keychainService,
        logger: Logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "KeychainStore")
    ) {
        self.service = service
        self.logger = logger
    }

    /// Returns the stored secret, or `nil` when it is missing or unreadable.
    public func secret(for key: SecretKey) -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            logger.error("Keychain read failed with status \(status, privacy: .public)")
            return nil
        }
    }

    /// Stores the secret, replacing an existing value.
    /// - Throws: `SecretStoreError` when encoding or the Keychain call fails.
    public func setSecret(_ value: String, for key: SecretKey) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery(for: key) as CFDictionary, attributes as CFDictionary)

        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            try addSecret(data, for: key)
        default:
            logger.error("Keychain update failed with status \(updateStatus, privacy: .public)")
            throw SecretStoreError.keychainFailure(status: updateStatus)
        }
    }

    /// Deletes the secret. A missing item counts as success.
    /// - Throws: `SecretStoreError` when the Keychain call fails.
    public func removeSecret(for key: SecretKey) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            logger.error("Keychain delete failed with status \(status, privacy: .public)")
            throw SecretStoreError.keychainFailure(status: status)
        }
    }

    private func addSecret(_ data: Data, for key: SecretKey) throws {
        var item = baseQuery(for: key)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            logger.error("Keychain add failed with status \(status, privacy: .public)")
            throw SecretStoreError.keychainFailure(status: status)
        }
    }

    private func baseQuery(for key: SecretKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
    }
}

/// Volatile secret store for unit tests.
public final class InMemorySecretStore: SecretStoring {
    private var storage: [SecretKey: String]
    private let lock = NSLock()

    /// Creates a store pre-filled with the given secrets.
    public init(initialSecrets: [SecretKey: String] = [:]) {
        storage = initialSecrets
    }

    public func secret(for key: SecretKey) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func setSecret(_ value: String, for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = value
    }

    public func removeSecret(for key: SecretKey) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = nil
    }
}
