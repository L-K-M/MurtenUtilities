import AppKit
import SwiftUI

/// Scrolls a page down, and sideways once its column is narrower than the
/// page can get.
///
/// ```text
/// roomy:  [sidebar][ the page fills its column ]
/// tight:  [sidebar][ the page is cu|t off here, but scrolls ][inspector]
/// ```
///
/// A page that only scrolled down would pass its smallest width on to its
/// column, and columns that need more room than the window has end the app
/// (see `Layout.sidebar` in DashboardView.swift).
struct PageScroll<Page: View>: View {
    @ViewBuilder let page: Page
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            PageLayout(scrollerWidth: scrollerWidth) {
                Color.clear.containerRelativeFrame([.horizontal, .vertical])
                page
            }
        }
        .defaultScrollAnchor(.topLeading)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            scrollerStyle = NSScroller.preferredScrollerStyle
        }
    }

    /// Scroll bars that always show, as with a mouse attached, take their
    /// width from the page.
    private var scrollerWidth: CGFloat {
        scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}

/// Offers the page its column's width and takes the width it settles for.
/// The first view is a ruler: it is as large as the column.
private struct PageLayout: Layout {
    let scrollerWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let ruler = subviews.first, let page = subviews.last else { return .zero }
        let column = ruler.sizeThatFits(.unspecified)
        let width = max(column.width - scrollerWidth, 0)
        let needed = page.sizeThatFits(ProposedViewSize(width: width, height: nil))
        // Never smaller than what shows: a scroll view centres a page that is.
        return CGSize(width: max(width, needed.width), height: max(column.height, needed.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .unspecified)
        subviews.last?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
