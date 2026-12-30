import Foundation
import CoreographyDrivers

/// A place where the startup volume's space goes.
public enum SpaceArea: String, CaseIterable, Codable, Sendable {
    case applications, desktop, documents, downloads, movies, music, pictures, library, appData, cloud, otherHome

    // Outside the home and Applications folders: what "macOS and the rest" is made of.
    case macOS, swap, otherVolumes
    case symbolCache, simulators, macOSDownloads, temporary, logs, sharedLibrary, sharedFolder, commandLineTools, otherFolders

    /// macOS asks the person before an app reads these: Desktop, Documents
    /// and Downloads once each; other apps' containers, cloud drives,
    /// Photos, Contacts and Calendars as other apps' data; what Music, TV,
    /// GarageBand, Logic and iMovie keep as Apple Music. They are only
    /// measured when the person asks.
    public var asksMacOS: Bool {
        switch self {
        case .desktop, .documents, .downloads, .appData, .cloud: true
        case .applications, .movies, .music, .pictures, .library, .otherHome: false
        case .macOS, .swap, .otherVolumes, .symbolCache, .simulators, .macOSDownloads, .temporary, .logs, .sharedLibrary,
             .sharedFolder, .commandLineTools, .otherFolders: false
        }
    }
}

/// Whether a survey may walk folders that make macOS ask the person.
public enum SpaceAccess: String, Codable, Sendable {
    /// Only folders that never raise a prompt.
    case withoutPrompts
    /// Every area; macOS asks once for each protected one.
    case askingMacOS
}

public struct SpaceItem: Equatable, Codable, Sendable {
    public let name: String
    public let bytes: Int64
}

/// One area's measured size.
public struct SpaceAreaSize: Equatable, Codable, Sendable {
    public enum Completeness: Equatable, Codable, Sendable {
        case complete
        /// macOS would not let some items be read (Mail, Photos without Full Disk Access).
        case unreadable(Int)
        /// The walk ran out of time.
        case timedOut
    }

    public let area: SpaceArea
    public let bytes: Int64
    /// The biggest first-level items, largest first.
    public let largest: [SpaceItem]
    public let completeness: Completeness
    /// Where Finder should reveal the area; nil for a volume, which has no folder of its own to show.
    public let path: String?

    /// The bytes are a lower bound.
    public var isLowerBound: Bool { completeness != .complete }
}

/// Measures the areas of the person's home and the Applications folder, and
/// on request what the rest of the startup disk is made of.
///
/// ```text
/// /Applications, ~/Applications         applications
/// ~/Desktop ~/Documents ~/Downloads     asks macOS
/// ~/Movies ~/Music ~/Pictures           as named, minus app data
/// ~/Library                             minus app data and cloud drives
/// ~/Library/Containers, Group Containers,  appData (asks macOS)
///   Contacts, Calendars, media libraries
/// ~/Library/Mobile Documents, CloudStorage cloud (asks macOS)
/// everything else in ~                  otherHome
/// ```
///
/// The rest, each byte again in one place only. Volumes are sized by APFS, the
/// symbol cache by the tool that owns it; the folders all live on the data volume:
///
/// ```text
/// System, Preboot, Recovery, Update     macOS
/// VM                                    swap
/// volumes a person added                otherVolumes
/// Caches/com.apple.coresymbolicationd   symbolCache
/// AssetsV2/*SimulatorRuntime,           simulators
///   /Library/Developer/CoreSimulator
/// the rest of AssetsV2                  macOSDownloads
/// /private/var/folders, tmp             temporary
/// the rest of /private/var              logs
/// /Library                              sharedLibrary
/// /Users/Shared                         sharedFolder
/// /opt, /usr/local                      commandLineTools
/// anything else at the top level        otherFolders
/// ```
/// None of these makes macOS ask the person. Other accounts' homes and what
/// only root can read are not walked.
public struct SpaceSurvey: Sendable {
    /// One area may walk this long; a bigger one is reported as "at least".
    public static let areaTimeLimit = Duration.seconds(90)
    private static let largestShown = 3

