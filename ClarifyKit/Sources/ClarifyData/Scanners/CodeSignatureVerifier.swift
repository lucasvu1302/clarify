import Foundation
import Security

/// Checks binaries' code signatures for `PersistenceScanner`. A scan makes one, so a binary that several layers name is
/// checked once.
final class CodeSignatureVerifier {
    private let verify: @Sendable (String) -> (isTampered: Bool, isValid: Bool, teamID: String?)
    private var checked: [String: (isTampered: Bool, isValid: Bool, teamID: String?)] = [:]

    init(verify: @escaping @Sendable (String) -> (isTampered: Bool, isValid: Bool, teamID: String?)) {
        self.verify = verify
    }

    /// Whether `path`'s signature is broken, whether it passed the check, and its team, asked of `verify` the first time
    /// only.
    func signature(of path: String) -> (isTampered: Bool, isValid: Bool, teamID: String?) {
        if let known = checked[path] { return known }
        let result = verify(path)
        checked[path] = result
        return result
    }

    /// This Mac's check, through Security.framework: `SecStaticCodeCheckValidity`'s basic check, with no requirement.
    /// A signature is valid only when that check passed, and tampered when it found the signature broken.
    static func verifyBinarySignature(at path: String) -> (isTampered: Bool, isValid: Bool, teamID: String?) {
        let url = URL(fileURLWithPath: path) as CFURL
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return (false, false, nil)
        }

        let validStatus = SecStaticCodeCheckValidity(
            code,
            SecCSFlags(rawValue: kSecCSBasicValidateOnly),
            nil
        )
        var infoCF: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF)
        let info = infoCF as? [String: Any]
        let teamID = info?[kSecCodeInfoTeamIdentifier as String] as? String

        let isTampered = (validStatus == errSecCSBadResource || validStatus == errSecCSSignatureFailed)
        return (isTampered, validStatus == errSecSuccess, teamID)
    }
}
