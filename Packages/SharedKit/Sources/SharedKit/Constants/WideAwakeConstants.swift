import Foundation

/// Identifiers and timing values shared by the app, the privileged helper and the CLI.
public enum WideAwakeConstants {
    public static let appName = "WideAwake"
    public static let cliName = "wideawake"
    public static let bundleIdentifierPrefix = "com.local.wideawake"
    public static let appBundleIdentifier = "com.local.wideawake.app"
    public static let helperBundleIdentifier = "com.local.wideawake.helper"
    public static let machServiceName = "com.local.wideawake.helper.xpc"
    public static let keychainService = "com.local.wideawake.app"
    public static let launchDaemonPlistName = "com.local.wideawake.helper.plist"
    public static let minimumMacOSMajorVersion = 13

    /// Interval at which the app sends heartbeats to the helper.
    public static let heartbeatInterval: TimeInterval = 3
    /// Maximum heartbeat silence the helper tolerates before restoring defaults.
    public static let watchdogTimeout: TimeInterval = 10
    /// Interval at which the helper checks the last heartbeat timestamp.
    public static let watchdogCheckInterval: TimeInterval = 2

    public static let controlSocketFileName = "control.sock"
    public static let configFileName = "config.json"

    /// Directory that stores the JSON settings and the control socket.
    public static func applicationSupportDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(appName, isDirectory: true)
    }

    /// Location of the Unix domain socket used by the CLI to reach the running app.
    public static func controlSocketURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        applicationSupportDirectory(homeDirectory: homeDirectory)
            .appendingPathComponent(controlSocketFileName, isDirectory: false)
    }
}
