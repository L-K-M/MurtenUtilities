import XCTest
@testable import DoctorCore

final class FileAccessReportTests: XCTestCase {
    private let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(_ processes: [RunningProcess], apps: [Int32: String] = [:]) -> FileAccessReport {
        FileAccessReport(processes: processes, checkedAt: checkedAt) { apps[$0] }
    }

    private func process(_ id: Int32, parent: Int32 = 1, _ file: RunningProcess.ProgramFile = .found,
                         name: String = "tool", path: String? = nil) -> RunningProcess {
        RunningProcess(id: id, parentID: parent, shortName: name, file: file, launchPath: path)
    }

    func testListsOnlyProgramsWithoutAFile() {
        let report = report([process(10), process(11, .missing), process(12, .unknown), process(13)])
        XCTAssertEqual(report.programs.map(\.id), [11])
        XCTAssertEqual(report.identifiedCount, 2)
        XCTAssertEqual(report.uncheckedCount, 1)
        XCTAssertEqual(report.checkedAt, checkedAt)
    }

    func testNamesAProgramAfterTheAppThenItsPathThenTheKernelsShortName() {
        let missing = [
            process(10, .missing, name: "Notes Helper Ren", path: "/Applications/Notes.app/Contents/MacOS/NotesMain"),
            process(11, .missing, name: "server.exe", path: "/opt/tools/bin/server"),
            process(12, .missing, name: "daemon")
        ]
        XCTAssertEqual(report(missing, apps: [10: "Notes"]).programs.map(\.name), ["daemon", "Notes", "server"])
    }

    func testNamesTheNearestAppThatStartedAProgram() {
        let processes = [process(20), process(21, parent: 20), process(22, parent: 21), process(23, parent: 22, .missing)]
        XCTAssertEqual(report(processes, apps: [20: "Terminal", 21: "Editor"]).programs.first?.startedBy, "Editor")
    }

    func testAnAppAndAProgramNoAppStartedHaveNoStarter() {
        let processes = [process(20), process(21, parent: 20, .missing), process(30, .missing)]
        let report = report(processes, apps: [20: "Launcher", 21: "Player"])
        XCTAssertEqual(report.programs.map(\.startedBy), [nil, nil])
    }

    func testAParentThatEndedOrALoopEndsTheSearch() {
        XCTAssertNil(report([process(23, parent: 99, .missing)]).programs.first?.startedBy)
        let loop = [process(23, parent: 24, .missing), process(24, parent: 25), process(25, parent: 24)]
        XCTAssertNil(report(loop).programs.first?.startedBy)
    }
}
