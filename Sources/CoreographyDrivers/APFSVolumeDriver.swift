import Foundation

/// One volume in an APFS container, as `diskutil` lists it.
public struct RawAPFSVolume: Equatable, Sendable {
    /// "disk3s5".
    public let device: String
    public let name: String
    /// Apple's role names ("System", "Data", "Preboot", "Recovery", "Update",
    /// "VM"); empty for a volume a person added.
    public let roles: [String]
    public let bytesInUse: Int64

    public init(device: String, name: String, roles: [String], bytesInUse: Int64) {
        self.device = device
        self.name = name
        self.roles = roles
        self.bytesInUse = bytesInUse
    }
}

/// The volumes that share the startup disk's space. A container can hold a
/// second macOS with its own System and Data volumes, so the running one's
/// are named by device, not by role.
public struct RawStartupContainer: Equatable, Sendable {
    public let systemDevice: String
    public let dataDevice: String
    public let volumes: [RawAPFSVolume]

    public init(systemDevice: String, dataDevice: String, volumes: [RawAPFSVolume]) {
        self.systemDevice = systemDevice
        self.dataDevice = dataDevice
        self.volumes = volumes
    }
}

public enum APFSReadError: Error, Equatable, Sendable {
    case unsupportedPlatform
    case unavailable(String)
}

public protocol APFSVolumeReading: Sendable {
    func startupContainer() async -> Result<RawStartupContainer, APFSReadError>
    /// Snapshots on the startup disk's data volume, whichever app made them.
    func dataSnapshotCount() async -> Result<Int, APFSReadError>
}

/// Asks `diskutil` for the startup disk's volumes and snapshots, with fixed
/// arguments and as the current user; neither read needs a password or a
/// privacy grant. Volume sizes come from APFS itself: walking Preboot's files
/// counts its clones again and reports more than twice its size.
public struct APFSVolumeDriver: APFSVolumeReading {
    private static let diskutil = URL(fileURLWithPath: "/usr/sbin/diskutil")
    private static let systemMount = "/"
    private static let dataMount = "/System/Volumes/Data"
    /// The reads take well under a second; a disk that hangs must not hold the survey.
    private static let timeout: Duration = .seconds(10)
    /// One container's list is about 5 KB. A list cut short does not parse.
    private static let keepBytes = 1024 * 1024
    private let runner = BoundedCommandRunner()

    public init() {}

    public func startupContainer() async -> Result<RawStartupContainer, APFSReadError> {
        guard let system = Self.device(mountedAt: Self.systemMount), let data = Self.device(mountedAt: Self.dataMount) else {
            return .failure(.unavailable("The startup disk's volumes could not be identified"))
        }
        return await read(["apfs", "list", "-plist", system.container]).flatMap { plist in
            guard let volumes = APFSDecoder.volumes(plist, in: system.container) else {
                return .failure(.unavailable("The startup disk's volumes could not be read"))
            }
            return .success(RawStartupContainer(systemDevice: system.volume, dataDevice: data.volume, volumes: volumes))
        }
    }

    public func dataSnapshotCount() async -> Result<Int, APFSReadError> {
        guard let data = Self.device(mountedAt: Self.dataMount) else {
            return .failure(.unavailable("The startup disk's data volume could not be identified"))
        }
        return await read(["apfs", "listSnapshots", "-plist", data.volume]).flatMap { plist in
            guard let count = APFSDecoder.snapshotCount(plist) else {
                return .failure(.unavailable("The startup disk's snapshots could not be read"))
            }
            return .success(count)
        }
    }

    private func read(_ arguments: [String]) async -> Result<Data, APFSReadError> {
        #if os(macOS)
        guard let output = try? await runner.run(
            Self.diskutil, arguments: arguments, timeout: Self.timeout, keepBytes: Self.keepBytes
        ) else { return .failure(.unavailable("diskutil could not start")) }
        guard !output.timedOut else { return .failure(.unavailable("diskutil took too long")) }
        guard output.exitStatus == 0, !output.truncated else {
            return .failure(.unavailable("diskutil could not read the startup disk"))
        }
        return .success(output.data)
        #else
        return .failure(.unsupportedPlatform)
        #endif
    }

    private static func device(mountedAt path: String) -> APFSDecoder.Device? {
        #if os(macOS)
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let source = withUnsafeBytes(of: &info.f_mntfromname) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return APFSDecoder.device(mountSource: source)
        #else
        return nil
        #endif
    }
}

/// Reads `diskutil`'s property lists and device names.
enum APFSDecoder {
    struct Device: Equatable {
        /// "disk3".
        let container: String
        /// "disk3s1".
        let volume: String
    }

    /// Splits a mount source into its container and volume. macOS starts
    /// from a sealed snapshot of the System volume, which adds a second
    /// slice: "/dev/disk3s1s1" is volume "disk3s1" in container "disk3".
    static func device(mountSource: String) -> Device? {
        guard let match = mountSource.wholeMatch(of: /\/dev\/((disk[0-9]+)s[0-9]+)(?:s[0-9]+)?/) else { return nil }
        return Device(container: String(match.2), volume: String(match.1))
    }

    /// The container's volumes; nil when the list is damaged or is not about it.
    static func volumes(_ plist: Data, in container: String) -> [RawAPFSVolume]? {
        guard let list = try? PropertyListDecoder().decode(ContainerList.self, from: plist),
              let match = list.containers.first(where: { $0.reference == container }) else { return nil }
        return match.volumes.map {
            RawAPFSVolume(device: $0.device, name: $0.name ?? $0.device, roles: $0.roles ?? [], bytesInUse: max($0.bytesInUse, 0))
        }
    }

    static func snapshotCount(_ plist: Data) -> Int? {
        (try? PropertyListDecoder().decode(SnapshotList.self, from: plist))?.snapshots.count
    }

    private struct ContainerList: Decodable {
        struct Container: Decodable {
            let reference: String
            let volumes: [Volume]

            enum CodingKeys: String, CodingKey {
                case reference = "ContainerReference"
                case volumes = "Volumes"
            }
        }

        struct Volume: Decodable {
            let device: String
            let name: String?
            let roles: [String]?
            let bytesInUse: Int64

            enum CodingKeys: String, CodingKey {
                case device = "DeviceIdentifier"
                case name = "Name"
                case roles = "Roles"
                case bytesInUse = "CapacityInUse"
            }
        }

        let containers: [Container]

        enum CodingKeys: String, CodingKey { case containers = "Containers" }
    }

    private struct SnapshotList: Decodable {
        struct Snapshot: Decodable {}
        let snapshots: [Snapshot]

        enum CodingKeys: String, CodingKey { case snapshots = "Snapshots" }
    }
}
