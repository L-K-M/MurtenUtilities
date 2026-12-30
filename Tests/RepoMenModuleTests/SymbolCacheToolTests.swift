import XCTest
@testable import RepoMenModule

final class SymbolCacheToolTests: XCTestCase {
    private func tool(_ script: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("symbolscache-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testReadsTheSizeFromTheToolItIsGiven() throws {
        let answering = try tool("[ \"$1\" = status ] && echo 'bytes total:  3.00 GB'")
        XCTAssertEqual(SymbolCacheTool.measure(tool: answering), .measured(3 * 1_073_741_824))

        let failing = try tool("echo 'bytes total:  3.00 GB'; exit 1")
        guard case .failed = SymbolCacheTool.measure(tool: failing) else { return XCTFail("a failed run reports no size") }
    }

    func testAToolThatWillNotStopDoesNotHoldUpTheOtherSizes() throws {
        let stuck = try tool("trap '' TERM; exec /bin/sleep 6")
        let start = ContinuousClock.now
        guard case .failed = SymbolCacheTool.measure(tool: stuck, timeout: 0.3) else { return XCTFail("it never answered") }
        XCTAssertLessThan(start.duration(to: .now), .seconds(4))
    }
}
