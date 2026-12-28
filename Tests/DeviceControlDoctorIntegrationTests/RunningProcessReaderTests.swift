import DoctorCore
import XCTest
@testable import DeviceControlDoctorModule

final class RunningProcessReaderTests: LiveProgramTestCase {
    private func reading(of process: Process) throws -> RunningProcess? {
        try RunningProcessReader().read().first { $0.id == process.processIdentifier }
    }

    func testFindsAProgramWhoseFileWasDeleted() throws {
        let before = Date()
        let process = try start("tool")
        XCTAssertEqual(try reading(of: process)?.file, .found)

        try FileManager.default.removeItem(at: folder.appendingPathComponent("tool"))
        let missing = try XCTUnwrap(try reading(of: process))
        XCTAssertEqual(missing.file, .missing)
        XCTAssertEqual(missing.shortName, "tool")
        XCTAssertEqual(missing.launchPath, folder.appendingPathComponent("tool").path)
        XCTAssertEqual(missing.parentID, ProcessInfo.processInfo.processIdentifier)
        XCTAssertEqual(try XCTUnwrap(missing.startedAt).timeIntervalSince(before), 0, accuracy: 60)
    }

    func testFindsAProgramWhoseFolderWasReplaced() throws {
        let process = try start("package/bin/tool")
        try replace("package", with: "package/bin/tool")
        XCTAssertEqual(try reading(of: process)?.file, .missing)
    }

    func testAMovedProgramKeepsItsIdentity() throws {
        let process = try start("tool")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("tool"), to: folder.appendingPathComponent("moved"))
        let moved = try XCTUnwrap(try reading(of: process))
        XCTAssertEqual(moved.file, .found)
        XCTAssertNil(moved.launchPath)
    }

    func testLeavesOutAProgramThatEnded() throws {
        let process = try start("tool")
        // A child that ended but that nobody waited for has no file either.
        var ended: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("true"), nil]
        defer { free(arguments[0]) }
        XCTAssertEqual(posix_spawn(&ended, "/usr/bin/true", nil, nil, &arguments, nil), 0)
        defer { waitpid(ended, nil, 0) }
        var state = siginfo_t()
        XCTAssertEqual(waitid(P_PID, id_t(ended), &state, WEXITED | WNOWAIT), 0)

        let processes = try RunningProcessReader().read()
        XCTAssertFalse(processes.contains { $0.id == ended })
        XCTAssertTrue(processes.contains { $0.id == process.processIdentifier })
    }

    func testReadsProgramsOfOtherUsers() throws {
        let launchd = try XCTUnwrap(try RunningProcessReader().read().first { $0.id == 1 })
        XCTAssertEqual(launchd.file, .found)
        XCTAssertEqual(launchd.shortName, "launchd")
    }
}
