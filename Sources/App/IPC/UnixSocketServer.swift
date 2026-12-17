import Darwin
import Dispatch
import Foundation
import OSLog
import SharedKit

/// Handler that answers one decoded control request.
typealias ControlRequestHandler = @Sendable (IPCRequest) async -> IPCResponse

/// Failures raised while starting the control socket.
enum UnixSocketServerError: Error, Equatable, LocalizedError {
    case pathTooLong(String)
    case alreadyRunning(String)
    case directoryUnavailable(String)
    case systemCall(name: String, code: Int32)

    var errorDescription: String? {
        switch self {
        case .pathTooLong(let path):
            return "The control socket path is too long: \(path)"
        case .alreadyRunning(let path):
            return "Another WideAwake instance already listens on \(path)."
        case .directoryUnavailable(let reason):
            return "The control socket directory is unavailable: \(reason)"
        case .systemCall(let name, let code):
            return "\(name) failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Server side of the control socket the coordinator exposes to the CLI.
protocol ControlSocketServing: AnyObject {
    /// Handler invoked for every valid request. Must be set before `start()`.
    var requestHandler: ControlRequestHandler? { get set }

    /// Starts listening.
    /// - Throws: `UnixSocketServerError` when the socket cannot be created.
    func start() throws

    /// Stops listening and removes the socket file.
    func stop()
}

/// POSIX `AF_UNIX` stream server that speaks newline-delimited JSON.
///
/// Each connection carries one request line and receives one response line. The socket file is created with
/// `0600` permissions inside a `0700` directory, stale socket files are removed on start and only peers
/// running as the same user are served.
final class UnixSocketServer: ControlSocketServing {
    private static let maximumRequestBytes = 1 << 20
    private static let receiveTimeoutSeconds = 5
    private static let backlog: Int32 = 8
    private static let filePermissions: mode_t = 0o600
    private static let directoryPermissions: mode_t = 0o700

    var requestHandler: ControlRequestHandler?

    private let socketURL: URL
    private let logger: Logger
    private let queue = DispatchQueue(label: "\(WideAwakeConstants.appBundleIdentifier).control-socket")
    private let stateLock = NSLock()
    private var listenSource: DispatchSourceRead?

    /// Creates a server.
    /// - Parameters:
    ///   - socketURL: Location of the socket file.
    ///   - logger: Receives connection problems.
    init(
        socketURL: URL = WideAwakeConstants.controlSocketURL(),
        logger: Logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "ControlSocket")
    ) {
        self.socketURL = socketURL
        self.logger = logger
    }

    deinit {
        stop()
    }

    /// Whether the server currently accepts connections.
    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return listenSource != nil
    }

    func start() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard listenSource == nil else { return }

        try prepareDirectory()
        try removeStaleSocket()
        let descriptor = try makeListeningSocket()
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptConnections(on: descriptor)
        }
        source.setCancelHandler {
            close(descriptor)
        }
        listenSource = source
        source.resume()
    }

    func stop() {
        stateLock.lock()
        let source = listenSource
        listenSource = nil
        stateLock.unlock()

        guard let source else { return }
        source.cancel()
        unlink(socketURL.path)
    }

    private func prepareDirectory() throws {
        let directory = socketURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: Int(Self.directoryPermissions)]
            )
        } catch {
            throw UnixSocketServerError.directoryUnavailable(error.localizedDescription)
        }
    }

    private func removeStaleSocket() throws {
        guard FileManager.default.fileExists(atPath: socketURL.path) else { return }
        if isSocketAnswering() {
            throw UnixSocketServerError.alreadyRunning(socketURL.path)
        }
        unlink(socketURL.path)
    }

    private func isSocketAnswering() -> Bool {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard var address = try? makeAddress() else { return false }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    private func makeAddress() throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketURL.path
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            throw UnixSocketServerError.pathTooLong(path)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: Array(path.utf8) + [0])
        }
        return address
    }

    private func makeListeningSocket() throws -> Int32 {
        var address = try makeAddress()
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw UnixSocketServerError.systemCall(name: "socket", code: errno)
        }
        let previousMask = umask(0o177)
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        let bindError = errno
        umask(previousMask)
        guard bindResult == 0 else {
            close(descriptor)
            throw UnixSocketServerError.systemCall(name: "bind", code: bindError)
        }
        chmod(socketURL.path, Self.filePermissions)
        guard listen(descriptor, Self.backlog) == 0 else {
            let listenError = errno
            close(descriptor)
            unlink(socketURL.path)
            throw UnixSocketServerError.systemCall(name: "listen", code: listenError)
        }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        return descriptor
    }

    private func acceptConnections(on listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            handle(client: client)
        }
    }

    private func handle(client: Int32) {
        guard isSameUser(client) else {
            logger.error("Rejected control connection from a different user")
            close(client)
            return
        }
        configure(client: client)
        let handler = requestHandler
        let logger = logger
        DispatchQueue.global(qos: .userInitiated).async {
            let response = Self.respond(to: client, handler: handler, logger: logger)
            Task {
                let reply = await response()
                Self.write(reply, to: client)
                close(client)
            }
        }
    }

    private func isSameUser(_ client: Int32) -> Bool {
        var userID: uid_t = 0
        var groupID: gid_t = 0
        return getpeereid(client, &userID, &groupID) == 0 && userID == geteuid()
    }

    private func configure(client: Int32) {
        var noSigPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: Self.receiveTimeoutSeconds, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
    }

    private static func respond(
        to client: Int32,
        handler: ControlRequestHandler?,
        logger: Logger
    ) -> () async -> IPCResponse {
        guard let line = readLine(from: client) else {
            return { .failure("No complete request line was received.") }
        }
        let request: IPCRequest
        do {
            request = try IPCCodec.decodeLine(IPCRequest.self, from: line)
        } catch {
            logger.error("Invalid control request: \(error.localizedDescription, privacy: .public)")
            return { .failure("Invalid request: \(error.localizedDescription)") }
        }
        guard let handler else {
            return { .failure("The app is not ready to handle requests.") }
        }
        return { await handler(request) }
    }

    private static func readLine(from client: Int32) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buffer.count < maximumRequestBytes {
            if let line = IPCCodec.extractLine(from: &buffer) {
                return line
            }
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer.append(chunk, count: count)
        }
        return nil
    }

    private static func write(_ response: IPCResponse, to client: Int32) {
        guard let data = try? IPCCodec.encodeLine(response) else { return }
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(client, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                guard written > 0 else { return }
                offset += written
            }
        }
    }
}
