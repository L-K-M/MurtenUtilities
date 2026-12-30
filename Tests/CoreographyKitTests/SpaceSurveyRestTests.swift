import Foundation
import XCTest
@testable import CoreographyDrivers
@testable import CoreographyKit

/// What "macOS and the rest" is made of.
final class SpaceSurveyRestTests: XCTestCase {
    private static let home = "/Users/me"
    private static let temporary = ["/private/var/folders/f8/abc/T", "/private/var/folders/f8/abc/C"]
    private static let system = RawAPFSVolume(device: "disk3s1", name: "Macintosh HD", roles: ["System"], bytesInUse: 13_000)
    private static let data = RawAPFSVolume(device: "disk3s5", name: "Data", roles: ["Data"], bytesInUse: 260_000)

    private func survey(
        _ driver: any FolderSizing = Walked(), volumes: Listed = Listed(), symbols: Symbols = Symbols(size: nil)
    ) -> SpaceSurvey {
        SpaceSurvey(driver: driver, volumes: volumes, symbols: symbols, home: Self.home, userTemporary: Self.temporary)
    }

    private func container(_ others: [RawAPFSVolume]) -> RawStartupContainer {
        RawStartupContainer(systemDevice: "disk3s1", dataDevice: "disk3s5", volumes: [Self.system, Self.data] + others)
    }

    // MARK: - Folders

    func testNoFolderBelongsToTwoAreas() async throws {
        let driver = Walked()
        let survey = survey(driver)
        let areas = SpaceSurvey.order + SpaceSurvey.restOrder.filter { $0 != .symbolCache }
        for area in areas { _ = await survey.measure(area) }
        let calls = await driver.calls
        XCTAssertEqual(calls.count, areas.count)

        for (area, call) in zip(areas, calls) {
            for root in call.roots {
                for (other, otherCall) in zip(areas, calls) {
                    for inner in otherCall.roots where isInside(inner.path, root.path) {
                        guard area != other || inner.path != root.path else { continue }
                        let isSkipped = !isChosen(inner.path, by: root)
                            || call.skipping.contains { isInside(inner.path, $0) && isInside($0, root.path) }
                        XCTAssertTrue(isSkipped || splits(root, inner),
                                      "\(area) walks \(root.path) and counts \(inner.path) of \(other) again")
                    }
                }
            }
        }
    }

    func testTheRestStaysOutOfHomesAndOtherDisks() async throws {
        let driver = Walked()
        let survey = survey(driver)
        for area in SpaceSurvey.restOrder { _ = await survey.measure(area) }

        for call in await driver.calls {
            for root in call.roots {
                XCTAssertFalse(isInside(root.path, Self.home), root.path)
                for place in ["/Users/me/Documents", "/Users/other", "/Volumes/Backup"] where isInside(place, root.path) {
                    XCTAssertTrue(call.skipping.contains { isInside(place, $0) }, "\(root.path) leads to \(place)")
                }
            }
        }
        XCTAssertTrue(SpaceSurvey.restOrder.allSatisfy { !$0.asksMacOS }, "opening the rest never raises a prompt")
    }

    private func isInside(_ path: String, _ folder: String) -> Bool {
        (normal(path) + "/").hasPrefix(normal(folder) + "/")
    }

    /// The data volume's folders also appear at the top of the startup disk.
    private func normal(_ path: String) -> String {
        let data = "/System/Volumes/Data"
        return path.hasPrefix(data) ? String(path.dropFirst(data.count)) : path
    }

    /// Whether a walk of `root` takes the first-level item that leads to `path`.
    private func isChosen(_ path: String, by root: FolderRoot) -> Bool {
        let item = normal(path).dropFirst(normal(root.path).count).split(separator: "/").first
        return item.map { root.selection.includes(String($0)) } ?? true
    }

    /// Two walks of the same folder that each take the other's leavings.
    private func splits(_ one: FolderRoot, _ other: FolderRoot) -> Bool {
        guard one.path == other.path else { return false }
        return switch (one.selection, other.selection) {
        case (.ending(let taken), .notEnding(let left)), (.notEnding(let left), .ending(let taken)): taken == left
        default: false
        }
    }

    func testTheSymbolCacheIsSizedByItsOwnToolAndWalkedByNobody() async throws {
        let driver = Walked()
        let known = await survey(driver, symbols: Symbols(size: 39)).measure(.symbolCache)
        XCTAssertEqual(known.bytes, 39)
        XCTAssertEqual(known.completeness, .complete)
        let unknown = await survey(driver).measure(.symbolCache)
        XCTAssertTrue(unknown.isLowerBound, "a tool that does not answer is not an empty cache")

        _ = await survey(driver).measure(.otherFolders)
        let calls = await driver.calls
        XCTAssertEqual(calls.count, 1, "only root can read the cache's folder, so no walk tries")
        let folder = "/System/Volumes/Data/System/Library/Caches/com.apple.coresymbolicationd"
        XCTAssertTrue(try XCTUnwrap(calls.first).skipping.contains(folder), "as root it would count twice")
    }

    func testFinderShowsTheFirstFolderThatExists() async {
        let found = await survey(Walked(firstFound: "/usr/local")).measure(.commandLineTools)
        XCTAssertEqual(found.path, "/usr/local", "a Mac without Homebrew has no /opt to show")
    }