    private static let symbolCache = "/System/Library/Caches/com.apple.coresymbolicationd"
    private static let assets = "/System/Library/AssetsV2"
    private static let simulatorSuffix = "SimulatorRuntime"
    private static let simulatorSupport = "/Library/Developer/CoreSimulator"
    private static let photosSuffix = ".photoslibrary"
    private static let iMovieSuffix = ".imovielibrary"
    private static let dataVolume = "/System/Volumes/Data"
    /// The log's two stores (log(1)) and the memory saved for deep sleep (pmset's hibernatefile).
    private static let logNames = ["diagnostics": "System logs", "uuidtext": "System logs", "sleepimage": "Sleep image"]

    private let driver: any FolderSizing
    private let volumes: any APFSVolumeReading
    private let symbols: any SymbolCacheReading
    private let home: String
    /// The person's own temporary and cache folders, below /private/var/folders.
    private let userTemporary: [String]

    public init() {
        self.init(driver: FolderSizeDriver(), volumes: APFSVolumeDriver(), symbols: SymbolCacheDriver(),
                  home: Self.realHome(), userTemporary: Self.realTemporaryFolders())
    }

    init(driver: any FolderSizing, volumes: any APFSVolumeReading, symbols: any SymbolCacheReading, home: String,
         userTemporary: [String]) {
        self.driver = driver
        self.volumes = volumes
        self.symbols = symbols
        self.home = home
        self.userTemporary = userTemporary
    }

    /// Areas in the order a survey walks them: quick, prompt-free ones first.
    public static let order: [SpaceArea] = [
        .applications, .movies, .music, .pictures, .otherHome, .library, .desktop, .documents, .downloads, .appData, .cloud
    ]

    /// Volumes in the startup disk's container, in the order they are listed.
    public static let volumeOrder: [SpaceArea] = [.macOS, .swap, .otherVolumes]
    /// Folders outside the home and Applications folders, quick ones first.
    public static let restOrder: [SpaceArea] = [
        .symbolCache, .simulators, .macOSDownloads, .logs, .sharedFolder, .otherFolders, .temporary, .sharedLibrary,
        .commandLineTools
    ]

    /// The space other volumes take from the startup disk; nil when it could
    /// not be read. The data volume is left out: its folders are the other areas.
    public func measureVolumes() async -> [SpaceAreaSize]? {
        guard case .success(let container) = await volumes.startupContainer() else { return nil }

        let others = container.volumes.filter { $0.device != container.dataDevice }
        let areas = Dictionary(grouping: others) { Self.area(of: $0, systemDevice: container.systemDevice) }
        return Self.volumeOrder.compactMap { area in
            guard let members = areas[area] else { return nil }
            let items = members.map { SpaceItem(name: Self.itemName($0, in: area), bytes: $0.bytesInUse) }
            return SpaceAreaSize(area: area, bytes: members.reduce(0) { $0 + $1.bytesInUse }, largest: Self.largest(items),
                                 completeness: .complete, path: nil)
        }
    }

    /// Local snapshots on the startup disk, from Time Machine and other apps;
    /// nil when they could not be listed. macOS reports no size for them.
    public func snapshotCount() async -> Int? {
        try? await volumes.dataSnapshotCount().get()
    }

