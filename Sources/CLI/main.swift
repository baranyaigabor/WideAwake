import ArgumentParser
import Foundation
import SharedKit

/// Mode selection flags of `wideawake on`. At most one may be given.
enum ModeFlag: EnumerableFlag {
    case closedLid
    case offline
    case standard

    static func help(for value: ModeFlag) -> ArgumentHelp? {
        switch value {
        case .closedLid: return "Keep the Mac awake with the lid closed and Wi-Fi online."
        case .offline: return "Switch Wi-Fi off while the session runs."
        case .standard: return "Prevent idle sleep only; closing the lid still sleeps the Mac."
        }
    }

    var appMode: AppMode {
        switch self {
        case .closedLid: return .closedLidOnline
        case .offline: return .offline
        case .standard: return .standard
        }
    }
}

/// Options shared by every subcommand that talks to the app.
struct ConnectionOptions: ParsableArguments {
    @Option(name: .customLong("socket-path"), help: ArgumentHelp(visibility: .hidden))
    var socketPath: String?

    /// Client for the socket chosen by option, environment variable or default location.
    func makeClient() -> UnixSocketClient {
        let environment = ProcessInfo.processInfo.environment[UnixSocketClient.socketPathEnvironmentKey]
        guard let path = socketPath ?? environment, !path.isEmpty else {
            return UnixSocketClient()
        }
        return UnixSocketClient(socketPath: (path as NSString).expandingTildeInPath)
    }

    /// Sends the request and returns the response, reporting failures on stderr with exit code 1.
    func perform(_ request: IPCRequest) throws -> IPCResponse {
        do {
            let response = try makeClient().send(request)
            guard response.ok else {
                throw CLIError.requestRejected(response.error ?? "WideAwake rejected the request.")
            }
            return response
        } catch let error as CLIError {
            FileHandle.standardError.write(Data("wideawake: \(error.localizedDescription)\n".utf8))
            throw ExitCode.failure
        }
    }
}

struct OnCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "on",
        abstract: "Start a keep-awake session.",
        discussion: """
        Without a duration flag the session lasts until `wideawake off`, or while the watched \
        applications and processes run when --while-running or --pid is used.
        --while-running accepts an application name, a process name or a bundle identifier \
        such as com.docker.docker. Both process options may be repeated.
        """
    )

    @Flag(help: "Operating mode.")
    var mode: ModeFlag = .closedLid

    @Flag(help: "Keep the session running until it is stopped.")
    var forever = false

    @Option(
        name: .customLong("for"),
        help: ArgumentHelp("Stop after a duration such as 30m, 2h, 1h30m or 90s.", valueName: "duration")
    )
    var duration: String?

    @Option(help: ArgumentHelp("Stop at the next occurrence of a 24-hour clock time, for example 07:30.", valueName: "HH:MM"))
    var until: String?

    @Option(
        name: .customLong("while-running"),
        help: ArgumentHelp("Stay awake while this application or process runs.", valueName: "name")
    )
    var whileRunning: [String] = []

    @Option(help: ArgumentHelp("Stay awake while the process with this PID runs.", valueName: "pid"))
    var pid: [Int32] = []

    @OptionGroup(visibility: .hidden)
    var connection: ConnectionOptions

    private var builder: StartRequestBuilder {
        StartRequestBuilder(
            mode: mode.appMode,
            forever: forever,
            duration: duration,
            until: until,
            applications: whileRunning,
            pids: pid
        )
    }

    func validate() throws {
        _ = try builder.build()
    }

    func run() throws {
        let request = try builder.build()
        let response = try connection.perform(.on(request))
        print(response.message ?? "WideAwake is on (\(request.mode.displayName)).")
    }
}

struct OffCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "off",
        abstract: "Stop the running session and restore normal sleep behavior."
    )

    @OptionGroup(visibility: .hidden)
    var connection: ConnectionOptions

    func run() throws {
        let response = try connection.perform(.off)
        print(response.message ?? "WideAwake is off.")
    }
}

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show the current session and system state."
    )

    @Flag(help: "Print the raw status as JSON.")
    var json = false

    @OptionGroup(visibility: .hidden)
    var connection: ConnectionOptions

    func run() throws {
        let response = try connection.perform(.status)
        guard let payload = response.status else {
            FileHandle.standardError.write(Data("wideawake: WideAwake sent no status information.\n".utf8))
            throw ExitCode.failure
        }
        let formatter = StatusFormatter()
        print(json ? try formatter.json(for: payload) : formatter.summary(for: payload))
    }
}

struct NotifyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "notify",
        abstract: "Work with notification channels.",
        subcommands: [NotifyTestCommand.self]
    )
}

struct NotifyTestCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "test",
        abstract: "Send a test notification to every enabled channel."
    )

    @OptionGroup(visibility: .hidden)
    var connection: ConnectionOptions

    func run() throws {
        let response = try connection.perform(.notifyTest)
        print(response.message ?? "Test notifications sent.")
    }
}

struct WideAwakeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: WideAwakeConstants.cliName,
        abstract: "Control the WideAwake menu bar app.",
        subcommands: [OnCommand.self, OffCommand.self, StatusCommand.self, NotifyCommand.self]
    )
}

WideAwakeCommand.main()