    func testAssetFoldersReadLikeNames() {
        let names = [
            "com_apple_MobileAsset_iOSSimulatorRuntime": "iOS", "com_apple_MobileAsset_appleTVOSSimulatorRuntime": "tvOS",
            "com_apple_MobileAsset_xrOSSimulatorRuntime": "visionOS", "com_apple_MobileAsset_MetalToolchain": "Metal Toolchain",
            "com_apple_MobileAsset_UAF_Siri_Understanding": "Siri Understanding", "Xcode.app": "Xcode",
            "com.example.tool": "com.example.tool"
        ]
        for (folder, name) in names { XCTAssertEqual(SpaceSurvey.displayName(folder, in: .macOSDownloads), name) }
        XCTAssertEqual(SpaceSurvey.displayName("uuidtext", in: .logs), "System logs")
        XCTAssertEqual(SpaceSurvey.displayName("diagnostics", in: .otherHome), "diagnostics", "a person's own folder keeps its name")
    }

    func testFoldersOfOneFeatureAreOneItem() async {
        let driver = Walked(children: [
            "com_apple_MobileAsset_UAF_FM_GenerativeModels": 5, "com_apple_MobileAsset_UAF_FM_Visual": 4,
            "com_apple_MobileAsset_MetalToolchain": 6
        ])
        let size = await survey(driver).measure(.macOSDownloads)
        XCTAssertEqual(size.largest, [SpaceItem(name: "Apple Intelligence", bytes: 9), SpaceItem(name: "Metal Toolchain", bytes: 6)])
    }

    // MARK: - Volumes

    func testVolumesAreGroupedByWhoTheyBelongTo() async throws {
        let volumes = Listed(container: .success(container([
            RawAPFSVolume(device: "disk3s2", name: "Preboot", roles: ["Preboot"], bytesInUse: 10_000),
            RawAPFSVolume(device: "disk3s3", name: "Recovery", roles: ["Recovery"], bytesInUse: 1_000),
            RawAPFSVolume(device: "disk3s6", name: "VM", roles: ["VM"], bytesInUse: 2_000),
            RawAPFSVolume(device: "disk3s7", name: "Projects", roles: [], bytesInUse: 500),
            RawAPFSVolume(device: "disk3s8", name: "Beta", roles: ["System"], bytesInUse: 12_000),
            RawAPFSVolume(device: "disk3s9", name: "Beta - Data", roles: ["Data"], bytesInUse: 30_000)
        ])))
        let measured = await survey(volumes: volumes).measureVolumes()
        let sizes = try XCTUnwrap(measured)

        XCTAssertEqual(sizes.map(\.area), [.macOS, .swap, .otherVolumes])
        XCTAssertEqual(sizes.map(\.bytes), [24_000, 2_000, 42_500], "the running macOS's data is what the folders take apart")
        XCTAssertEqual(sizes.first?.largest.map(\.name), ["System", "Preboot", "Recovery"], "macOS's own volumes go by role")
        XCTAssertEqual(sizes.last?.largest.map(\.name), ["Beta - Data", "Beta", "Projects"], "a second macOS is the person's to remove")
        XCTAssertTrue(sizes.allSatisfy { !$0.isLowerBound && $0.path == nil })
    }

    func testAContainerWithoutOtherVolumesNamesNone() async throws {
        let measured = await survey(volumes: Listed(container: .success(container([])))).measureVolumes()
        XCTAssertEqual(try XCTUnwrap(measured).map(\.area), [.macOS])
    }

    func testAFailedReadIsUnknownRatherThanEmpty() async {
        let volumes = await survey().measureVolumes()
        XCTAssertNil(volumes)
        let unlisted = await survey().snapshotCount()
        XCTAssertNil(unlisted)
        let none = await survey(volumes: Listed(snapshots: .success(0))).snapshotCount()
        XCTAssertEqual(none, 0)
    }
}

private struct Symbols: SymbolCacheReading {
    let size: Int64?
    func bytes() async -> Int64? { size }
}

private struct Listed: APFSVolumeReading {
    var container: Result<RawStartupContainer, APFSReadError> = .failure(.unavailable("Fixture"))
    var snapshots: Result<Int, APFSReadError> = .failure(.unavailable("Fixture"))

    func startupContainer() async -> Result<RawStartupContainer, APFSReadError> { container }
    func dataSnapshotCount() async -> Result<Int, APFSReadError> { snapshots }
}

private actor Walked: FolderSizing {
    struct Call { let roots: [FolderRoot]; let skipping: Set<String> }
    private(set) var calls: [Call] = []
    private let firstFound: String?
    private let children: [String: Int64]

    init(firstFound: String? = nil, children: [String: Int64] = [:]) {
        self.firstFound = firstFound
        self.children = children
    }

    func size(of roots: [FolderRoot], skipping: Set<String>, deadline: ContinuousClock.Instant) async -> RawFolderSize {
        calls.append(Call(roots: roots, skipping: skipping))
        return RawFolderSize(bytes: 1, children: children, unreadable: 0, files: 1, ending: .complete, firstFound: firstFound)
    }
}
