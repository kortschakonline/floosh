import XCTest
@testable import Floosh

@MainActor
final class FileShelfTests: XCTestCase {

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        // Fester Name: macOS lässt je Name eine leere Datei zurück
        let name = "digital.jrn.flooshtest.shelf"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    func testHiddenOnFreshInstall() throws {
        try withDefaults { XCTAssertFalse(FileShelf(defaults: $0).showInDropdown) }
    }

    func testOwnChoiceWins() throws {
        try withDefaults { defaults in
            FileShelf(defaults: defaults).showInDropdown = true
            XCTAssertTrue(FileShelf(defaults: defaults).showInDropdown)
        }
    }

    func testParkedFilesStayVisibleAfterUpdate() throws {
        try withDefaults { defaults in
            XCTAssertEqual(FileShelf(defaults: defaults).add([URL(fileURLWithPath: "/usr/bin/true")]), 1)
            XCTAssertNil(defaults.object(forKey: "shelf.inDropdown"))
            XCTAssertTrue(FileShelf(defaults: defaults).showInDropdown)
        }
    }

    func testChosenOffStaysOffEvenWithFiles() throws {
        try withDefaults { defaults in
            let shelf = FileShelf(defaults: defaults)
            shelf.add([URL(fileURLWithPath: "/usr/bin/true")])
            shelf.showInDropdown = false
            XCTAssertFalse(FileShelf(defaults: defaults).showInDropdown)
        }
    }
}
