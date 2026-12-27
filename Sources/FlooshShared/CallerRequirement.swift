import Foundation
import Security

/// Wer den Root-Helper ansprechen darf.
///
/// Die Bundle-ID allein kann jede App angeben. Ist floosh mit einer Developer
/// ID signiert, verlangt der Helper deshalb zusätzlich dasselbe Team wie bei
/// sich selbst. Das Team liest er aus der eigenen Signatur, im Code steht keins.
/// Ad hoc signierte Builds haben kein Team, dort bleibt nur die Bundle-ID.
public enum CallerRequirement {

    static let bundleID = "digital.jrn.floosh"

    enum Failure: Error { case unreadableSignature(OSStatus), invalidTeamID }

    /// Regel für den laufenden Prozess. Wirft, wenn die eigene Signatur nicht
    /// lesbar ist: Dann lieber niemanden annehmen als still weniger prüfen.
    public static func forCurrentProcess() throws -> String {
        try text(teamID: ownTeamID())
    }

    static func text(teamID: String?) throws -> String {
        let base = "identifier \"\(bundleID)\""
        guard let teamID else { return base }
        guard teamID.count == 10,
              teamID.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
        else { throw Failure.invalidTeamID }
        return base + " and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    /// `nil` bei Ad-hoc-Signatur.
    private static func ownTeamID() throws -> String? {
        var code: SecCode?
        var status = SecCodeCopySelf([], &code)
        guard status == errSecSuccess, let code else { throw Failure.unreadableSignature(status) }
        var staticCode: SecStaticCode?
        status = SecCodeCopyStaticCode(code, [], &staticCode)
        guard status == errSecSuccess, let staticCode else { throw Failure.unreadableSignature(status) }
        var info: CFDictionary?
        status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard status == errSecSuccess, let info = info as? [String: Any] else {
            throw Failure.unreadableSignature(status)
        }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
