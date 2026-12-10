import Foundation

/// Errors produced while parsing durations and clock times typed by the user.
public enum DurationParseError: Error, Equatable, LocalizedError {
    case emptyInput
    case invalidFormat(String)
    case zeroDuration
    case invalidClockTime(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "The duration is empty. Use values such as 30m, 2h, 1h30m or 90s."
        case .invalidFormat(let text):
            return "'\(text)' is not a valid duration. Use values such as 30m, 2h, 1h30m or 90s."
        case .zeroDuration:
            return "The duration must be longer than zero."
        case .invalidClockTime(let text):
            return "'\(text)' is not a valid time. Use the 24-hour HH:MM format, for example 07:30."
        }
    }
}

/// Time of day expressed in hours and minutes.
public struct ClockTime: Equatable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }
}

/// Parses durations such as `30m`, `2h`, `1h30m` and `90s`, and clock times such as `07:30`.
public enum DurationParser {
    private static let unitSeconds: [(symbol: Character, seconds: TimeInterval)] = [
        ("h", 3600),
        ("m", 60),
        ("s", 1)
    ]

    /// Parses a duration made of hour, minute and second components in descending order.
    public static func parse(_ text: String) throws -> TimeInterval {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { throw DurationParseError.emptyInput }

        var total: TimeInterval = 0
        var digits = ""
        var nextAllowedUnitIndex = 0

        for character in normalized {
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            guard let value = TimeInterval(digits),
                  let unitIndex = unitSeconds.firstIndex(where: { $0.symbol == character }),
                  unitIndex >= nextAllowedUnitIndex else {
                throw DurationParseError.invalidFormat(text)
            }
            total += value * unitSeconds[unitIndex].seconds
            nextAllowedUnitIndex = unitIndex + 1
            digits = ""
        }

        guard digits.isEmpty else { throw DurationParseError.invalidFormat(text) }
        guard total > 0 else { throw DurationParseError.zeroDuration }
        return total
    }

    /// Parses a 24-hour `HH:MM` clock time.
    public static func parseClockTime(_ text: String) throws -> ClockTime {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(
            separator: ":",
            omittingEmptySubsequences: false
        )
        guard parts.count == 2,
              isDigits(parts[0], maxLength: 2),
              isDigits(parts[1], exactLength: 2),
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            throw DurationParseError.invalidClockTime(text)
        }
        return ClockTime(hour: hour, minute: minute)
    }

    /// Returns the next moment after `date` at which the wall clock shows the given time.
    public static func nextOccurrence(
        of time: ClockTime,
        after date: Date,
        calendar: Calendar = .current
    ) -> Date? {
        let components = DateComponents(hour: time.hour, minute: time.minute, second: 0)
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }

    private static func isDigits(_ text: Substring, maxLength: Int) -> Bool {
        !text.isEmpty && text.count <= maxLength && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isDigits(_ text: Substring, exactLength: Int) -> Bool {
        text.count == exactLength && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
