import ArgumentParser
import Foundation
import SharedKit

/// Turns the validated flags of `wideawake on` into the request sent to the app.
struct StartRequestBuilder {
    var mode: AppMode
    var forever: Bool
    var duration: String?
    var until: String?
    var applications: [String]
    var pids: [Int32]

    /// Builds the session start request.
    ///
    /// Without an explicit duration the session lasts until stopped, or until the watched processes end
    /// when `--while-running` or `--pid` is given.
    /// - Parameters:
    ///   - now: Reference time used to resolve `--until`.
    ///   - calendar: Calendar used to resolve `--until`.
    /// - Throws: `ValidationError` for conflicting or malformed options.
    func build(now: Date = Date(), calendar: Calendar = .current) throws -> SessionStartRequest {
        let targets = try processTargets()
        let spec = try durationSpec(hasTargets: !targets.isEmpty, now: now, calendar: calendar)
        return SessionStartRequest(mode: mode, duration: spec, processTargets: targets)
    }

    /// Classifies a `--while-running` value as bundle identifier (reverse-DNS form) or process name.
    static func target(forApplication value: String) -> ProcessTarget {
        isBundleIdentifier(value) ? .bundleIdentifier(value) : .name(value)
    }

    private func durationSpec(hasTargets: Bool, now: Date, calendar: Calendar) throws -> DurationSpec {
        let chosen = [forever, duration != nil, until != nil].filter { $0 }.count
        guard chosen <= 1 else {
            throw ValidationError("Use only one of --forever, --for and --until.")
        }
        if let duration {
            return .countdown(seconds: try parseDuration(duration))
        }
        if let until {
            return .until(try parseUntil(until, now: now, calendar: calendar))
        }
        if forever {
            return .indefinite
        }
        return hasTargets ? .processBound : .indefinite
    }

    private func processTargets() throws -> [ProcessTarget] {
        let named = try applications.map { value -> ProcessTarget in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ValidationError("--while-running needs an application name or bundle identifier.")
            }
            return Self.target(forApplication: trimmed)
        }
        let identified = try pids.map { pid -> ProcessTarget in
            guard pid > 0 else {
                throw ValidationError("--pid needs a positive process identifier.")
            }
            return .pid(pid)
        }
        return named + identified
    }

    private func parseDuration(_ text: String) throws -> TimeInterval {
        do {
            return try DurationParser.parse(text)
        } catch {
            throw ValidationError(error.localizedDescription)
        }
    }

    private func parseUntil(_ text: String, now: Date, calendar: Calendar) throws -> Date {
        do {
            let time = try DurationParser.parseClockTime(text)
            guard let date = DurationParser.nextOccurrence(of: time, after: now, calendar: calendar) else {
                throw ValidationError("'\(text)' could not be resolved to a point in time.")
            }
            return date
        } catch let error as ValidationError {
            throw error
        } catch {
            throw ValidationError(error.localizedDescription)
        }
    }

    private static func isBundleIdentifier(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        return components.count >= 3
            && components.allSatisfy { !$0.isEmpty }
            && value.unicodeScalars.allSatisfy(allowed.contains)
    }
}