    /// Measures one area, by walking its folders unless only root can read
    /// them. Volumes come from `measureVolumes`.
    public func measure(_ area: SpaceArea) async -> SpaceAreaSize {
        guard area != .symbolCache else {
            let bytes = await symbols.bytes()
            return SpaceAreaSize(area: area, bytes: bytes ?? 0, largest: [], completeness: bytes == nil ? .unreadable(1) : .complete,
                                 path: nil)
        }

        let paths = roots(area)
        let deadline = ContinuousClock.now + Self.areaTimeLimit
        let raw = await driver.size(of: paths, skipping: skipped(area), deadline: deadline)
        let completeness: SpaceAreaSize.Completeness = switch raw.ending {
        case .timedOut, .cancelled: .timedOut
        case .complete: raw.unreadable > 0 ? .unreadable(raw.unreadable) : .complete
        }
        // Hidden items still count, but naming ".localized" tells the person nothing.
        let named = raw.children.filter { !$0.key.hasPrefix(".") }.map { (Self.displayName($0.key, in: area), $0.value) }
        let items = Dictionary(named, uniquingKeysWith: +).map { SpaceItem(name: $0.key, bytes: $0.value) }
        return SpaceAreaSize(area: area, bytes: raw.bytes, largest: Self.largest(items), completeness: completeness,
                             path: raw.firstFound ?? paths.first?.path)
    }

    /// The few items worth naming: largest first, never an empty one.
    private static func largest(_ items: [SpaceItem]) -> [SpaceItem] {
        Array(items.filter { $0.bytes > 0 }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
            .prefix(largestShown))
    }

    private static func area(of volume: RawAPFSVolume, systemDevice: String) -> SpaceArea {
        if volume.device == systemDevice { return .macOS }
        if volume.roles.contains("VM") { return .swap }
        // A second macOS brings its own System and Data volumes, which are the
        // person's to keep or remove, unlike the ones every Mac shares.
        let shared: Set = ["Preboot", "Recovery", "Update"]
        return shared.isDisjoint(with: volume.roles) ? .otherVolumes : .macOS
    }

    /// macOS's own volumes go by role: the System volume is called "Macintosh HD".
    private static func itemName(_ volume: RawAPFSVolume, in area: SpaceArea) -> String {
        area == .otherVolumes ? volume.name : volume.roles.first ?? volume.name
    }

    private func roots(_ area: SpaceArea) -> [FolderRoot] {
        let library = home + "/Library"
        return switch area {
        case .applications: [FolderRoot("/Applications"), FolderRoot(home + "/Applications")]
        case .desktop: [FolderRoot(home + "/Desktop")]
        case .documents: [FolderRoot(home + "/Documents")]
        case .downloads: [FolderRoot(home + "/Downloads")]
        case .movies: [FolderRoot(home + "/Movies", selection: .notEnding(Self.iMovieSuffix))]
        case .music: [FolderRoot(home + "/Music")]
        case .pictures: [FolderRoot(home + "/Pictures", selection: .notEnding(Self.photosSuffix))]
        case .library: [FolderRoot(library)]
        case .appData:
            [FolderRoot(library + "/Containers"), FolderRoot(library + "/Group Containers"),
             FolderRoot(home + "/Pictures", selection: .ending(Self.photosSuffix)),
             FolderRoot(home + "/Movies", selection: .ending(Self.iMovieSuffix))]
                + privateStores.map { FolderRoot($0, breakdown: .whole) }
        case .cloud: [FolderRoot(library + "/Mobile Documents"), FolderRoot(library + "/CloudStorage")]
        case .otherHome: [FolderRoot(home)]
        case .macOS, .swap, .otherVolumes, .symbolCache: []
        case .simulators: [FolderRoot(Self.assets, selection: .ending(Self.simulatorSuffix)), FolderRoot(Self.simulatorSupport)]
        case .macOSDownloads: [FolderRoot(Self.assets, selection: .notEnding(Self.simulatorSuffix))]
        case .temporary:
            userTemporary.map { FolderRoot($0) }
                + [FolderRoot("/private/tmp"), FolderRoot("/private/var/tmp"), FolderRoot("/private/var/folders", breakdown: .unnamed)]
        case .logs: [FolderRoot("/private/var/db"), FolderRoot("/private/var/vm"), FolderRoot("/private/var")]
        case .sharedLibrary: [FolderRoot("/Library")]
        case .sharedFolder: [FolderRoot("/Users/Shared")]
        case .commandLineTools: [FolderRoot("/opt"), FolderRoot("/usr/local")]
        case .otherFolders: [FolderRoot(Self.dataVolume)]
        }
    }

