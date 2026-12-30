import Foundation

/// Reads `symbolscache status`, the only way to size macOS's symbol cache
/// without root:
///
/// ```text
/// Target Status
///     used entries:      7979
///     bytes total:       36.35 GB
/// ```
/// Its units are powers of 1024, so this is 39.03 GB as Finder counts.
package enum SymbolCacheStatus {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    package static func bytes(in status: String) -> Int64? {
        guard let match = status.firstMatch(of: #/bytes total:\s+([0-9]+(?:\.[0-9]+)?) ([KMGT]?B)/#),
              let amount = Double(match.1), let power = units.firstIndex(of: String(match.2)) else { return nil }
        return Int64(amount * pow(1024, Double(power)))
    }
}
