import AppKit
import Darwin
import SharedKit

/// Graphical application that can be offered in the Settings picker.
struct RunningApplicationInfo: Hashable {
    let bundleIdentifier: String
    let localizedName: String
}

/// Tracks which of the configured `ProcessTarget` values are currently running.
///
/// Applications are tracked through `NSWorkspace` notifications. Name and PID targets additionally start a
/// 3 second poll based on `libproc` and `kill(pid, 0)`. Use the monitor on the main thread; the callback is
/// delivered on the main thread as well.
final class ProcessMonitor {
    /// Seconds between two polls of the process table.
    static let pollInterval: TimeInterval = 3

    /// Called after `start()` or `updateTargets(_:)` and whenever the set of running targets changes.
    var onRunningTargetsChanged: ((Set<ProcessTarget>) -> Void)?

    private(set) var targets: [ProcessTarget] = []

    private let workspace: NSWorkspace
    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var isStarted = false
    private var lastRunning: Set<ProcessTarget>?

    /// Creates a monitor that observes the given workspace.
    init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
    }

    deinit {
        stop()
    }

    /// Replaces the monitored targets and publishes the resulting state.
    func updateTargets(_ newTargets: [ProcessTarget]) {
        targets = newTargets
        lastRunning = nil
        updatePollTimer()
        publishIfChanged()
    }

    /// Lists running graphical applications for the Settings picker, sorted by name.
    func runningApplications() -> [RunningApplicationInfo] {
        let applications = workspace.runningApplications.compactMap { application -> RunningApplicationInfo? in
            guard
                application.activationPolicy == .regular,
                !application.isTerminated,
                let bundleIdentifier = application.bundleIdentifier,
                let name = application.localizedName
            else {
                return nil
            }
            return RunningApplicationInfo(bundleIdentifier: bundleIdentifier, localizedName: name)
        }
        return Set(applications).sorted {
            $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending
        }
    }

    /// Evaluates which of the configured targets are running right now.
    func runningTargets() -> Set<ProcessTarget> {
        let applications = liveApplications()
        let processNames = targets.contains { $0.kind == .name } ? LibprocScanner.runningProcessNames() : []
        return Set(targets.filter { isRunning($0, applications: applications, processNames: processNames) })
    }

    /// Starts observing application launches and terminations.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        let center = workspace.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.publishIfChanged()
            }
        }
        lastRunning = nil
        updatePollTimer()
        publishIfChanged()
    }

    /// Stops all observation and polling.
    func stop() {
        guard isStarted else { return }
        isStarted = false
        observers.forEach { workspace.notificationCenter.removeObserver($0) }
        observers = []
        pollTimer?.invalidate()
        pollTimer = nil
        lastRunning = nil
    }

    private var needsPolling: Bool {
        targets.contains { $0.kind != .bundleIdentifier }
    }

    private func updatePollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard isStarted, needsPolling else { return }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.publishIfChanged()
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func publishIfChanged() {
        guard isStarted else { return }
        let running = runningTargets()
        guard running != lastRunning else { return }
        lastRunning = running
        onRunningTargetsChanged?(running)
    }

    private func liveApplications() -> [NSRunningApplication] {
        workspace.runningApplications.filter { !$0.isTerminated }
    }

    private func isRunning(
        _ target: ProcessTarget,
        applications: [NSRunningApplication],
        processNames: Set<String>
    ) -> Bool {
        switch target.kind {
        case .bundleIdentifier:
            return applications.contains { $0.bundleIdentifier == target.value }
        case .name:
            let name = target.value.lowercased()
            let matchesApplication = applications.contains { $0.localizedName?.lowercased() == name }
            return matchesApplication || processNames.contains(name)
        case .pid:
            guard let pid = pid_t(target.value) else { return false }
            return LibprocScanner.isAlive(pid: pid)
        }
    }
}

/// Thin wrapper around the public `libproc` calls used to find background processes.
private enum LibprocScanner {
    private static let nameBufferSize = 256
    private static let truncatedNameLength = 15

    /// Whether a process with the given identifier exists, including processes owned by other users.
    static func isAlive(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Lowercased names of all running processes.
    static func runningProcessNames() -> Set<String> {
        var names = Set<String>()
        for pid in allPIDs() {
            guard let name = processName(pid: pid) else { continue }
            names.insert(name.lowercased())
            if name.utf8.count >= truncatedNameLength, let executable = executableName(pid: pid) {
                names.insert(executable.lowercased())
            }
        }
        return names
    }

    private static func allPIDs() -> [pid_t] {
        let estimatedCount = Int(proc_listallpids(nil, 0))
        guard estimatedCount > 0 else { return [] }
        let capacity = estimatedCount + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let byteCount = Int32(capacity * MemoryLayout<pid_t>.size)
        let returnedCount = Int(proc_listallpids(&pids, byteCount))
        guard returnedCount > 0 else { return [] }
        return pids.prefix(min(returnedCount, capacity)).filter { $0 > 0 }
    }

    private static func processName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: nameBufferSize)
        guard proc_name(pid, &buffer, UInt32(nameBufferSize)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func executableName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
    }
}
