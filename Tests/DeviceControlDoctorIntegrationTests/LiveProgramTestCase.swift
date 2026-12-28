import XCTest

/// Runs real programs from a folder of its own, so that a test can change or
/// delete a program's file underneath it.
class LiveProgramTestCase: XCTestCase {
    private(set) var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("LiveProgramTestCase-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Copies a program to `path` and starts it, through `link` if one is given.
    func start(_ path: String, identifier: String? = nil, link: String? = nil) throws -> Process {
        var program = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/cat"), to: program)
        // Apple's signature is only valid at the original path.
        let naming = identifier.map { ["--identifier", $0] } ?? []
        let sign = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"),
                                   arguments: ["--force", "--sign", "-"] + naming + [program.path])
        sign.waitUntilExit()
        XCTAssertEqual(sign.terminationStatus, 0)
        if let link {
            let file = program
            program = folder.appendingPathComponent(link)
            try FileManager.default.createSymbolicLink(at: program, withDestinationURL: file)
        }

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

    /// Swaps a folder for one with a new file at `path`, the way npm and app
    /// updaters replace a program.
    func replace(_ name: String, with path: String) throws {
        let current = folder.appendingPathComponent(name), old = folder.appendingPathComponent("old")
        try FileManager.default.moveItem(at: current, to: old)
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: file)
        try FileManager.default.removeItem(at: old)
    }
}
