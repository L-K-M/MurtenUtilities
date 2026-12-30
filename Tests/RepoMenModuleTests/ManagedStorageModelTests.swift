import Foundation
import XCTest
@testable import RepoMenModule
@testable import RepoMenCore

final class ManagedStorageModelTests: XCTestCase {
    @MainActor
    func testALinkMeasuresOnceAndKeepsTheSizesOnScreen() async throws {
        let documentation = try XCTUnwrap(URL(string: "https://example.com"))
        let area = ManagedStorageArea(id: "runtime", title: "iOS simulator runtimes", path: "/fixture", instructions: "",
                                      documentationURL: documentation, applicationBundleIDs: [], command: nil)
        let measured = Counter()
        let storage = ManagedStorageModel(areasProvider: { [area] }, measurement: { _ in .measured(measured.next()) })

        storage.measureIfNeeded()
        XCTAssertTrue(storage.isMeasuring)
        storage.measureIfNeeded()
        await waitUntilIdle(storage)
        XCTAssertEqual(storage.areas.map(\.state), [.measured(1)], "a second link does not start over")

        storage.measureIfNeeded()
        XCTAssertFalse(storage.isMeasuring)
        storage.measure()
        await waitUntilIdle(storage)
        XCTAssertEqual(storage.areas.map(\.state), [.measured(2)], "Measure still measures again")
    }

    @MainActor
    private func waitUntilIdle(_ storage: ManagedStorageModel) async {
        for _ in 0..<500 where storage.isMeasuring { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(storage.isMeasuring)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int64 = 0

    func next() -> Int64 {
        lock.withLock {
            count += 1
            return count
        }
    }
}
