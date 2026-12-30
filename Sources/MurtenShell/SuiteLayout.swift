import Foundation

/// Window dimensions shared by the home scene and its hosted module panes.
enum SuiteLayout {
    // NavigationSplitView needs a 720-point content height. The default
    // window also leaves room for its 52-point title bar and toolbar.
    static let defaultWindowSize = CGSize(width: 1040, height: 772)
    static let minimumContentSize = CGSize(width: 880, height: 720)
}
