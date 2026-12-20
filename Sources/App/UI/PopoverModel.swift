import Foundation
import SharedKit

/// Quick duration buttons of the popover.
enum DurationPreset: CaseIterable, Identifiable {
    case indefinite
    case minutes15
    case minutes30
    case hour1
    case hours2
    case hours4
    case hours8
    case hours12

    var id: Self { self }

    /// Short label shown on the button.
    var label: String {
        switch self {
        case .indefinite: return "∞"
        case .minutes15: return "15m"
        case .minutes30: return "30m"
        case .hour1: return "1h"
        case .hours2: return "2h"
        case .hours4: return "4h"
        case .hours8: return "8h"
        case .hours12: return "12h"
        }
    }

    /// Session duration the button selects.
    var spec: DurationSpec {
        switch self {
        case .indefinite: return .indefinite
        case .minutes15: return .countdown(seconds: 15 * 60)
        case .minutes30: return .countdown(seconds: 30 * 60)
        case .hour1: return .countdown(seconds: 3600)
        case .hours2: return .countdown(seconds: 2 * 3600)
        case .hours4: return .countdown(seconds: 4 * 3600)
        case .hours8: return .countdown(seconds: 8 * 3600)
        case .hours12: return .countdown(seconds: 12 * 3600)
        }
    }
}

/// Input style of the custom duration disclosure.
enum CustomDurationStyle: String, CaseIterable, Identifiable {
    case duration = "Duration"
    case until = "Until"

    var id: String { rawValue }
}

/// Meridiem selector for 12-hour clock input.
enum Meridiem: String, CaseIterable, Identifiable {
    case am = "AM"
    case pm = "PM"

    var id: String { rawValue }
}

/// Formats remaining times for the popover and the menu bar.
enum CountdownFormatter {
    /// Formats seconds as `H:MM:SS` or `MM:SS` when shorter than an hour.
    static func string(from seconds: Int) -> String {
        let clamped = max(seconds, 0)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secondsPart = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secondsPart)
        }
        return String(format: "%02d:%02d", minutes, secondsPart)
    }
}

/// Selection state of the popover: which mode and duration the next session will use.
@MainActor
final class PopoverModel: ObservableObject {
    @Published var mode: AppMode = .closedLidOnline
    @Published var offlineKeepsAwakeOnLidClosed = true
    @Published var duration: DurationSpec = .indefinite
    @Published var isCustomExpanded = false
    @Published var customStyle: CustomDurationStyle = .duration
    @Published var customDurationText = ""
    @Published var untilTimeText = ""
    @Published var untilMeridiem: Meridiem = .am
    @Published var untilTime = Date()
    @Published private(set) var validationMessage: String?

    /// Whether the selected duration matches none of the quick buttons.
    var isCustomDurationSelected: Bool {
        !DurationPreset.allCases.contains { $0.spec == duration }
    }

    /// Adopts the mode and duration of the last used profile.
    func load(from profile: SessionProfile) {
        mode = profile.mode == .standard ? .closedLidOnline : profile.mode
        offlineKeepsAwakeOnLidClosed = true
        duration = profile.durationSeconds.map { .countdown(seconds: $0) } ?? .indefinite
    }

    /// Adopts the mode and duration of the running session.
    func load(from state: SessionState) {
        mode = state.mode == .standard ? .closedLidOnline : state.mode
        offlineKeepsAwakeOnLidClosed = true
        if state.duration.kind != .processBound {
            duration = state.duration
        }
    }

    /// Builds the request for the current selection.
    func makeRequest() -> SessionStartRequest {
        let resolvedMode: AppMode = mode == .standard ? .closedLidOnline : mode
        return SessionStartRequest(
            mode: resolvedMode,
            duration: duration,
            offlineKeepsAwakeOnLidClosed: resolvedMode == .offline
        )
    }

    /// Validates the custom input and, when valid, selects it as the duration.
    /// - Parameter now: Reference time for the "until" option.
    /// - Returns: `true` when the selection changed.
    func applyCustomInput(now: Date) -> Bool {
        do {
            duration = try parseCustomInput(now: now)
            validationMessage = nil
            return true
        } catch {
            validationMessage = error.localizedDescription
            return false
        }
    }

    /// Clears any visible custom input validation message.
    func clearValidationMessage() {
        validationMessage = nil
    }

    /// Initializes the 12-hour Until fields from `untilTime` when empty.
    func seedUntilFieldsIfNeeded() {
        guard untilTimeText.isEmpty else { return }
        let components = Calendar.current.dateComponents([.hour, .minute], from: untilTime)
        let hour24 = components.hour ?? 0
        let minute = components.minute ?? 0
        untilMeridiem = hour24 >= 12 ? .pm : .am
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        untilTimeText = String(format: "%02d:%02d", hour12, minute)
    }

    private func parseCustomInput(now: Date) throws -> DurationSpec {
        switch customStyle {
        case .duration:
            let time = try DurationParser.parseClockTime(customDurationText)
            let seconds = TimeInterval(time.hour * 3600 + time.minute * 60)
            guard seconds > 0 else { throw DurationParseError.zeroDuration }
            return .countdown(seconds: seconds)
        case .until:
            let clockTime = try Self.parse12HourClockTime(untilTimeText, meridiem: untilMeridiem)
            guard let date = DurationParser.nextOccurrence(of: clockTime, after: now) else {
                throw DurationParseError.invalidClockTime(untilTimeText)
            }
            untilTime = date
            return .until(date)
        }
    }

    private static func parse12HourClockTime(_ raw: String, meridiem: Meridiem) throws -> ClockTime {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour12 = Int(parts[0]),
              let minute = Int(parts[1]),
              (1...12).contains(hour12),
              (0...59).contains(minute),
              parts[0].allSatisfy(\.isNumber),
              parts[1].count == 2,
              parts[1].allSatisfy(\.isNumber) else {
            throw UntilTimeParseError.invalidFormat
        }
        let hour24: Int
        switch meridiem {
        case .am: hour24 = hour12 == 12 ? 0 : hour12
        case .pm: hour24 = hour12 == 12 ? 12 : hour12 + 12
        }
        return ClockTime(hour: hour24, minute: minute)
    }
}

private enum UntilTimeParseError: LocalizedError {
    case invalidFormat

    var errorDescription: String? {
        "Enter a 12-hour time like 07:30."
    }
}
