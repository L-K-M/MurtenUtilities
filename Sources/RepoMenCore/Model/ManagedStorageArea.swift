import Foundation

/// Storage whose owner must decide what to remove. Never a CleanableItem: these
/// measurements cannot enter reclaim totals, checkboxes or watch automation.
package struct ManagedStorageArea: Identifiable, Sendable {
    package enum State: Equatable, Sendable {
        case unmeasured
        case missing
        case measured(Int64)
        case partial(Int64, String)
        case failed(String)
    }

    /// Who can tell how big the area is.
    package enum Sizing: Sendable {
        /// Walking the folder at `path`.
        case folder
        /// `symbolscache`: only root can read the folder.
        case symbolCacheTool
    }

    package let id: String
    package let title: String
    package let path: String
    package let instructions: String
    /// The owning tool's own page; nil when it has none.
    package let documentationURL: URL?
    package let applicationBundleIDs: [String]
    package var command: String? = nil
    package var sizing: Sizing = .folder
    package var state: State = .unmeasured
}
