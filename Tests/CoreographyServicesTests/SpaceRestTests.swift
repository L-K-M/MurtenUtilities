import Foundation
import XCTest
@testable import CoreographyDrivers
@testable import CoreographyKit
@testable import CoreographyServices

/// "macOS and the rest", taken apart in turn.
final class SpaceRestTests: XCTestCase {
    private let volume = VolumeCapacity(RawVolume(
        path: "/", name: "Macintosh HD", kind: .internal, isStartup: true,
        capacity: RawVolumeCapacity(totalBytes: 1_000, availableBytes: 200)
    ))

    private func sizes(_ bytes: [SpaceArea: Int64], partly: Set<SpaceArea> = []) -> [SpaceArea: SpaceAreaSize] {
        Dictionary(uniqueKeysWithValues: bytes.map { area, bytes in
            (area, SpaceAreaSize(area: area, bytes: bytes, largest: [], completeness: partly.contains(area) ? .unreadable(1) : .complete,
                                 path: nil))
        })
    }

    private func rest(
        _ sizes: [SpaceArea: SpaceAreaSize], unmeasured: [SpaceArea] = [], snapshots: Int? = 0, isComplete: Bool = true
    ) -> SpaceBraid {
        let whole = SpaceBraid(volume: volume, sizes: sizes, unmeasured: unmeasured, measuring: nil)
        return SpaceBraid(restOf: whole, sizes: sizes, snapshots: snapshots, isComplete: isComplete)
    }

    // MARK: - Braid

