import AppKit
import Foundation
import SharedKit

/// Installation state of the `wideawake` command line symlink.
enum CLIInstallState: Equatable {
    case bundledBinaryMissing
    case notInstalled
    case installed
    case pointsElsewhere(String)
    case blockedByExistingFile
}

/// Failures raised while installing or removing the command line symlink.
enum CLIInstallerError: Error, Equatable, LocalizedError {
    case bundledBinaryMissing
    case cancelled
    case permissionDenied(manualCommand: String)
    case blockedByExistingFile(String)
    case notOwnedByWideAwake(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .bundledBinaryMissing:
            return "The wideawake command line tool is missing from the app bundle."
        case .cancelled:
            return nil
        case .permissionDenied(let command):
            return "Administrator rights are required. Run this command in Terminal: \(command)"
        case .blockedByExistingFile(let path):
            return "A file that is not a WideAwake link already exists at \(path)."
        case .notOwnedByWideAwake(let path):
            return "The link at \(path) does not point to this app and was left untouched."
        case .failed(let reason):
            return reason
        }
    }
}

/// Abstraction over the command line installer so the coordinator can be tested.
protocol CLIInstalling: AnyObject {
    /// Current installation state.
    func state() -> CLIInstallState

    /// Creates the symlink.
    /// - Throws: `CLIInstallerError` when the link cannot be created.
    func install() throws

    /// Removes the symlink created by `install()`.
    /// - Throws: `CLIInstallerError` when the link cannot be removed.
    func uninstall() throws
}

/// Manages the `/usr/local/bin/wideawake` symlink that points to the CLI embedded in the app bundle.
///
/// The installer never starts a shell. When the process lacks permission to write into the target
/// directory it reports the equivalent command so the user can run it with `sudo`.
final class CLIInstaller: CLIInstalling {
    /// Default directory that is part of the standard `PATH`.
    static let defaultInstallDirectory = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)

    private let installDirectory: URL
    private let bundledBinaryURL: URL
    private let fileManager: FileManager

    /// Creates an installer.
    /// - Parameters:
    ///   - installDirectory: Directory that receives the symlink.
    ///   - bundledBinaryURL: Location of the CLI inside the app bundle.
    ///   - fileManager: File manager used for all disk access.
    init(
        installDirectory: URL = CLIInstaller.defaultInstallDirectory,
        bundledBinaryURL: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(WideAwakeConstants.cliName)"),
        fileManager: FileManager = .default
    ) {
        self.installDirectory = installDirectory
        self.bundledBinaryURL = bundledBinaryURL
        self.fileManager = fileManager
    }

    /// Location of the symlink.
    var linkURL: URL {
        installDirectory.appendingPathComponent(WideAwakeConstants.cliName, isDirectory: false)
    }

    /// Command the user can run in Terminal when the app lacks permission.
    var manualInstallCommand: String {
        "sudo ln -sf \"\(bundledBinaryURL.path)\" \"\(linkURL.path)\""
    }

    func state() -> CLIInstallState {
        guard fileManager.fileExists(atPath: bundledBinaryURL.path) else { return .bundledBinaryMissing }
        guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: linkURL.path) else {
            return existsAtLink ? .blockedByExistingFile : .notInstalled
        }
        return destination == bundledBinaryURL.path ? .installed : .pointsElsewhere(destination)
    }

    func install() throws {
        switch state() {
        case .bundledBinaryMissing:
            throw CLIInstallerError.bundledBinaryMissing
        case .installed:
            return
        case .blockedByExistingFile:
            throw CLIInstallerError.blockedByExistingFile(linkURL.path)
        case .pointsElsewhere:
            try replaceLink()
        case .notInstalled:
            try createLink()
        }
    }

    func uninstall() throws {
        switch state() {
        case .installed:
            try removeLink()
        case .pointsElsewhere:
            throw CLIInstallerError.notOwnedByWideAwake(linkURL.path)
        case .blockedByExistingFile:
            throw CLIInstallerError.blockedByExistingFile(linkURL.path)
        case .bundledBinaryMissing, .notInstalled:
            return
        }
    }

    private var existsAtLink: Bool {
        (try? linkURL.checkResourceIsReachable()) ?? false
    }

    private func replaceLink() throws {
        try removeLink()
        try createLink()
    }

    private func createLink() throws {
        do {
            try fileManager.createDirectory(at: installDirectory, withIntermediateDirectories: true)
            try fileManager.createSymbolicLink(atPath: linkURL.path, withDestinationPath: bundledBinaryURL.path)
        } catch {
            guard Self.isPermissionError(error) else {
                throw CLIInstallerError.failed(error.localizedDescription)
            }
            let command = "/bin/mkdir -p \(Self.shellQuote(installDirectory.path)) && /bin/ln -sf \(Self.shellQuote(bundledBinaryURL.path)) \(Self.shellQuote(linkURL.path))"
            try runWithAdministratorPrivileges(command)
        }
    }

    private func removeLink() throws {
        do {
            try fileManager.removeItem(at: linkURL)
        } catch {
            guard Self.isPermissionError(error) else {
                throw CLIInstallerError.failed(error.localizedDescription)
            }
            let command = "/bin/rm -f \(Self.shellQuote(linkURL.path))"
            try runWithAdministratorPrivileges(command)
        }
    }

    private func runWithAdministratorPrivileges(_ shellCommand: String) throws {
        let scriptSource = "do shell script \"\(Self.appleScriptEscape(shellCommand))\" with administrator privileges"
        guard let script = NSAppleScript(source: scriptSource) else {
            throw CLIInstallerError.permissionDenied(manualCommand: manualInstallCommand)
        }
        var errorInfo: NSDictionary?
        _ = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            if let code = errorInfo[NSAppleScript.errorNumber] as? Int, code == -128 {
                throw CLIInstallerError.cancelled
            }
            throw CLIInstallerError.permissionDenied(manualCommand: manualInstallCommand)
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteNoPermissionError
            || nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EACCES) || nsError.code == Int(EPERM))
    }

    private static func shellQuote(_ path: String) -> String {
        "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func appleScriptEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
