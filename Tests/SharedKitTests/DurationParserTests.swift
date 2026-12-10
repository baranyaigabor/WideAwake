import XCTest
@testable import SharedKit

final class DurationParserTests: XCTestCase {
    func testParsesSingleUnitDurations() throws {
        XCTAssertEqual(try DurationParser.parse("30m"), 1800)
        XCTAssertEqual(try DurationParser.parse("2h"), 7200)
        XCTAssertEqual(try DurationParser.parse("90s"), 90)
    }

    func testParsesCombinedDurations() throws {
        XCTAssertEqual(try DurationParser.parse("1h30m"), 5400)
        XCTAssertEqual(try DurationParser.parse("1h30m15s"), 5415)
        XCTAssertEqual(try DurationParser.parse("2h5s"), 7205)
    }

    func testParsingIgnoresCaseAndSurroundingWhitespace() throws {
        XCTAssertEqual(try DurationParser.parse("  1H30M "), 5400)
    }

    func testRejectsMalformedDurations() {
        let invalid = ["30", "m", "h30", "1.5h", "-5m", "5x", "30m1h", "1h1h", "1 h", "1h 30m", "abc", "1h30"]

        for text in invalid {
            XCTAssertThrowsError(try DurationParser.parse(text), "Expected '\(text)' to be rejected") { error in
                XCTAssertEqual(error as? DurationParseError, .invalidFormat(text))
            }
        }
    }

    func testRejectsEmptyInput() {
        XCTAssertThrowsError(try DurationParser.parse("   ")) { error in
            XCTAssertEqual(error as? DurationParseError, .emptyInput)
        }
    }

    func testRejectsZeroDuration() {
        XCTAssertThrowsError(try DurationParser.parse("0m")) { error in
            XCTAssertEqual(error as? DurationParseError, .zeroDuration)
        }
        XCTAssertThrowsError(try DurationParser.parse("0h0s")) { error in
            XCTAssertEqual(error as? DurationParseError, .zeroDuration)
        }
    }

    func testErrorsDescribeExpectedFormats() {
        XCTAssertTrue(DurationParseError.invalidFormat("x").localizedDescription.contains("30m"))
        XCTAssertTrue(DurationParseError.invalidClockTime("x").localizedDescription.contains("HH:MM"))
    }

    func testParsesClockTimes() throws {
        XCTAssertEqual(try DurationParser.parseClockTime("07:30"), ClockTime(hour: 7, minute: 30))
        XCTAssertEqual(try DurationParser.parseClockTime("7:05"), ClockTime(hour: 7, minute: 5))
        XCTAssertEqual(try DurationParser.parseClockTime("23:59"), ClockTime(hour: 23, minute: 59))
        XCTAssertEqual(try DurationParser.parseClockTime("00:00"), ClockTime(hour: 0, minute: 0))
    }

    func testRejectsInvalidClockTimes() {
        for text in ["24:00", "12:60", "7", "07:3", "ab:cd", "12:30:00", ":30", "12:", "-1:30", "123:00"] {
            XCTAssertThrowsError(try DurationParser.parseClockTime(text), "Expected '\(text)' to be rejected") { error in
                XCTAssertEqual(error as? DurationParseError, .invalidClockTime(text))
            }
        }
    }

    func testNextOccurrenceIsLaterTodayWhenTimeHasNotPassed() throws {
        let calendar = makeUTCCalendar()
        let morning = try makeDate(calendar: calendar, hour: 6, minute: 0)

        let result = DurationParser.nextOccurrence(of: ClockTime(hour: 7, minute: 30), after: morning, calendar: calendar)

        XCTAssertEqual(result, try makeDate(calendar: calendar, hour: 7, minute: 30))
    }

    func testNextOccurrenceRollsToTomorrowWhenTimeHasPassed() throws {
        let calendar = makeUTCCalendar()
        let evening = try makeDate(calendar: calendar, hour: 22, minute: 0)

        let result = DurationParser.nextOccurrence(of: ClockTime(hour: 7, minute: 30), after: evening, calendar: calendar)

        XCTAssertEqual(result, try makeDate(calendar: calendar, day: 23, hour: 7, minute: 30))
    }

    func testNextOccurrenceIsStrictlyAfterCurrentMinute() throws {
        let calendar = makeUTCCalendar()
        let exact = try makeDate(calendar: calendar, hour: 7, minute: 30)

        let result = DurationParser.nextOccurrence(of: ClockTime(hour: 7, minute: 30), after: exact, calendar: calendar)

        XCTAssertEqual(result, try makeDate(calendar: calendar, day: 23, hour: 7, minute: 30))
    }

    private func makeUTCCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private func makeDate(calendar: Calendar, day: Int = 22, hour: Int, minute: Int) throws -> Date {
        let components = DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: 0)
        return try XCTUnwrap(calendar.date(from: components))
    }
}
