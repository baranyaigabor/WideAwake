import XCTest
@testable import SharedKit

final class IPCProtocolTests: XCTestCase {
    private let referenceStatusJSON = """
    {
      "active": true,
      "mode": "closedLidOnline",
      "durationType": "countdown",
      "remainingSeconds": 5120,
      "startedAt": "2026-12-22T00:00:00Z",
      "expiresAt": "2026-12-22T02:00:00Z",
      "activeTriggers": ["manual", "process:Docker Desktop"],
      "system": {
        "wifiEnabled": true,
        "ssid": "HomeWiFi",
        "ssidTrusted": true,
        "batteryPercent": 84,
        "onACPower": false,
        "lowPowerMode": false,
        "thermalState": "nominal"
      },
      "helperConnected": true
    }
    """

    private func jsonObject(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    private func makeReferencePayload() throws -> StatusPayload {
        let calendar = Calendar(identifier: .gregorian)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(
            timeZone: TimeZone(identifier: "UTC"),
            year: 2026, month: 12, day: 22, hour: 0, minute: 0, second: 0
        )))
        return StatusPayload(
            active: true,
            mode: .closedLidOnline,
            durationType: .countdown,
            remainingSeconds: 5120,
            startedAt: start,
            expiresAt: start.addingTimeInterval(7200),
            activeTriggers: ["manual", "process:Docker Desktop"],
            system: SystemStatusPayload(
                wifiEnabled: true,
                ssid: "HomeWiFi",
                ssidTrusted: true,
                batteryPercent: 84,
                onACPower: false,
                lowPowerMode: false,
                thermalState: .nominal
            ),
            helperConnected: true
        )
    }

    func testStatusPayloadDecodesReferenceSchema() throws {
        let data = Data(referenceStatusJSON.utf8)

        let payload = try IPCCodec.makeDecoder().decode(StatusPayload.self, from: data)

        XCTAssertEqual(payload, try makeReferencePayload())
    }

    func testStatusPayloadEncodesExactlyTheReferenceSchema() throws {
        let encoded = try IPCCodec.makeEncoder().encode(try makeReferencePayload())

        XCTAssertEqual(try jsonObject(encoded), try jsonObject(Data(referenceStatusJSON.utf8)))
    }

    func testStatusPayloadEncodesExplicitNullsWhenInactive() throws {
        let payload = StatusPayload(
            active: false,
            mode: nil,
            durationType: nil,
            remainingSeconds: nil,
            startedAt: nil,
            expiresAt: nil,
            activeTriggers: [],
            system: SystemStatusPayload(telemetry: SystemTelemetry(), ssidTrusted: false),
            helperConnected: false
        )

        let object = try jsonObject(try IPCCodec.makeEncoder().encode(payload))

        for key in ["mode", "durationType", "remainingSeconds", "startedAt", "expiresAt"] {
            XCTAssertTrue(object[key] is NSNull, "\(key) must be encoded as null")
        }
        let system = try XCTUnwrap(object["system"] as? NSDictionary)
        XCTAssertTrue(system["ssid"] is NSNull)
        XCTAssertTrue(system["batteryPercent"] is NSNull)
        XCTAssertEqual(try IPCCodec.makeDecoder().decode(StatusPayload.self, from: try IPCCodec.makeEncoder().encode(payload)), payload)
    }

    func testStatusPayloadKeySetMatchesSchema() throws {
        let object = try jsonObject(try IPCCodec.makeEncoder().encode(try makeReferencePayload()))
        let system = try XCTUnwrap(object["system"] as? NSDictionary)

        XCTAssertEqual(
            Set(object.allKeys.compactMap { $0 as? String }),
            ["active", "mode", "durationType", "remainingSeconds", "startedAt", "expiresAt",
             "activeTriggers", "system", "helperConnected"]
        )
        XCTAssertEqual(
            Set(system.allKeys.compactMap { $0 as? String }),
            ["wifiEnabled", "ssid", "ssidTrusted", "batteryPercent", "onACPower", "lowPowerMode", "thermalState"]
        )
    }

    func testEveryDurationKindAndModeHasStableRawValue() {
        XCTAssertEqual(DurationKind.allCases.map(\.rawValue), ["indefinite", "countdown", "until", "processBound"])
        XCTAssertEqual(AppMode.allCases.map(\.rawValue), ["closedLidOnline", "offline", "standard"])
        XCTAssertEqual(ThermalLevel.allCases.map(\.rawValue), ["nominal", "fair", "serious", "critical"])
        XCTAssertEqual(StatusColor.allCases.map(\.rawValue), ["gray", "green", "yellow", "red"])
    }

    func testRequestRoundTripsForEveryCommand() throws {
        let deadline = TestClock.after(3600)
        let requests: [IPCRequest] = [
            .on(SessionStartRequest(mode: .closedLidOnline, duration: .indefinite)),
            .on(SessionStartRequest(mode: .offline, duration: .countdown(seconds: 7200), offlineKeepsAwakeOnLidClosed: true)),
            .on(SessionStartRequest(mode: .standard, duration: .until(deadline))),
            .on(SessionStartRequest(
                mode: .closedLidOnline,
                duration: .processBound,
                processTargets: [.name("Docker Desktop"), .pid(48210), .bundleIdentifier("com.apple.dt.Xcode")]
            )),
            .off,
            .status,
            .notifyTest
        ]

        for request in requests {
            let line = try IPCCodec.encodeLine(request)
            XCTAssertEqual(try IPCCodec.decodeLine(IPCRequest.self, from: line), request)
        }
    }

    func testResponseRoundTrips() throws {
        let responses: [IPCResponse] = [
            .success(message: "Started"),
            .success(status: try makeReferencePayload()),
            .failure("The current Wi-Fi network is not on the trusted list.")
        ]

        for response in responses {
            let line = try IPCCodec.encodeLine(response)
            XCTAssertEqual(try IPCCodec.decodeLine(IPCResponse.self, from: line), response)
        }
    }

    func testFramesAreSingleNewlineTerminatedLines() throws {
        let line = try IPCCodec.encodeLine(IPCRequest.on(SessionStartRequest(mode: .standard, duration: .countdown(seconds: 60))))

        XCTAssertEqual(line.last, UInt8(ascii: "\n"))
        XCTAssertEqual(line.filter { $0 == UInt8(ascii: "\n") }.count, 1)
    }

    func testDecodeToleratesCarriageReturnAndMissingNewline() throws {
        let body = Data(#"{"command":"off"}"#.utf8)

        XCTAssertEqual(try IPCCodec.decodeLine(IPCRequest.self, from: body), .off)
        XCTAssertEqual(try IPCCodec.decodeLine(IPCRequest.self, from: body + Data("\r\n".utf8)), .off)
    }

    func testDecodeRejectsUnknownCommand() {
        let body = Data(#"{"command":"explode"}"#.utf8)

        XCTAssertThrowsError(try IPCCodec.decodeLine(IPCRequest.self, from: body))
    }

    func testExtractLineSplitsBufferedFrames() throws {
        var buffer = Data()
        buffer.append(try IPCCodec.encodeLine(IPCRequest.off))
        buffer.append(Data(#"{"command":"sta"#.utf8))

        let first = try XCTUnwrap(IPCCodec.extractLine(from: &buffer))

        XCTAssertEqual(try IPCCodec.decodeLine(IPCRequest.self, from: first), .off)
        XCTAssertNil(IPCCodec.extractLine(from: &buffer))

        buffer.append(Data("tus\"}\n".utf8))
        let second = try XCTUnwrap(IPCCodec.extractLine(from: &buffer))

        XCTAssertEqual(try IPCCodec.decodeLine(IPCRequest.self, from: second), .status)
        XCTAssertTrue(buffer.isEmpty)
    }

    func testDurationSpecCodableUsesFlatKindRepresentation() throws {
        let encoder = IPCCodec.makeEncoder()
        let countdown = try jsonObject(try encoder.encode(DurationSpec.countdown(seconds: 90)))
        let indefinite = try jsonObject(try encoder.encode(DurationSpec.indefinite))

        XCTAssertEqual(countdown, ["kind": "countdown", "seconds": 90])
        XCTAssertEqual(indefinite, ["kind": "indefinite"])
    }

    func testDurationSpecDecodingRequiresItsAssociatedValue() {
        let decoder = IPCCodec.makeDecoder()

        XCTAssertThrowsError(try decoder.decode(DurationSpec.self, from: Data(#"{"kind":"countdown"}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(DurationSpec.self, from: Data(#"{"kind":"until"}"#.utf8)))
    }

    func testStartRequestDefaultsMissingFields() throws {
        let request = try IPCCodec.makeDecoder().decode(
            SessionStartRequest.self,
            from: Data(#"{"mode":"standard"}"#.utf8)
        )

        XCTAssertEqual(request, SessionStartRequest(mode: .standard))
    }

    func testTriggerIdentifiersUseStableFormat() {
        XCTAssertEqual(SessionTrigger.manual.identifier, "manual")
        XCTAssertEqual(SessionTrigger.process(.name("Docker Desktop")).identifier, "process:Docker Desktop")
        XCTAssertEqual(SessionTrigger.process(.pid(48210)).identifier, "pid:48210")
        XCTAssertEqual(SessionTrigger.process(.bundleIdentifier("com.apple.Safari")).identifier, "app:com.apple.Safari")
    }

    func testControlSocketLivesInApplicationSupport() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

        XCTAssertEqual(
            WideAwakeConstants.controlSocketURL(homeDirectory: home).path,
            "/Users/tester/Library/Application Support/WideAwake/control.sock"
        )
    }
}
