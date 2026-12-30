import AppKit
import SwiftUI
import XCTest
@testable import CoreographyModule

@MainActor
final class PageScrollTests: XCTestCase {
    private static let smallestPage: CGFloat = 300
    /// Bars that always show, as with a mouse attached, may take this much.
    private static let widestScroller: CGFloat = 20

    func testAPageFillsItsColumnWithoutScrollingSideways() throws {
        let shown = try show(pageHeight: 1_000, column: CGSize(width: 700, height: 400))
        XCTAssertGreaterThanOrEqual(shown.page.width, 700 - Self.widestScroller)
        XCTAssertLessThanOrEqual(shown.page.width, shown.visible.width, "nothing is left to scroll to")
        XCTAssertEqual(shown.page.origin, .zero)
    }

    func testAPageKeepsItsSmallestWidthInATighterColumn() throws {
        let shown = try show(pageHeight: 1_000, column: CGSize(width: 200, height: 400))
        XCTAssertEqual(shown.page.width, Self.smallestPage)
        XCTAssertLessThan(shown.visible.width, shown.page.width, "the rest is reached by scrolling")
        XCTAssertEqual(shown.page.origin, .zero, "it starts at its beginning")
    }

    func testAShortPageStaysAtTheTop() throws {
        let shown = try show(pageHeight: 50, column: CGSize(width: 700, height: 400))
        XCTAssertEqual(shown.page.origin, .zero)
    }

    /// A column that asked for the page's smallest width would end the app in
    /// a window without room for it.
    func testTheColumnMayGetTighterThanThePage() {
        let column = NSHostingController(rootView: PageScroll { Color.clear.frame(minWidth: Self.smallestPage) })
        XCTAssertLessThan(column.sizeThatFits(in: CGSize(width: 1, height: 1)).width, Self.smallestPage)
    }

    /// Lays a page out in a column of that size: where it is, and how much of it shows.
    private func show(pageHeight: CGFloat, column: CGSize) throws -> (page: CGRect, visible: CGSize) {
        var frame: CGRect?
        let hosting = NSHostingView(rootView: PageScroll {
            Color.clear
                .frame(minWidth: Self.smallestPage, maxWidth: .infinity)
                .frame(height: pageHeight)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: column), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        // Only a window on screen lays out a scroll view; nobody has to see it.
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }

        RunLoop.main.run(until: Date() + 0.3)
        let scroll = try XCTUnwrap(scrollView(in: hosting))
        return (try XCTUnwrap(frame), scroll.contentView.bounds.size)
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }
}
