import AppKit
import Foundation
import XCTest
import MurtenCore
import RepoMenCore
@testable import CoreographyDrivers
@testable import CoreographyKit
@testable import CoreographyServices
@testable import CoreographyModule

final class SpaceLensTests: XCTestCase {
    private static let rest: [SpaceStrand.Kind] = [.rest, .snapshots(2), .unidentified]
        + (SpaceSurvey.volumeOrder + SpaceSurvey.restOrder).map(SpaceStrand.Kind.area)

    private func strand(
        _ kind: SpaceStrand.Kind, bytes: Int64? = 10_000_000_000, atLeast: Bool = false, atMost: Bool = false
    ) -> SpaceStrand {
        SpaceStrand(kind: kind, bytes: bytes, share: nil, isLowerBound: atLeast, isUpperBound: atMost, size: nil)
    }

    private func volume(purgeable: Int64?) -> VolumeCapacity {
        VolumeCapacity(RawVolume(
            path: "/", name: "Macintosh HD", kind: .internal, isStartup: true,
            capacity: RawVolumeCapacity(totalBytes: 500_000_000_000, availableBytes: 200_000_000_000, purgeableBytes: purgeable ?? 0)
        ))
    }

    /// The lens names Developer Cleanup's places by id. Whether that tool still has them is checked here.
    func testTheCleanupLinksLeadToPlacesDeveloperCleanupHas() throws {
        let allowlist = RouteAllowlist(modules: [RepoMenRoutes.moduleID], actions: [RepoMenRoutes.moduleID: RepoMenRoutes.actions])
        for route in [CleanupRoutes.managedCleanup, CleanupRoutes.snapshots] { XCTAssertEqual(try allowlist.validate(route), route) }
        XCTAssertEqual(CleanupRoutes.managedCleanup.action, RepoMenRoutes.managedCleanupAction)
        XCTAssertEqual(CleanupRoutes.snapshots.action, RepoMenRoutes.snapshotsAction)
    }

    func testOnlyWhatDeveloperCleanupListsLinksToIt() {
        for kind in Self.rest {
            let expected: ModuleRoute? = switch kind {
            case .area(.simulators), .area(.symbolCache): CleanupRoutes.managedCleanup
            case .snapshots: CleanupRoutes.snapshots
            default: nil
            }
            XCTAssertEqual(CleanupRoutes.route(for: strand(kind)), expected, "\(kind)")
        }
        XCTAssertNil(CleanupRoutes.route(for: strand(.area(.simulators), bytes: 5_200_000)),
                     "Xcode keeps a few megabytes without any runtime, and Developer Cleanup lists nothing for them")
    }

    func testEveryPartOfTheRestSaysWhatItIs() {
        for kind in Self.rest {
            XCTAssertNotNil(SpaceText.explanation(kind), "\(kind)")
            let symbol = SpaceText.symbol(kind)
            XCTAssertNotNil(symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }, "\(kind): \(symbol ?? "none")")
        }
        XCTAssertEqual(Set(Self.rest.map(SpaceText.name)).count, Self.rest.count, "no two rows share a name")
        for area in SpaceSurvey.order {
            XCTAssertNil(SpaceText.symbol(.area(area)), "a folder people know keeps Finder's icon")
        }
    }

    func testSizesSayWhatIsNotKnown() {
        let exact = SpaceText.size(strand(.area(.macOS)))
        XCTAssertEqual(SpaceText.size(strand(.area(.logs), atLeast: true)), "≥ \(exact)")
        XCTAssertEqual(SpaceText.size(strand(.unidentified, atMost: true)), "≤ \(exact)")
        XCTAssertEqual(SpaceText.size(strand(.unidentified, bytes: nil)), "–")
        XCTAssertEqual(SpaceText.size(strand(.snapshots(1), bytes: nil)), "size unknown")
        XCTAssertEqual(SpaceText.name(.snapshots(1)), "1 local snapshot")
        XCTAssertEqual(SpaceText.name(.snapshots(2)), "2 local snapshots")
    }

    func testPurgeableSpaceIsMentionedOnlyWhenTheFiguresWouldNotAddUp() {
        XCTAssertNotNil(SpaceText.purgeable(volume(purgeable: 45_000_000_000)))
        XCTAssertNil(SpaceText.purgeable(volume(purgeable: 200_000_000)))
        XCTAssertNil(SpaceText.purgeable(volume(purgeable: nil)))
    }

    func testTheRestsTitleRepeatsItsRowAndLeavesOutAnUnknownSize() {
        let braid = SpaceBraid(volume: volume(purgeable: nil), sizes: [:], unmeasured: [.documents], measuring: nil)
        XCTAssertEqual(SpaceText.restTitle(braid), "\(SpaceText.name(.rest)): \(SpaceText.size(braid.strands[0]))")
        XCTAssertTrue(SpaceText.restTitle(braid).contains("≤"))

        let library = SpaceAreaSize(area: .library, bytes: 400_000_000_000, largest: [], completeness: .complete, path: nil)
        let over = SpaceBraid(volume: volume(purgeable: nil), sizes: [.library: library], unmeasured: [], measuring: nil)
        XCTAssertEqual(SpaceText.restTitle(over), SpaceText.name(.rest))
    }
}
