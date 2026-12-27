import Foundation

/// Which running programs macOS can't identify any more.
///
/// macOS decides about files and drives per program, and finds the program
/// through the file it runs from. An update that deletes that file leaves a
/// running program without an identity until it restarts. macOS has then been
/// seen to refuse files to the program and to everything the same app started,
/// although the permission was on.
public struct FileAccessReport: Equatable, Sendable {
    public var checkedAt: Date
    /// The programs whose file macOS finds.
    public var identifiedCount: Int
    /// The programs whose lookup failed without saying that the file is gone.
    public var uncheckedCount: Int
    /// Sorted by name.
    public var programs: [UnidentifiedProgram]

    /// - Parameter appName: the name of the app with a process identifier, or
    ///   nil when that process is no app.
    public init(processes: [RunningProcess], checkedAt: Date, appName: (Int32) -> String?) {
        self.checkedAt = checkedAt
        identifiedCount = processes.count { $0.file == .found }
        uncheckedCount = processes.count { $0.file == .unknown }

        let parents = Dictionary(processes.map { ($0.id, $0.parentID) }, uniquingKeysWith: { first, _ in first })
        programs = processes.filter { $0.file == .missing }.map { process in
            let ownName = appName(process.id)
            return UnidentifiedProgram(
                id: process.id,
                name: ownName ?? Self.fileName(of: process.launchPath) ?? process.shortName,
                launchPath: process.launchPath,
                startedAt: process.startedAt,
                startedBy: ownName == nil ? Self.nearestApp(above: process.id, parents: parents, appName: appName) : nil
            )
        }
        .sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
    }

    private static func fileName(of path: String?) -> String? {
        guard let name = path?.split(separator: "/").last else { return nil }
        return String(name)
    }

    private static func nearestApp(above id: Int32, parents: [Int32: Int32], appName: (Int32) -> String?) -> String? {
        // The list isn't read at one instant, so reused identifiers could form a loop.
        var visited: Set<Int32> = [id]
        var current = parents[id]
        while let candidate = current, candidate > 1, visited.insert(candidate).inserted {
            if let name = appName(candidate) { return name }
            current = parents[candidate]
        }
        return nil
    }
}
