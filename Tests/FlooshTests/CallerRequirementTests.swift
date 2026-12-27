import Security
import XCTest
@testable import FlooshShared

final class CallerRequirementTests: XCTestCase {

    private func assertCompiles(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement),
                       errSecSuccess, text, file: file, line: line)
    }

    func testAdHocChecksBundleIDOnly() throws {
        let text = try CallerRequirement.text(teamID: nil)
        XCTAssertEqual(text, "identifier \"digital.jrn.floosh\"")
        assertCompiles(text)
    }

    func testSignedBuildRequiresSameTeam() throws {
        let text = try CallerRequirement.text(teamID: "ABCDE12345")
        XCTAssertTrue(text.hasPrefix("identifier \"digital.jrn.floosh\" and anchor apple generic"))
        XCTAssertTrue(text.hasSuffix("certificate leaf[subject.OU] = \"ABCDE12345\""))
        assertCompiles(text)
    }

    func testRejectsMalformedTeamID() {
        for bad in ["", "ABC", "abcde12345", "ABCDE1234\"", "ABCDE123456"] {
            XCTAssertThrowsError(try CallerRequirement.text(teamID: bad), bad)
        }
    }

    func testReadsOwnSignature() {
        XCTAssertNoThrow(try CallerRequirement.forCurrentProcess())
    }
}
