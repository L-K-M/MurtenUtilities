import Foundation
import XCTest
@testable import CoreographyDrivers

final class APFSDecoderTests: XCTestCase {
    func testAMountSourceNamesItsContainerAndVolume() {
        XCTAssertEqual(APFSDecoder.device(mountSource: "/dev/disk3s5"), .init(container: "disk3", volume: "disk3s5"))
        XCTAssertEqual(APFSDecoder.device(mountSource: "/dev/disk3s1s1"), .init(container: "disk3", volume: "disk3s1"),
                       "macOS starts from a sealed snapshot of its System volume")
        for source in ["/dev/disk3", "map auto_home", "//someone@server/share", ""] {
            XCTAssertNil(APFSDecoder.device(mountSource: source), source)
        }
    }

    func testVolumesComeFromTheRequestedContainerOnly() throws {
        let list = try plist(["Containers": [
            ["ContainerReference": "disk1", "Volumes": [
                ["DeviceIdentifier": "disk1s1", "Name": "Elsewhere", "Roles": [], "CapacityInUse": 7]
            ]],
            ["ContainerReference": "disk3", "Volumes": [
                ["DeviceIdentifier": "disk3s1", "Name": "Macintosh HD", "Roles": ["System"], "CapacityInUse": 100],
                ["DeviceIdentifier": "disk3s9", "CapacityInUse": 20]
            ]]
        ]])
        XCTAssertEqual(APFSDecoder.volumes(list, in: "disk3"), [
            RawAPFSVolume(device: "disk3s1", name: "Macintosh HD", roles: ["System"], bytesInUse: 100),
            RawAPFSVolume(device: "disk3s9", name: "disk3s9", roles: [], bytesInUse: 20)
        ])
        XCTAssertNil(APFSDecoder.volumes(list, in: "disk5"), "another disk's list says nothing about this one")
    }

    func testAVolumeWithoutASizeMakesTheListUnreadableRatherThanTooSmall() throws {
        let list = try plist(["Containers": [
            ["ContainerReference": "disk3", "Volumes": [["DeviceIdentifier": "disk3s1", "Roles": ["System"]]]]
        ]])
        XCTAssertNil(APFSDecoder.volumes(list, in: "disk3"))
        XCTAssertNil(APFSDecoder.volumes(Data("cut short".utf8), in: "disk3"))
    }

    func testSnapshotsAreCounted() throws {
        XCTAssertEqual(APFSDecoder.snapshotCount(try plist(["Snapshots": []])), 0)
        XCTAssertEqual(APFSDecoder.snapshotCount(try plist(["Snapshots": [
            ["SnapshotName": "com.apple.TimeMachine.2026-12-30-000000.local", "SnapshotXID": 1], ["SnapshotXID": 2]
        ]])), 2)
        XCTAssertNil(APFSDecoder.snapshotCount(Data()), "an unreadable list is not an empty one")
    }

    private func plist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
    }
}
