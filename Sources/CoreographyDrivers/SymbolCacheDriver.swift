import Foundation

public protocol SymbolCacheReading: Sendable {
    /// What macOS's symbol cache takes on disk; nil when that could not be read.
    func bytes() async -> Int64?
}

/// Asks `symbolscache` how big macOS's symbol cache is. Only root can read the
/// cache's folder, and on a developer's Mac it can outgrow everything else in
/// System Data; its own tool tells anyone its size, without a password.
public struct SymbolCacheDriver: SymbolCacheReading {
    private static let tool = URL(fileURLWithPath: "/usr/bin/symbolscache")
    /// It answers within milliseconds; a service that hangs must not hold the survey.
    private static let timeout: Duration = .seconds(10)
    /// The status is six short lines.
    private static let keepBytes = 16 * 1024
    private let runner = BoundedCommandRunner()

    public init() {}

    public func bytes() async -> Int64? {
        #if os(macOS)
        guard let output = try? await runner.run(
            Self.tool, arguments: ["status"], timeout: Self.timeout, keepBytes: Self.keepBytes
        ), !output.timedOut, !output.truncated, output.exitStatus == 0 else { return nil }
        return SymbolCacheDecoder.bytes(String(decoding: output.data, as: UTF8.self))
        #else
        return nil
        #endif
    }
}

/// Reads `symbolscache status`:
///
/// ```text
/// Target Status
///     used entries:      7979
///     bytes total:       36.35 GB
/// ```
/// Its units are powers of 1024, so this is 39.03 GB as Finder counts.
enum SymbolCacheDecoder {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    static func bytes(_ status: String) -> Int64? {
        guard let match = status.firstMatch(of: /bytes total:\s+([0-9]+(?:\.[0-9]+)?) ([KMGT]?B)/),
              let amount = Double(match.1), let power = units.firstIndex(of: String(match.2)) else { return nil }
        return Int64(amount * pow(1024, Double(power)))
    }
}
