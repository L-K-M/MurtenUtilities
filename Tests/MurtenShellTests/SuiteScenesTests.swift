import AppKit
import SwiftUI
import XCTest
import Observation
import os
import MurtenCore
@testable import MurtenShell

@MainActor
final class SuiteScenesTests: XCTestCase {
    func testDefaultWindowFitsSplitViewContent() {
        // Measure the split view's extra title-bar inset from the former
        // 668-point content height, then include 52 points of window chrome.
        let referenceSize = CGSize(width: SuiteLayout.defaultWindowSize.width, height: 668)
        let required = measuredSize(of: splitView, proposed: referenceSize)
        XCTAssertLessThanOrEqual(required.height + 52, SuiteLayout.defaultWindowSize.height)
    }

    func testMinimumContentSizeFitsSplitViewContent() {
        let referenceSize = CGSize(width: SuiteLayout.minimumContentSize.width, height: 600)
        let required = measuredSize(of: splitView, proposed: referenceSize)
        XCTAssertLessThanOrEqual(required.height, SuiteLayout.minimumContentSize.height)
    }

    private var splitView: some View {
        NavigationSplitView {
            Text("Sidebar")
        } detail: {
            Text("Detail")
        }
    }

    private func measuredSize(of view: some View, proposed size: CGSize) -> CGSize {
        let host = NSHostingView(rootView: view)
        // A SwiftUI window owns its bounds; only the content minimum may
        // resize the window during layout.
        host.sizingOptions = .minSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        host.layoutSubtreeIfNeeded()
        return host.frame.size
    }

    func testMenuInsertionWritebackDoesNotInvalidateUnchangedSettings() {
        for mode in [SuiteSettings.ResidentMode.off, .on] {
            var settings = SuiteSettings()
            settings.residentMode = mode
            let harness = Harness(settings: settings)
            let binding = SuiteScenes(model: harness.model).residentBinding
            let invalidations = OSAllocatedUnfairLock(initialState: 0)

            withObservationTracking {
                _ = harness.model.settings
            } onChange: {
                invalidations.withLock { $0 += 1 }
            }

            // MenuBarExtra writes its current insertion state back at startup.
            binding.wrappedValue = mode == .on

            XCTAssertEqual(invalidations.withLock { $0 }, 0, "Unchanged \(mode) must not rebuild the scene")
            XCTAssertEqual(harness.model.settings, settings)
        }
    }

    func testMenuInsertionChangesPersistResidentMode() {
        var settings = SuiteSettings()
        settings.residentMode = .on
        let harness = Harness(settings: settings)
        let binding = SuiteScenes(model: harness.model).residentBinding

        binding.wrappedValue = false
        XCTAssertEqual(harness.model.settings.residentMode, .off)
        XCTAssertEqual(harness.settings.stored.residentMode, .off)

        binding.wrappedValue = true
        XCTAssertEqual(harness.model.settings.residentMode, .on)
        XCTAssertEqual(harness.settings.stored.residentMode, .on)
    }
}
