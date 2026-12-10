import Foundation

/// Commands the CLI can send to the running app.
public enum IPCCommand: String, Codable, CaseIterable, Equatable, Sendable {
    case on
    case off
    case status
    case notifyTest
}

/// One newline-delimited JSON request sent over the control socket.
public struct IPCRequest: Codable, Equatable, Sendable {
    public var command: IPCCommand
    public var start: SessionStartRequest?

    public init(command: IPCCommand, start: SessionStartRequest? = nil) {
        self.command = command
        self.start = start
    }

    /// Creates a request that starts a session.
    public static func on(_ start: SessionStartRequest) -> IPCRequest {
        IPCRequest(command: .on, start: start)
    }

    public static let off = IPCRequest(command: .off)
    public static let status = IPCRequest(command: .status)
    public static let notifyTest = IPCRequest(command: .notifyTest)
}

/// One newline-delimited JSON response returned over the control socket.
public struct IPCResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String?
    public var error: String?
    public var status: StatusPayload?

    public init(ok: Bool, message: String? = nil, error: String? = nil, status: StatusPayload? = nil) {
        self.ok = ok
        self.message = message
        self.error = error
        self.status = status
    }

    /// Creates a successful response.
    public static func success(message: String? = nil, status: StatusPayload? = nil) -> IPCResponse {
        IPCResponse(ok: true, message: message, status: status)
    }

    /// Creates a failed response.
    public static func failure(_ error: String) -> IPCResponse {
        IPCResponse(ok: false, error: error)
    }
}

/// System section of the `status --json` output.
public struct SystemStatusPayload: Codable, Equatable, Sendable {
    public var wifiEnabled: Bool
    public var ssid: String?
    public var ssidTrusted: Bool
    public var batteryPercent: Int?
    public var onACPower: Bool
    public var lowPowerMode: Bool
    public var thermalState: ThermalLevel

    public init(
        wifiEnabled: Bool,
        ssid: String?,
        ssidTrusted: Bool,
        batteryPercent: Int?,
        onACPower: Bool,
        lowPowerMode: Bool,
        thermalState: ThermalLevel
    ) {
        self.wifiEnabled = wifiEnabled
        self.ssid = ssid
        self.ssidTrusted = ssidTrusted
        self.batteryPercent = batteryPercent
        self.onACPower = onACPower
        self.lowPowerMode = lowPowerMode
        self.thermalState = thermalState
    }

    public init(telemetry: SystemTelemetry, ssidTrusted: Bool) {
        self.init(
            wifiEnabled: telemetry.wifiEnabled,
            ssid: telemetry.ssid,
            ssidTrusted: ssidTrusted,
            batteryPercent: telemetry.batteryPercent,
            onACPower: telemetry.onACPower,
            lowPowerMode: telemetry.lowPowerMode,
            thermalState: telemetry.thermalState
        )
    }

    private enum CodingKeys: String, CodingKey {
        case wifiEnabled, ssid, ssidTrusted, batteryPercent, onACPower, lowPowerMode, thermalState
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(wifiEnabled, forKey: .wifiEnabled)
        try container.encode(ssid, forKey: .ssid)
        try container.encode(ssidTrusted, forKey: .ssidTrusted)
        try container.encode(batteryPercent, forKey: .batteryPercent)
        try container.encode(onACPower, forKey: .onACPower)
        try container.encode(lowPowerMode, forKey: .lowPowerMode)
        try container.encode(thermalState, forKey: .thermalState)
    }
}

/// Payload of the `status --json` command. Optional fields are encoded as explicit JSON `null`.
public struct StatusPayload: Codable, Equatable, Sendable {
    public var active: Bool
    public var mode: AppMode?
    public var durationType: DurationKind?
    public var remainingSeconds: Int?
    public var startedAt: Date?
    public var expiresAt: Date?
    public var activeTriggers: [String]
    public var system: SystemStatusPayload
    public var helperConnected: Bool

    public init(
        active: Bool,
        mode: AppMode?,
        durationType: DurationKind?,
        remainingSeconds: Int?,
        startedAt: Date?,
        expiresAt: Date?,
        activeTriggers: [String],
        system: SystemStatusPayload,
        helperConnected: Bool
    ) {
        self.active = active
        self.mode = mode
        self.durationType = durationType
        self.remainingSeconds = remainingSeconds
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.activeTriggers = activeTriggers
        self.system = system
        self.helperConnected = helperConnected
    }

    private enum CodingKeys: String, CodingKey {
        case active, mode, durationType, remainingSeconds, startedAt, expiresAt
        case activeTriggers, system, helperConnected
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(active, forKey: .active)
        try container.encode(mode, forKey: .mode)
        try container.encode(durationType, forKey: .durationType)
        try container.encode(remainingSeconds, forKey: .remainingSeconds)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(expiresAt, forKey: .expiresAt)
        try container.encode(activeTriggers, forKey: .activeTriggers)
        try container.encode(system, forKey: .system)
        try container.encode(helperConnected, forKey: .helperConnected)
    }
}

/// Encodes and decodes the newline-delimited JSON frames exchanged over the control socket.
public enum IPCCodec {
    private static let newline = UInt8(ascii: "\n")

    /// Encoder with ISO 8601 dates and sorted keys.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Decoder with ISO 8601 dates.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Encodes a value as one JSON line terminated by a newline.
    public static func encodeLine<Message: Encodable>(_ message: Message) throws -> Data {
        var data = try makeEncoder().encode(message)
        data.append(newline)
        return data
    }

    /// Decodes a value from one JSON line. A trailing newline is allowed.
    public static func decodeLine<Message: Decodable>(_ type: Message.Type, from line: Data) throws -> Message {
        var payload = line
        while let last = payload.last, last == newline || last == UInt8(ascii: "\r") {
            payload.removeLast()
        }
        return try makeDecoder().decode(type, from: payload)
    }

    /// Removes and returns the first complete line from a receive buffer, or `nil` when none is complete yet.
    public static func extractLine(from buffer: inout Data) -> Data? {
        guard let index = buffer.firstIndex(of: newline) else { return nil }
        let line = Data(buffer[buffer.startIndex..<index])
        buffer.removeSubrange(buffer.startIndex...index)
        return line
    }
}
