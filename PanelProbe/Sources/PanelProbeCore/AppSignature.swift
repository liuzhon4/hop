import Foundation
import Security

public enum AppSigningKind: Equatable, Sendable {
    case adHoc
    case selfSigned
    case developerID
    case unknown
}

public enum AppSignature {
    public static func classify(certificateCount: Int, teamIdentifier: String?) -> AppSigningKind {
        if certificateCount == 0 { return .adHoc }
        if let teamIdentifier, !teamIdentifier.isEmpty { return .developerID }
        return .selfSigned
    }

    public static func current() -> AppSigningKind {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return .unknown }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return .unknown }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else { return .unknown }
        let certificates = info[kSecCodeInfoCertificates as String] as? [Any] ?? []
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        return classify(certificateCount: certificates.count, teamIdentifier: team)
    }
}