    func testTheRestIsARopeOfItsOwn() throws {
        let measured = sizes([.library: 300, .macOS: 100, .swap: 50, .logs: 250, .sharedFolder: 0])
        let whole = SpaceBraid(volume: volume, sizes: measured, unmeasured: [], measuring: nil)
        XCTAssertEqual(whole.strands.map(\.kind), [.area(.library), .rest], "the volume's rope keeps the rest in one piece")

        let rest = rest(measured)
        XCTAssertEqual(rest.usedBytes, 500, "what the volume's rope leaves for the rest")
        XCTAssertEqual(rest.strands.map(\.kind), [.area(.logs), .area(.macOS), .area(.swap), .unidentified])
        XCTAssertEqual(rest.strands.map(\.bytes), [250, 100, 50, 100])
        XCTAssertEqual(rest.strands.compactMap(\.share).reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(rest.spans.last?.upperBound ?? 0, 1, accuracy: 1e-9, "all of it is used space")
        XCTAssertFalse(try XCTUnwrap(rest.strands.last).isUpperBound)
        XCTAssertTrue(rest.reconciles)
    }

    func testWhatIsNotIdentifiedIsAtMostWhileAnythingWasNotSeen() {
        let measured = sizes([.library: 300, .macOS: 100])
        XCTAssertEqual(rest(measured).strands.last?.isUpperBound, false)
        XCTAssertEqual(rest(measured, isComplete: false).strands.last?.isUpperBound, true)
        XCTAssertEqual(rest(measured, unmeasured: [.documents]).strands.last?.isUpperBound, true,
                       "folders macOS must allow first are in there too")
        XCTAssertEqual(rest(sizes([.logs: 100], partly: [.logs])).strands.last?.isUpperBound, true)
        XCTAssertEqual(rest(sizes([.library: 100], partly: [.library])).strands.last?.isUpperBound, true)
    }

    func testSnapshotsAreListedWithoutASizeBesideWhatTheyMayExplain() {
        let braid = rest(sizes([.macOS: 100]), snapshots: 3)
        XCTAssertEqual(braid.strands.map(\.kind), [.area(.macOS), .snapshots(3), .unidentified])
        XCTAssertNil(braid.strands[1].bytes)
        XCTAssertNil(braid.strands[1].share)
        XCTAssertEqual(braid.strands[2].bytes, 700, "macOS does not say how much they hold")
        XCTAssertTrue(braid.reconciles)
        XCTAssertEqual(braid.spans[1].lowerBound, braid.spans[1].upperBound, "no invented stretch of the rope")

        for none in [0, nil] { XCTAssertEqual(rest(sizes([.macOS: 100]), snapshots: none).strands.count, 2) }
    }

    func testFoldersAddingUpToMoreThanTheRestInventNoRemainder() {
        let over = rest(sizes([.library: 300, .logs: 600]))
        XCTAssertNil(over.strands.last?.bytes)
        XCTAssertFalse(over.reconciles)
        XCTAssertEqual(over.spans.last?.upperBound ?? 0, 1, accuracy: 1e-9)

        let unknown = rest(sizes([.library: 900, .logs: 100]))
        XCTAssertEqual(unknown.strands.map(\.bytes), [100, nil], "the home folder alone overran, so the rest has no size")
        XCTAssertNil(unknown.strands[0].share)
        XCTAssertEqual(unknown.spans.last?.upperBound ?? 0, 1, accuracy: 1e-9)
    }

    // MARK: - Surveyor

    private static let container = RawStartupContainer(systemDevice: "disk3s1", dataDevice: "disk3s5", volumes: [
        RawAPFSVolume(device: "disk3s1", name: "Macintosh HD", roles: ["System"], bytesInUse: 100),
        RawAPFSVolume(device: "disk3s5", name: "Data", roles: ["Data"], bytesInUse: 600)
    ])

    @MainActor
    private func makeSurveyor(_ driver: Folders, _ volumes: Container) throws -> SpaceSurveyor {
        let suite = "SpaceRestTests.\(UUID())"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let survey = SpaceSurvey(driver: driver, volumes: volumes, symbols: Symbols(), home: "/Users/me", userTemporary: [])
        return SpaceSurveyor(survey: survey, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    @MainActor
    func testTheRestIsMeasuredOnlyOnceThePersonOpensIt() async throws {
        let driver = Folders(), volumes = Container(.success(Self.container), snapshots: .success(2))
        let surveyor = try makeSurveyor(driver, volumes)

        surveyor.refreshIfStale()
        await waitUntilIdle(surveyor)
        let unopened = await (driver.roots, volumes.reads)
        XCTAssertFalse(unopened.0.contains("/Library"))
        XCTAssertEqual(unopened.1, 0)
        XCTAssertNil(surveyor.restMeasuredAt)
        XCTAssertEqual(surveyor.restBraid(for: volume).strands.last?.isUpperBound, true, "nothing in the rest was measured yet")

        surveyor.refreshRestIfStale()
        await waitUntilIdle(surveyor)
        let opened = await driver.roots
        XCTAssertTrue(opened.contains("/Library"))
        XCTAssertEqual(opened.filter { $0 == "/Applications" }.count, 1, "the home folder's sizes are kept")
        XCTAssertEqual(surveyor.sizes[.macOS]?.bytes, 100)
        XCTAssertEqual(surveyor.sizes[.symbolCache]?.bytes, 30)
        XCTAssertEqual(surveyor.snapshots, 2)
        XCTAssertNotNil(surveyor.restMeasuredAt)
        XCTAssertNil(surveyor.measuring)

        surveyor.refreshRestIfStale()
        XCTAssertFalse(surveyor.isMeasuring, "a fresh survey is shown as is")
        surveyor.refreshRestIfStale(now: Date() + SpaceSurveyor.freshness + 1)
        XCTAssertTrue(surveyor.isMeasuring)
        await waitUntilIdle(surveyor)
    }

    @MainActor
    func testOpeningTheRestDuringASurveyFollowsOnFromIt() async throws {
        let driver = Folders()
        let surveyor = try makeSurveyor(driver, Container(.success(Self.container), snapshots: .success(0)))
        surveyor.measure()
        surveyor.measureRest()
        await waitUntilIdle(surveyor)

        let roots = await driver.roots
        XCTAssertEqual(roots.filter { $0 == "/Applications" }.count, 1, "the running survey is not started over")
        XCTAssertNotNil(surveyor.measuredAt)
        XCTAssertNotNil(surveyor.restMeasuredAt)
    }

    @MainActor
    func testReopeningTheLensWhileOnlyTheRestIsMeasuredStillRefreshesTheHome() async throws {
        let driver = Folders()
        let surveyor = try makeSurveyor(driver, Container(.success(Self.container), snapshots: .success(0)))
        surveyor.refreshIfStale()
        await waitUntilIdle(surveyor)

        surveyor.measureRest()
        surveyor.refreshIfStale(now: Date() + SpaceSurveyor.freshness + 1)
        await waitUntilIdle(surveyor)

        let roots = await driver.roots
        XCTAssertEqual(roots.filter { $0 == "/Applications" }.count, 2, "its sizes were too old to show")
        XCTAssertNotNil(surveyor.restMeasuredAt, "and the rest follows")
    }

    @MainActor
    func testAllowingMoreFoldersDoesNotDropTheRest() async throws {
        let driver = Folders()
        let surveyor = try makeSurveyor(driver, Container(.success(Self.container), snapshots: .success(0)))
        surveyor.measureRest()
        surveyor.measure(.askingMacOS)
        await waitUntilIdle(surveyor)

        let roots = await driver.roots
        XCTAssertTrue(roots.contains("/Users/me/Documents"))
        XCTAssertNotNil(surveyor.restMeasuredAt)
        XCTAssertNil(surveyor.measuring)
    }

    @MainActor
    func testVolumesMacOSDidNotReportLeaveTheRestAtMost() async throws {
        let volumes = Container(.failure(.unavailable("Fixture")), snapshots: .failure(.unavailable("Fixture")))
        let surveyor = try makeSurveyor(Folders(), volumes)
        surveyor.measureRest()
        await waitUntilIdle(surveyor)

        XCTAssertTrue(surveyor.volumesUnreadable)
        XCTAssertNil(surveyor.snapshots)
        XCTAssertNil(surveyor.sizes[.macOS])
        XCTAssertNotNil(surveyor.sizes[.sharedLibrary], "the folders are measured all the same")
        XCTAssertEqual(surveyor.restBraid(for: volume).strands.last?.isUpperBound, true)

        await volumes.answer(.success(Self.container))
        surveyor.measureRest()
        await waitUntilIdle(surveyor)
        XCTAssertFalse(surveyor.volumesUnreadable)
        XCTAssertEqual(surveyor.sizes[.macOS]?.bytes, 100)
    }

    @MainActor
    func testAVolumeRemovedSinceTheLastSurveyLeavesNoSizeBehind() async throws {
        let projects = RawAPFSVolume(device: "disk3s7", name: "Projects", roles: [], bytesInUse: 40)
        let before = RawStartupContainer(systemDevice: "disk3s1", dataDevice: "disk3s5", volumes: Self.container.volumes + [projects])
        let volumes = Container(.success(before), snapshots: .success(0))
        let surveyor = try makeSurveyor(Folders(), volumes)
        surveyor.measureRest()
        await waitUntilIdle(surveyor)
        XCTAssertEqual(surveyor.sizes[.otherVolumes]?.bytes, 40)

        await volumes.answer(.success(Self.container))
        surveyor.measureRest()
        await waitUntilIdle(surveyor)
        XCTAssertNil(surveyor.sizes[.otherVolumes])
    }

    @MainActor
    private func waitUntilIdle(_ surveyor: SpaceSurveyor) async {
        for _ in 0..<500 where surveyor.isMeasuring { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(surveyor.isMeasuring)
    }
}

private struct Symbols: SymbolCacheReading {
    func bytes() async -> Int64? { 30 }
}

private actor Folders: FolderSizing {
    private(set) var roots: [String] = []

    func size(of roots: [FolderRoot], skipping: Set<String>, deadline: ContinuousClock.Instant) async -> RawFolderSize {
        self.roots += roots.map(\.path)
        return RawFolderSize(bytes: 10, children: [:], unreadable: 0, files: 1, ending: .complete)
    }
}

private actor Container: APFSVolumeReading {
    private(set) var reads = 0
    private var container: Result<RawStartupContainer, APFSReadError>
    private let snapshots: Result<Int, APFSReadError>

    init(_ container: Result<RawStartupContainer, APFSReadError>, snapshots: Result<Int, APFSReadError>) {
        self.container = container
        self.snapshots = snapshots
    }

    func answer(_ container: Result<RawStartupContainer, APFSReadError>) { self.container = container }

    func startupContainer() async -> Result<RawStartupContainer, APFSReadError> {
        reads += 1
        return container
    }

    func dataSnapshotCount() async -> Result<Int, APFSReadError> { snapshots }
}
