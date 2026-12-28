import XCTest
@testable import DeviceControlDoctorModule

/// Which recorded path can belong to a running program whose file is gone.
final class ProgramFileTests: XCTestCase {
    private func canHaveBeen(_ fileName: String, name: String) -> Bool {
        ProgramFile.missing(launchPath: nil, name: name).canHaveBeen(at: "/fixture/\(fileName)")
    }

    /// The kernel keeps 15 bytes of a name, which can end anywhere.
    func testANameThatWasCutMatchesItsFile() {
        let fileNames = [
            "Company Updater Service",
            "Programmausgeb\u{FC}hren",      // within a letter
            "Programmausgebu\u{308}hren",    // between a letter and its accent
            "ProgramFlag\u{1F1E8}\u{1F1ED} Helper",
            "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} Family",
        ]
        for fileName in fileNames {
            let name = String(decoding: fileName.utf8.prefix(15), as: UTF8.self)
            XCTAssertTrue(canHaveBeen(fileName, name: name), "\(name) from \(fileName)")
        }
    }

    /// The kernel keeps the name as it was typed, and the file system accepts
    /// more than one spelling.
    func testANameMatchesInEverySpellingThatStartsTheFile() {
        for (typed, fileName) in [("TOOL", "tool"), ("pru\u{308}fer", "Pr\u{FC}fer"), ("STRASSE", "stra\u{DF}e")] {
            XCTAssertTrue(canHaveBeen(fileName, name: typed), "\(typed) for \(fileName)")
        }
    }

    func testAnotherNameDoesNotMatch() {
        XCTAssertFalse(canHaveBeen("Company Updates", name: "Company Updater"))
        XCTAssertFalse(canHaveBeen("tool", name: "tool-1.2.3"))
    }

    func testANameThatCannotBeReadCanBelongToAnyFile() {
        XCTAssertTrue(canHaveBeen("tool", name: ""))
        XCTAssertTrue(canHaveBeen("tool", name: "\u{FFFD}"))
    }

    func testAProgramThatHasItsFileIsNotGuessedAt() {
        XCTAssertFalse(ProgramFile.found(path: "/fixture/tool").canHaveBeen(at: "/fixture/tool"))
    }
}
