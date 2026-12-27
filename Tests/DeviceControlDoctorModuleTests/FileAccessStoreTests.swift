import DoctorCore
import XCTest
@testable import DeviceControlDoctorModule

@MainActor final class FileAccessStoreTests: XCTestCase {
    private struct Reader: RunningProcessReading {
        var result: Result<[RunningProcess], POSIXError>
        func read() throws -> [RunningProcess] { try result.get() }
    }

    /// Gives each check the next list.
    private final class Lists: RunningProcessReading, @unchecked Sendable {
        private var lists: [[RunningProcess]]
        init(_ lists: [[RunningProcess]]) { self.lists = lists }
        func read() -> [RunningProcess] { lists.removeFirst() }
    }

    private let time = Date(timeIntervalSince1970: 1_800_000_000)
    private var requests = 0

    private func store(_ result: Result<[RunningProcess], POSIXError>, status: UInt32 = 0) -> FileAccessStore {
        FileAccessStore(reader: Reader(result: result), appName: { $0 == 7 ? "Editor" : nil },
                        requestRecheck: { self.requests += 1; return status }, now: { self.time })
    }

    func testACheckReportsAndAsksNothingOfMacOS() async {
        let processes = [RunningProcess(id: 7, parentID: 1, shortName: "editor", file: .found),
                         RunningProcess(id: 8, parentID: 7, shortName: "helper", file: .missing)]
        let store = store(.success(processes))
        await store.check()
        XCTAssertEqual(store.report?.programs, [UnidentifiedProgram(id: 8, name: "helper", startedBy: "Editor")])
        XCTAssertEqual(store.report?.checkedAt, time)
        XCTAssertNil(store.failure)
        XCTAssertNil(store.request)
        XCTAssertEqual(requests, 0)
    }

    func testAFailedCheckIsNotAnEmptyResult() async {
        let store = store(.failure(POSIXError(.EPERM)))
        await store.check()
        XCTAssertNil(store.report)
        XCTAssertNotNil(store.failure)
    }

    func testMacOSCanBeAskedOnceTheFirstCheckEnded() async {
        let found = store(.success([]))
        XCTAssertFalse(found.canAskForRecheck)
        await found.check()
        XCTAssertTrue(found.canAskForRecheck)

        let failed = store(.failure(POSIXError(.EPERM)))
        await failed.check()
        XCTAssertTrue(failed.canAskForRecheck)
    }

    func testAChangedListTakesBackTheLastRequest() async {
        let editor = RunningProcess(id: 7, parentID: 1, shortName: "editor", file: .missing)
        let store = FileAccessStore(reader: Lists([[], [], [editor]]), appName: { _ in nil },
                                    requestRecheck: { 0 }, now: { self.time })
        await store.check()
        store.askForRecheck()
        await store.check()
        XCTAssertEqual(store.request, .sent(time))
        await store.check()
        XCTAssertNil(store.request)
    }

    func testAskingMacOSIsRecordedWithItsOutcome() {
        let accepted = store(.success([]))
        accepted.askForRecheck()
        XCTAssertEqual(accepted.request, .sent(time))
        XCTAssertEqual(requests, 1)

        let refused = store(.success([]), status: 9)
        refused.askForRecheck()
        XCTAssertEqual(refused.request, .failed(9))
    }
}