    /// Folders whose reading raises a Contacts, Calendars, Photos or Apple
    /// Music prompt; they belong to app data, behind the person's Measure.
    /// macOS 27's sandbox rules name them. It also asks for every Photos
    /// library in Pictures and every iMovie library in Movies, whatever they
    /// are called, so those two folders are split by suffix instead.
    private var privateStores: [String] {
        ["/Library/Application Support/AddressBook", "/Library/Calendars", "/Library/Photos", "/Pictures/Photo Booth Library",
         "/Music/Music", "/Music/iTunes", "/Music/GarageBand", "/Music/Logic", "/Movies/TV",
         "/Library/Caches/com.apple.Music", "/Library/Caches/com.apple.TV"].map { home + $0 }
    }

    /// Paths an area's walk must not enter: other areas, so nothing counts twice.
    private func skipped(_ area: SpaceArea) -> Set<String> {
        switch area {
        case .library:
            Set((roots(.appData) + roots(.cloud)).map(\.path))
        case .pictures, .music, .movies:
            Set(privateStores)
        case .otherHome:
            Set([SpaceArea.desktop, .documents, .downloads, .movies, .music, .pictures, .library].flatMap(roots).map(\.path))
                .union([home + "/Applications"])
        case .temporary:
            // Counted by name first, then left out of the folder around them.
            Set(userTemporary)
        case .logs:
            ["/private/var/db", "/private/var/vm", "/private/var/folders", "/private/var/tmp"]
        case .sharedLibrary:
            [Self.simulatorSupport]
        case .otherFolders:
            Set(coveredOnDataVolume.map { Self.dataVolume + $0 })
        default:
            []
        }
    }

    /// Everything on the data volume another area walks or that must not be
    /// walked at all: homes, whose folders make macOS ask, and /Volumes, which
    /// leads to other disks.
    private var coveredOnDataVolume: [String] {
        ["/Users", home, "/Applications", "/Library", "/private/var", "/private/tmp", "/opt", "/usr/local", Self.assets,
         Self.symbolCache, "/Volumes"]
    }

    /// "Xcode.app" reads as "Xcode" and "Photos Library.photoslibrary" as
    /// "Photos Library", as Finder shows them. macOS's downloads carry their
    /// asset type: "com_apple_MobileAsset_MetalToolchain" is "Metal Toolchain".
    static func displayName(_ name: String, in area: SpaceArea) -> String {
        if area == .logs, let known = logNames[name] { return known }
        for suffix in [".app", photosSuffix, iMovieSuffix] where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }

        let assetPrefix = "com_apple_MobileAsset_"
        guard name.hasPrefix(assetPrefix) else { return name }
        let asset = String(name.dropFirst(assetPrefix.count))
        // "FM" is foundation models: several folders, one feature to the person.
        if asset.hasPrefix("UAF_FM_") { return "Apple Intelligence" }
        if asset.hasSuffix(simulatorSuffix) {
            let platform = String(asset.dropLast(simulatorSuffix.count))
            return ["appleTVOS": "tvOS", "xrOS": "visionOS"][platform] ?? platform
        }
        return asset.replacing(/^UAF_/, with: "").replacing("_", with: " ")
            .replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }
    }

    /// The person's real home, never a container.
    private static func realHome() -> String {
        getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    }

    /// macOS's temporary and cache folders for this person, e.g.
    /// "/var/folders/f8/…/T" and "/var/folders/f8/…/C".
    private static func realTemporaryFolders() -> [String] {
        #if os(macOS)
        [_CS_DARWIN_USER_TEMP_DIR, _CS_DARWIN_USER_CACHE_DIR].compactMap { name in
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = confstr(name, &buffer, buffer.count)
            guard length > 1, length <= buffer.count else { return nil }
            let path = String(decoding: buffer.prefix(length - 1).map(UInt8.init(bitPattern:)), as: UTF8.self)
            return path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        #else
        []
        #endif
    }
}
