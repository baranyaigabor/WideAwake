import Darwin
import Foundation
import SharedKit

/// Failures reported by the command line client.
enum CLIError: Error, Equatable, LocalizedError {
    case appNotRunning(socketPath: String)
    case socketPathTooLong(String)
    case connectionFailed(String)
    case timedOut
    case invalidResponse(String)
    case requestRejected(String)

    var errorDescription: String? {
        switch self {
        case .appNotRunning(let path):
            return "WideAwake is not running. Start the app and try again (control socket: \(path))."
        case .socketPathTooLong(let path):
            return "The control socket path is too long for a Unix domain socket: \(path)"
        case .connectionFailed(let reason):
            return "Could not talk to WideAwake: \(reason)"
        case .timedOut:
            return "WideAwake did not answer in time."
        case .invalidResponse(let reason):
            return "WideAwake sent an invalid response: \(reason)"
        case .requestRejected(let reason):
            return reason
        }
    }
}

/// Sends one NDJSON request over the app's control socket and reads one NDJSON response.
struct UnixSocketClient {
    /// Environment variable that overrides the default socket location.
    static let socketPathEnvironmentKey = "WIDEAWAKE_SOCKET"

    private static let maximumResponseBytes = 1_048_576
    private static let readChunkSize = 4096

    let socketPath: String
    let timeout: TimeInterval

    /// Creates a client.
    /// - Parameters:
    ///   - socketPath: Location of the control socket. Defaults to the shared application support location.
    ///   - timeout: Seconds to wait for each read and write.
    init(
        socketPath: String = WideAwakeConstants.controlSocketURL().path,
        timeout: TimeInterval = 5
    ) {
        self.socketPath = socketPath
        self.timeout = timeout
    }

    /// Delivers the request and returns the decoded response.
    /// - Throws: `CLIError` when the app is not running, the connection breaks or the answer is malformed.
    func send(_ request: IPCRequest) throws -> IPCResponse {
        let frame: Data
        do {
            frame = try IPCCodec.encodeLine(request)
        } catch {
            throw CLIError.invalidResponse("The request could not be encoded.")
        }
        let descriptor = try openConnection()
        defer { close(descriptor) }
        try writeAll(frame, to: descriptor)
        let line = try readLine(from: descriptor)
        do {
            return try IPCCodec.decodeLine(IPCResponse.self, from: line)
        } catch {
            throw CLIError.invalidResponse("The response is not valid JSON.")
        }
    }

    private func openConnection() throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count <= capacity else {
            throw CLIError.socketPathTooLong(socketPath)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            pathBytes.withUnsafeBytes { destination.copyMemory(from: $0) }
        }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw CLIError.connectionFailed(Self.describe(errno))
        }
        do {
            try configureTimeouts(on: descriptor)
            try connect(descriptor, to: address)
        } catch {
            close(descriptor)
            throw error
        }
        return descriptor
    }

    private func configureTimeouts(on descriptor: Int32) throws {
        var noSigPipe: Int32 = 1
        var interval = timeval(
            tv_sec: Int(timeout),
            tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000)
        )
        let results = [
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size)),
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size)),
            setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
        ]
        guard results.allSatisfy({ $0 == 0 }) else {
            throw CLIError.connectionFailed(Self.describe(errno))
        }
    }

    private func connect(_ descriptor: Int32, to address: sockaddr_un) throws {
        var address = address
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            switch errno {
            case ENOENT, ECONNREFUSED:
                throw CLIError.appNotRunning(socketPath: socketPath)
            case ETIMEDOUT:
                throw CLIError.timedOut
            default:
                throw CLIError.connectionFailed(Self.describe(errno))
            }
        }
    }

    private func writeAll(_ data: Data, to descriptor: Int32) throws {
        var offset = 0
        try data.withUnsafeBytes { buffer in
            while offset < buffer.count {
                let written = write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw errno == EAGAIN ? CLIError.timedOut : CLIError.connectionFailed(Self.describe(errno))
                }
                offset += written
            }
        }
    }

    private func readLine(from descriptor: Int32) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: Self.readChunkSize)
        while true {
            if let line = IPCCodec.extractLine(from: &buffer) {
                return line
            }
            guard buffer.count <= Self.maximumResponseBytes else {
                throw CLIError.invalidResponse("The response is larger than \(Self.maximumResponseBytes) bytes.")
            }
            let received = read(descriptor, &chunk, chunk.count)
            if received < 0 {
                if errno == EINTR { continue }
                throw errno == EAGAIN ? CLIError.timedOut : CLIError.connectionFailed(Self.describe(errno))
            }
            guard received > 0 else {
                guard !buffer.isEmpty else {
                    throw CLIError.invalidResponse("The connection closed before a response arrived.")
                }
                return buffer
            }
            buffer.append(chunk, count: received)
        }
    }

    private static func describe(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
