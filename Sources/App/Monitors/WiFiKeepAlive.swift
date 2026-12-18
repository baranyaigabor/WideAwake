import Darwin
import Foundation

/// Outcome of one keep-alive probe.
enum KeepAliveResult: Equatable {
    case reachable(gateway: String)
    case unreachable(gateway: String)
    case gatewayUnavailable
}

/// Sends a lightweight ping to the default gateway at a fixed interval so the Wi-Fi link does not idle out.
///
/// Both `/sbin/route` and `/sbin/ping` are launched directly with fixed argument arrays and never through a
/// shell. Probing runs on a private serial queue and `onResult` is delivered on the main queue.
final class WiFiKeepAlive {
    /// Default time between two probes in seconds.
    static let defaultInterval: TimeInterval = 30
    /// Maximum time a single external command may run in seconds.
    static let commandTimeout: TimeInterval = 5

    /// Called after every probe.
    var onResult: ((KeepAliveResult) -> Void)?

    private let queue = DispatchQueue(label: "com.local.wideawake.wifi-keepalive", qos: .utility)
    private var timer: DispatchSourceTimer?

    deinit {
        timer?.cancel()
    }

    /// Whether periodic probing is currently running.
    var isRunning: Bool {
        queue.sync { timer != nil }
    }

    /// Starts probing the default gateway. A running schedule is replaced.
    /// - Parameter interval: Seconds between probes. Values below one second are raised to one second.
    func start(interval: TimeInterval = WiFiKeepAlive.defaultInterval) {
        queue.sync {
            cancelTimer()
            let source = DispatchSource.makeTimerSource(queue: queue)
            let seconds = max(interval, 1)
            source.schedule(deadline: .now(), repeating: seconds, leeway: .seconds(1))
            source.setEventHandler { [weak self] in
                self?.probe()
            }
            timer = source
            source.resume()
        }
    }

    /// Stops probing.
    func stop() {
        queue.sync { cancelTimer() }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    private func probe() {
        let result = Self.probeDefaultGateway()
        DispatchQueue.main.async { [weak self] in
            self?.onResult?(result)
        }
    }

    /// Resolves the default gateway and pings it once.
    static func probeDefaultGateway() -> KeepAliveResult {
        guard let gateway = defaultGateway() else { return .gatewayUnavailable }
        let ping = CommandRunner.run(
            executable: "/sbin/ping",
            arguments: ["-c", "1", "-n", "-t", String(Int(commandTimeout)), gateway],
            timeout: commandTimeout
        )
        return ping.succeeded ? .reachable(gateway: gateway) : .unreachable(gateway: gateway)
    }

    /// Returns the default gateway address, or `nil` when none is configured.
    static func defaultGateway() -> String? {
        let route = CommandRunner.run(
            executable: "/sbin/route",
            arguments: ["-n", "get", "default"],
            timeout: commandTimeout
        )
        guard route.succeeded else { return nil }
        return parseGateway(fromRouteOutput: route.output)
    }

    /// Extracts a validated gateway address from the output of `route -n get default`.
    static func parseGateway(fromRouteOutput output: String) -> String? {
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, parts[0] == "gateway", isIPAddress(parts[1]) else { continue }
            return parts[1]
        }
        return nil
    }

    private static func isIPAddress(_ candidate: String) -> Bool {
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        return inet_pton(AF_INET, candidate, &ipv4) == 1 || inet_pton(AF_INET6, candidate, &ipv6) == 1
    }
}

/// Result of a finished external command.
private struct CommandResult {
    let exitStatus: Int32
    let output: String
    let timedOut: Bool

    var succeeded: Bool {
        exitStatus == 0 && !timedOut
    }
}

/// Runs an executable directly with a fixed argument array and a hard timeout.
private enum CommandRunner {
    static func run(executable: String, arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return CommandResult(exitStatus: -1, output: "", timedOut: false)
        }
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return CommandResult(
            exitStatus: process.terminationStatus,
            output: String(decoding: data, as: UTF8.self),
            timedOut: process.terminationReason == .uncaughtSignal
        )
    }
}
