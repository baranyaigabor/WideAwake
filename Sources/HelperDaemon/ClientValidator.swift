import Foundation
import OSLog
import Security
import SharedKit

/// Decides whether a connecting process is the genuine WideAwake app.
///
/// The check resolves the client's code object from its audit token and validates it against a code signing
/// requirement. When the helper itself is signed with a Team ID, the client must carry the same Team ID. Unsigned
/// and ad-hoc development builds have no Team ID and are therefore matched by signing identifier only.
struct ClientValidator {
    private let appIdentifier: String
    private let teamIdentifier: String?
    private let logger: Logger

    /// Creates a validator.
    /// - Parameters:
    ///   - appIdentifier: Signing identifier the client must carry.
    ///   - teamIdentifier: Team ID the client must carry, or `nil` to match by identifier only.
    ///   - logger: Receives rejection reasons.
    init(
        appIdentifier: String = WideAwakeConstants.appBundleIdentifier,
        teamIdentifier: String? = ClientValidator.currentTeamIdentifier(),
        logger: Logger = Logger(subsystem: WideAwakeConstants.helperBundleIdentifier, category: "ClientValidator")
    ) {
        self.appIdentifier = appIdentifier
        self.teamIdentifier = teamIdentifier
        self.logger = logger
    }

    /// Code signing requirement string the client has to satisfy.
    var requirementString: String {
        var requirement = "identifier \"\(appIdentifier)\""
        if let teamIdentifier {
            requirement += " and anchor apple generic and certificate leaf[subject.OU] = \"\(teamIdentifier)\""
        }
        return requirement
    }

    /// Validates the process behind the given audit token.
    /// - Parameter auditToken: Raw bytes of the client's `audit_token_t`.
    /// - Returns: `true` when the process satisfies the requirement.
    func isValid(auditToken: Data) -> Bool {
        let attributes = [kSecGuestAttributeAudit as String: auditToken] as CFDictionary
        var guestCode: SecCode?
        let guestStatus = SecCodeCopyGuestWithAttributes(nil, attributes, SecCSFlags(), &guestCode)
        guard guestStatus == errSecSuccess, let guestCode else {
            logger.error("Could not resolve client code object, status \(guestStatus, privacy: .public)")
            return false
        }

        var requirement: SecRequirement?
        let requirementStatus = SecRequirementCreateWithString(requirementString as CFString, SecCSFlags(), &requirement)
        guard requirementStatus == errSecSuccess, let requirement else {
            logger.error("Could not build client requirement, status \(requirementStatus, privacy: .public)")
            return false
        }

        let validityStatus = SecCodeCheckValidity(guestCode, SecCSFlags(), requirement)
        guard validityStatus == errSecSuccess else {
            logger.error("Client rejected by signature check, status \(validityStatus, privacy: .public)")
            return false
        }
        return true
    }

    /// Team ID of the running helper, or `nil` when it is unsigned or ad-hoc signed.
    static func currentTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }

        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dictionary = information as? [String: Any] else {
            return nil
        }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
