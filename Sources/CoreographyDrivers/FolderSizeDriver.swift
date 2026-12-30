import Foundation

/// The space a folder tree takes on disk, and how much of it was seen.
public struct RawFolderSize: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        /// Every item was read.
        case complete
        /// The walk stopped at its deadline; the bytes are a lower bound.
        case timedOut
        /// The walk was cancelled; the bytes are a lower bound.
        case cancelled
    }

    /// Allocated bytes of every file seen, each hard-linked file once.
    public let bytes: Int64
    /// Allocated bytes per first-level child, by name ("Xcode.app" -> bytes).
    public let children: [String: Int64]
    /// Items macOS would not let the walk read; they count as nothing.
    public let unreadable: Int
    public let files: Int
    public let ending: Ending
    /// The first requested root that exists, as it was requested.
    public let firstFound: String?

    public init(
        bytes: Int64, children: [String: Int64], unreadable: Int, files: Int, ending: Ending, firstFound: String? = nil
    ) {
        self.bytes = bytes
        self.children = children
        self.unreadable = unreadable
        self.files = files
        self.ending = ending
        self.firstFound = firstFound
    }
}

/// A folder to walk and how its bytes are itemised.
public struct FolderRoot: Equatable, Sendable {
    public enum Breakdown: Equatable, Sendable {
        /// One item per first-level child ("Xcode.app", "Caches").
        case byChild
        /// The whole root is one item, named after it ("Photos Library.photoslibrary").
        case whole
        /// The bytes count, but no item is named: the children's names say
        /// nothing ("f8", "zz" under /private/var/folders).
        case unnamed
    }

    /// Which first-level children the walk enters. The two halves split one
    /// folder between two walks without counting anything twice.
    public enum Selection: Equatable, Sendable {
        case all
        case ending(String)
        case notEnding(String)

        func includes(_ name: String) -> Bool {
            switch self {
            case .all: true
            case .ending(let suffix): name.hasSuffix(suffix)
            case .notEnding(let suffix): !name.hasSuffix(suffix)
            }
        }
    }

    public let path: String
    public let breakdown: Breakdown
    public let selection: Selection

    public init(_ path: String, breakdown: Breakdown = .byChild, selection: Selection = .all) {
        self.path = path
        self.breakdown = breakdown
        self.selection = selection
    }
}

public protocol FolderSizing: Sendable {
    /// Walks each root, never crossing into another volume or into a
    /// skipped path. A root that is missing or a link to another disk counts
    /// as empty; roots that resolve to the same folder are walked once.
    func size(of roots: [FolderRoot], skipping: Set<String>, deadline: ContinuousClock.Instant) async -> RawFolderSize
}

/// Sums allocated sizes with a file enumerator on its own queue, so a walk
/// of hundreds of thousands of files never holds a cooperative thread.
///
/// ```text
/// /Applications/Xcode.app/Contents/...   -> children["Xcode.app"]
/// ~/Library/Caches/...                   -> children["Caches"]
/// ```
public actor FolderSizeDriver: FolderSizing {
    private let samplingExecutor = DriverSamplingExecutor(label: "CoreographyDrivers.folder-size")
    /// Deadline and cancellation are checked every this many items, not every file.
    private static let checkInterval = 512

    public init() {}

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        samplingExecutor.asUnownedSerialExecutor()
    }

    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isVolumeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey, .linkCountKey
    ]

    public func size(of roots: [FolderRoot], skipping: Set<String>, deadline: ContinuousClock.Instant) async -> RawFolderSize {
        var walk = Walk()
        let roots = roots.filter { !Self.leadsToAnotherDisk($0.path) }
        // The enumerator reports resolved paths (/private/var for /var), so
        // roots and skipped paths are compared in that form.
        let skipped = Set(skipping.map(Self.resolved))
        var walked: Set<String> = []
        for root in roots {
            guard walk.ending == .complete else { break }
            let path = Self.resolved(root.path)
            guard walked.insert(path).inserted else { continue }
            walk.add(root, at: path, skipping: skipped, deadline: deadline)
        }
        return RawFolderSize(
            bytes: walk.bytes, children: walk.children, unreadable: walk.unreadable, files: walk.files, ending: walk.ending,
            firstFound: roots.first { FileManager.default.fileExists(atPath: $0.path) }?.path
        )
    }

    /// realpath(3), not `resolvingSymlinksInPath`, which strips /private again.
    private static func resolved(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    /// People move big folders to another disk and leave a link behind, at the
    /// root or above it. What it leads to takes no space here, and reading it
    /// can make macOS ask.
    private static func leadsToAnotherDisk(_ root: String) -> Bool {
        // The startup disk's two volumes form one tree, so a link between them stays on it.
        let startup = Set(["/", "/System/Volumes/Data"].compactMap(volume))
        var path = root
        while path.count > 1 {
            var link = stat()
            if lstat(path, &link) == 0, link.st_mode & S_IFMT == S_IFLNK, let target = volume(of: path),
               target != link.st_dev, !startup.isSuperset(of: [target, link.st_dev]) { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    private static func volume(of path: String) -> dev_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_dev : nil
    }

    private struct Walk {
        var bytes: Int64 = 0
        var children: [String: Int64] = [:]
        var unreadable = 0
        var files = 0
        var ending = RawFolderSize.Ending.complete
        /// Device and inode of files with more than one link, so each counts once.
        private var linked: Set<[UInt64]> = []

        /// - Parameter resolved: the root's path as the enumerator spells it.
        mutating func add(_ root: FolderRoot, at resolved: String, skipping: Set<String>, deadline: ContinuousClock.Instant) {
            let rootURL = URL(fileURLWithPath: resolved, isDirectory: true)
            guard FileManager.default.fileExists(atPath: rootURL.path) else { return }
            let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
            var denied = 0
            guard let items = FileManager.default.enumerator(
                at: rootURL, includingPropertiesForKeys: FolderSizeDriver.keys, options: [],
                errorHandler: { _, _ in
                    denied += 1
                    return true
                }
            ) else {
                unreadable += 1
                return
            }

            var seen = 0
            while let url = items.nextObject() as? URL {
                seen += 1
                if seen % FolderSizeDriver.checkInterval == 0 {
                    if Task.isCancelled { ending = .cancelled; break }
                    if ContinuousClock.now >= deadline { ending = .timedOut; break }
                }

                let path = url.path
                let isLeftOut = items.level == 1 && !root.selection.includes(url.lastPathComponent)
                if isLeftOut || skipping.contains(path) {
                    items.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: Set(FolderSizeDriver.keys)) else {
                    unreadable += 1
                    continue
                }
                // A mounted volume inside the tree is someone else's space.
                if values.isVolume == true {
                    items.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true else { continue }
                if let links = values.linkCount, links > 1, !firstLink(path) { continue }

                let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
                bytes += size
                files += 1
                switch root.breakdown {
                case .unnamed: break
                case .whole: children[rootURL.lastPathComponent, default: 0] += size
                case .byChild:
                    guard path.hasPrefix(prefix) else { continue }
                    let child = path.dropFirst(prefix.count).prefix { $0 != "/" }
                    children[String(child), default: 0] += size
                }
            }
            unreadable += denied
        }

        /// True the first time a hard-linked file is met.
        private mutating func firstLink(_ path: String) -> Bool {
            var info = stat()
            guard lstat(path, &info) == 0 else { return true }
            return linked.insert([UInt64(info.st_dev), UInt64(info.st_ino)]).inserted
        }
    }
}
