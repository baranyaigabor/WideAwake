import Foundation
import OSLog
import SharedKit

/// Reads and writes the persistent application settings.
public protocol ConfigStoring: AnyObject {
    /// Returns the stored settings, or the defaults when nothing usable is stored.
    func load() -> AppConfig

    /// Persists the given settings.
    /// - Throws: `ConfigStoreError` when the file cannot be written.
    func save(_ config: AppConfig) throws
}

/// Failures that can occur while persisting settings.
public enum ConfigStoreError: Error, Equatable {
    case directoryCreationFailed(String)
    case encodingFailed(String)
    case writeFailed(String)
}

/// JSON backed store for `AppConfig` located in `~/Library/Application Support/WideAwake/config.json`.
///
/// The file is written atomically with `0600` permissions inside a `0700` directory. A missing or
/// unreadable file never aborts the app: the store logs the problem and falls back to the defaults.
public final class ConfigStore: ConfigStoring {
    private static let filePermissions: Int = 0o600
    private static let directoryPermissions: Int = 0o700

    private let baseURL: URL
    private let fileManager: FileManager
    private let logger: Logger
    private let lock = NSLock()

    /// Creates a store.
    /// - Parameters:
    ///   - baseURL: Directory that contains `config.json`. Defaults to the Application Support directory.
    ///   - fileManager: File manager used for all disk access.
    ///   - logger: Logger that receives load and save problems.
    public init(
        baseURL: URL = WideAwakeConstants.applicationSupportDirectory(),
        fileManager: FileManager = .default,
        logger: Logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "ConfigStore")
    ) {
        self.baseURL = baseURL
        self.fileManager = fileManager
        self.logger = logger
    }

    /// Location of the JSON settings file.
    public var fileURL: URL {
        baseURL.appendingPathComponent(WideAwakeConstants.configFileName, isDirectory: false)
    }

    /// Returns the stored settings, or `AppConfig()` when the file is missing, unreadable or corrupt.
    public func load() -> AppConfig {
        lock.lock()
        defer { lock.unlock() }

        guard fileManager.fileExists(atPath: fileURL.path) else {
            return AppConfig()
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            logger.error("Failed to load settings, using defaults: \(error.localizedDescription, privacy: .public)")
            return AppConfig()
        }
    }

    /// Writes the settings atomically and restricts the file to the current user.
    /// - Throws: `ConfigStoreError` when the directory, encoding or write step fails.
    public func save(_ config: AppConfig) throws {
        lock.lock()
        defer { lock.unlock() }

        do {
            try prepareDirectory()
            let data = try encode(config)
            try writeAtomically(data)
        } catch let error as ConfigStoreError {
            logger.error("Failed to save settings: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    private func prepareDirectory() throws {
        do {
            try fileManager.createDirectory(
                at: baseURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: Self.directoryPermissions]
            )
        } catch {
            throw ConfigStoreError.directoryCreationFailed(error.localizedDescription)
        }
    }

    private func encode(_ config: AppConfig) throws -> Data {
        do {
            return try AppConfig.makeEncoder().encode(config)
        } catch {
            throw ConfigStoreError.encodingFailed(error.localizedDescription)
        }
    }

    private func writeAtomically(_ data: Data) throws {
        let temporaryURL = baseURL.appendingPathComponent(".config-\(UUID().uuidString).tmp", isDirectory: false)
        let created = fileManager.createFile(
            atPath: temporaryURL.path,
            contents: data,
            attributes: [.posixPermissions: Self.filePermissions]
        )
        guard created else {
            throw ConfigStoreError.writeFailed("Could not create temporary file at \(temporaryURL.path)")
        }
        do {
            if fileManager.fileExists(atPath: fileURL.path) {
                _ = try fileManager.replaceItemAt(fileURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: fileURL)
            }
            try fileManager.setAttributes([.posixPermissions: Self.filePermissions], ofItemAtPath: fileURL.path)
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw ConfigStoreError.writeFailed(error.localizedDescription)
        }
    }
}
