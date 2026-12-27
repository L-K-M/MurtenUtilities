import DoctorCore
import XCTest
@testable import DeviceControlDoctorModule

/// Runs a real program and changes its file underneath it.
final class RunningProcessReaderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("RunningProcessReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(_ path: String) throws -> Process {
        let program = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/cat"), to: program)
        // Apple's signature is only valid at the original path.
        let sign = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["--force", "--sign", "-", program.path])
        sign.waitUntilExit()
        XCTAssertEqual(sign.terminationStatus, 0)

        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = program
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        addTeardownBlock {
            process.terminate()
            process.waitUntilExit()
        }
        // Once it answers, it has loaded and no longer needs its file.
        input.fileHandleForWriting.write(Data("ready".utf8))
        XCTAssertEqual(output.fileHandleForReading.availableData, Data("ready".utf8))
        return process
    }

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

    /// The way npm and app updaters replace a program.
    func testFindsAProgramWhoseFolderWasReplaced() throws {
        let process = try start("package/bin/tool")
        let package = folder.appendingPathComponent("package"), old = folder.appendingPathComponent("old")
        try FileManager.default.moveItem(at: package, to: old)
        try FileManager.default.createDirectory(at: package.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: package.appendingPathComponent("bin/tool"))
        try FileManager.default.removeItem(at: old)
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
