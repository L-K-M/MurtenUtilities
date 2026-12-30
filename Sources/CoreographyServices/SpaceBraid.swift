import Foundation
import CoreographyKit

public typealias CapturedSpaceArea = SpaceArea
public typealias CapturedSpaceAccess = SpaceAccess
public typealias CapturedSpaceSize = SpaceAreaSize

/// One strand of the startup volume's used space.
public struct SpaceStrand: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case area(CapturedSpaceArea)
        /// Used space outside the home and Applications folders: macOS
        /// itself, swap, other users and every folder not walked. It is a
        /// rope of its own (`SpaceBraid.init(restOf:…)`).
        case rest
        /// Local snapshots. macOS reports no size for them, so what they
        /// hold stays in `unidentified`.
        case snapshots(Int)
        /// What the areas inside the rest leave over.
        case unidentified
    }

    public var id: Kind { kind }
    public let kind: Kind
    /// Nil for a remainder when the areas add up to more than there is, and
    /// for snapshots, whose size macOS does not report.
    public let bytes: Int64?
    /// Share of the used space, 0...1.
    public let share: Double?
    /// The area's walk saw only part of it, so the bytes are "at least".
    public let isLowerBound: Bool
    /// The rest is "at most": some area is a lower bound or unmeasured.
    public let isUpperBound: Bool
    public let size: CapturedSpaceSize?
}

/// The startup volume's used space braided from its areas (plan: the
/// Disk lane's capacity, taken apart). Areas add up because each file is
/// walked once, so the rest is what the walk did not see.
///
/// ```text
/// used = Applications + Library + ... + rest        free stays outside
/// rest = used - sum(measured areas)                 nil if negative
/// rest = macOS + swap + downloads + ... + unidentified
/// ```
///
/// Used is every byte files occupy, purgeable ones included: a walk meets
/// those like any other file. Finder counts them as free, so the volume's
/// "free" and this "used" overlap by exactly the purgeable part.
public struct SpaceBraid: Equatable, Sendable {
    public let volume: CapturedVolume
    /// The space the strands take apart.
    public let usedBytes: Int64
    /// Measured areas largest first, then the remainder.
    public let strands: [SpaceStrand]
    /// Areas macOS must allow first, not measured yet.
    public let unmeasured: [CapturedSpaceArea]
    /// The area being walked now.
    public let measuring: CapturedSpaceArea?
    /// Areas macOS refused to let the walk read at all, as when the person
    /// declined its prompt; they explain nothing rather than zero bytes.
    public let refused: [CapturedSpaceArea]
    /// The bytes the drawn rope stands for, and how many of them its strands cover.
    private let ropeBytes: Int64
    private let coveredBytes: Int64

    /// Each strand's stretch of the rope, 0...1, in strand order; free space
    /// follows the last. Strands are scaled to the filled part, so the rope
    /// ends where the volume's free space, purgeable included, begins.
    public var spans: [Range<Double>] {
        let sum = strands.reduce(0.0) { $0 + Double($1.bytes ?? 0) }
        guard ropeBytes > 0, sum > 0 else { return strands.map { _ in 0..<0 } }
        let scale = min(Double(coveredBytes) / sum, 1) / Double(ropeBytes)
        var start = 0.0
        return strands.map { strand in
            let width = Double(strand.bytes ?? 0) * scale
            defer { start += width }
            return start..<(start + width)
        }
    }

    /// False when the measured areas add up to more than the used space:
    /// APFS clones and files shared between apps count once per copy.
    public var reconciles: Bool { strands.last?.bytes != nil }

    /// The whole volume: the home and Applications folders, then the rest.
    public init(volume: CapturedVolume, sizes: [CapturedSpaceArea: CapturedSpaceSize],
                unmeasured: [CapturedSpaceArea], measuring: CapturedSpaceArea?) {
        let occupied = volume.totalBytes - volume.availableBytes + (volume.purgeableBytes ?? 0)
        let used = min(max(occupied, 0), volume.totalBytes)
        let own = SpaceSurvey.order.compactMap { sizes[$0] }
        let walked = measuring.flatMap { SpaceSurvey.order.contains($0) ? $0 : nil }

        self.volume = volume
        self.unmeasured = unmeasured
        self.measuring = measuring
        usedBytes = used
        refused = own.filter { $0.bytes == 0 && $0.isLowerBound }.map(\.area)
        ropeBytes = volume.totalBytes
        coveredBytes = max(volume.totalBytes - volume.availableBytes, 0)
        // A refused area measures nothing, so its contents sit in the rest too.
        strands = Self.strands(of: used, areas: own, remainder: .rest,
                               isUpperBound: !unmeasured.isEmpty || walked != nil || own.contains(where: \.isLowerBound))
    }

    /// The rest of a volume, taken apart in turn.
    ///
    /// - Parameters:
    ///   - snapshots: how many local snapshots there are; nil when unknown.
    ///   - isComplete: every area inside the rest has been measured.
    public init(restOf whole: SpaceBraid, sizes: [CapturedSpaceArea: CapturedSpaceSize], snapshots: Int?, isComplete: Bool) {
        let rest = whole.strands.last { $0.kind == .rest }
        let own = (SpaceSurvey.volumeOrder + SpaceSurvey.restOrder).compactMap { sizes[$0] }

        volume = whole.volume
        unmeasured = whole.unmeasured
        measuring = whole.measuring
        refused = whole.refused
        usedBytes = rest?.bytes ?? 0
        var strands = Self.strands(
            of: rest?.bytes, areas: own, remainder: .unidentified,
            isUpperBound: rest?.isUpperBound ?? true || !isComplete || own.contains(where: \.isLowerBound)
        )
        if let snapshots, snapshots > 0 {
            strands.insert(SpaceStrand(kind: .snapshots(snapshots), bytes: nil, share: nil,
                                       isLowerBound: false, isUpperBound: false, size: nil), at: strands.count - 1)
        }
        self.strands = strands
        // All of this rope is used space. It stands for what was found, so it
        // also holds when the areas overran and the remainder is unknown.
        ropeBytes = strands.reduce(0) { $0 + ($1.bytes ?? 0) }
        coveredBytes = ropeBytes
    }

    /// Areas largest first, then what they leave of `total`; empty areas are not strands.
    private static func strands(
        of total: Int64?, areas: [CapturedSpaceSize], remainder: SpaceStrand.Kind, isUpperBound: Bool
    ) -> [SpaceStrand] {
        let share = { (bytes: Int64) -> Double? in total.flatMap { $0 > 0 ? Double(bytes) / Double($0) : nil } }
        let measured = areas
            .filter { $0.bytes > 0 }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.area.rawValue < $1.area.rawValue }
        let left = total.map { $0 - measured.reduce(0) { $0 + $1.bytes } }.flatMap { $0 >= 0 ? $0 : nil }
        return measured.map {
            SpaceStrand(kind: .area($0.area), bytes: $0.bytes, share: share($0.bytes),
                        isLowerBound: $0.isLowerBound, isUpperBound: false, size: $0)
        } + [SpaceStrand(kind: remainder, bytes: left, share: left.flatMap(share),
                         isLowerBound: false, isUpperBound: isUpperBound, size: nil)]
    }
}
