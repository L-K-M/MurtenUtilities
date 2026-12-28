import DoctorCore
import XCTest
@testable import DeviceControlDoctorModule

/// Reset All has to account for every running program, also for one whose
/// file an update or removal took away.
@MainActor
final class ResetAllMissingFileTests: LiveProgramTestCase {
    private let lifecycle = WorkspaceApplicationLifecycle()
    private let identifier = "com.example.murten-test.\(UUID().uuidString)"

    private func running(matching client: String) async throws -> [AffectedProcess] {
        do {
            return try await lifecycle.runningProcesses(matching: [client])
        } catch LifecycleError.processPathUnavailable(_, let code) where [EACCES, EPERM].contains(code) {
            throw XCTSkip("This host doesn't let a program look at the others")
        }
    }

    private func affected(by client: String, _ process: Process) async throws -> AffectedProcess? {
        try await running(matching: client).first { $0.id == process.processIdentifier }
    }

    func testAProgramWithoutAFileDoesNotStopTheInventory() async throws {
        _ = try start("tool")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("tool"))

        let running = try await running(matching: "com.example.definitely-not-running")

        // A helper whose app was removed may be running on this Mac, too.
        XCTAssertTrue(running.allSatisfy(\.mayBeUnrelated))
    }

    func testFindsAnAffectedProgramWhoseFileWasDeleted() async throws {
        let process = try start("tool", identifier: identifier)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("tool"))

        let found = try await affected(by: identifier, process)

        let running = try XCTUnwrap(found, "its signature still names it")
        XCTAssertEqual(running.name, "tool")
        XCTAssertEqual(running.executablePath, folder.appendingPathComponent("tool").path)
        XCTAssertTrue(running.canForceTerminate)
        XCTAssertFalse(running.mayBeUnrelated)
    }

    /// The file that has its place now belongs to another version, or to
    /// another program altogether.
    func testAReplacedProgramKeepsTheIdentityItRunsWith() async throws {
        let process = try start("package/bin/tool", identifier: identifier)
        try replace("package", with: "package/bin/tool")

        let found = try await affected(by: identifier, process)

        XCTAssertNotNil(found)
    }

    /// macOS records command-line tools by the path of their file. A program
    /// started through a link only remembers the link.
    func testFindsAPathClientStartedThroughALink() async throws {
        let process = try start("tool-1.2.3", link: "tool")
        let client = folder.appendingPathComponent("tool-1.2.3").path
        let before = try await affected(by: client, process)
        XCTAssertEqual(before?.mayBeUnrelated, false)
        try FileManager.default.removeItem(atPath: client)

        let after = try await affected(by: client, process)
        XCTAssertNotNil(after)

        // Nothing but its name tells what it is to someone who looks now.
        let found = try await WorkspaceApplicationLifecycle().runningProcesses(matching: [client])
            .first { $0.id == process.processIdentifier }
        XCTAssertEqual(found?.mayBeUnrelated, true)
        XCTAssertEqual(found?.executablePath, folder.appendingPathComponent("tool").path)
    }

    func testFindsTheHelperOfAnAppThatWasRemoved() async throws {
        let process = try start("Gone.app/Contents/MacOS/helper", identifier: identifier)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Gone.app"))

        let found = try await affected(by: "com.example.murten-test.app", process)

        XCTAssertEqual(found?.mayBeUnrelated, true)
    }

    func testForceQuitsAProgramWhoseFileWasDeleted() async throws {
        let process = try start("tool", identifier: identifier)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("tool"))
        let found = try await affected(by: identifier, process)

        try lifecycle.forceTerminate(try XCTUnwrap(found))

        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
        XCTAssertEqual(process.terminationStatus, SIGKILL)
    }
}
