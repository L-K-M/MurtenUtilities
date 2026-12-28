import Foundation

/// The file a running program was started from.
enum ProgramFile: Equatable, Sendable {
    /// `path` has no links, the way macOS records a permission for a program.
    case found(path: String)
    /// Deleted or replaced, often by an update, while the program keeps
    /// running. macOS can't tell its path any more. `launchPath` is how it was
    /// started, which can be a link or a relative path, and is nil for another
    /// user's program. `name` is the kernel's, cut to 15 bytes.
    case missing(launchPath: String?, name: String)

    /// A program without its file has only its launch path, or just its name.
    var path: String {
        switch self {
        case .found(let path): return path
        case .missing(let launchPath, let name): return launchPath ?? name
        }
    }

    /// Whether the file that is gone can have been the one at `clientPath`.
    func canHaveBeen(at clientPath: String) -> Bool {
        guard case .missing(_, let name) = self else { return false }
        // The launch path may be a link that leads to the next version by now,
        // so the name decides, by its beginning because it can be cut, even
        // within a character. One program too many is safe here, one too few
        // isn't.
        let fileName = Self.comparable(URL(fileURLWithPath: clientPath).lastPathComponent)
        return fileName.starts(with: Self.comparable(name).prefix { $0 != "\u{FFFD}" })
    }

    /// Spelled the way the file system compares names. As scalars, because a
    /// cut can separate a letter from its accent.
    private static func comparable(_ name: String) -> String.UnicodeScalarView {
        name.folding(options: .caseInsensitive, locale: nil).decomposedStringWithCanonicalMapping.unicodeScalars
    }

    /// Leaves a relative path alone: its folder isn't known here.
    static func withoutLinks(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}
