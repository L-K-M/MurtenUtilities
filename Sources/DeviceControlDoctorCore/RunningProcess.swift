import Foundation

/// What the kernel reports about one running process.
public struct RunningProcess: Equatable, Sendable {
    /// Whether macOS still finds the file the process runs from.
    public enum ProgramFile: Equatable, Sendable {
        case found
        /// Deleted or replaced while the process kept running.
        case missing
        /// The lookup failed for another reason, which proves nothing.
        case unknown
    }

    public var id: Int32
    public var parentID: Int32
    /// The kernel's name for it, cut to 16 characters.
    public var shortName: String
    public var file: ProgramFile
    /// The path it was started with. Read for a missing file only.
    public var launchPath: String?
    /// Read for a missing file only.
    public var startedAt: Date?

    public init(id: Int32, parentID: Int32, shortName: String, file: ProgramFile,
                launchPath: String? = nil, startedAt: Date? = nil) {
        self.id = id
        self.parentID = parentID
        self.shortName = shortName
        self.file = file
        self.launchPath = launchPath
        self.startedAt = startedAt
    }
}
