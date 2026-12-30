import AppKit
import SwiftUI
import XCTest
import MurtenCore
import MurtenModuleKit
@testable import MurtenShell
import CoreographyCore
import CoreographyDrivers
@testable import CoreographyKit
@testable import CoreographyServices
@testable import CoreographyModule

@MainActor
final class CoreographyProviderTests: XCTestCase {
    /// A fresh module store per test, removed afterwards.
    private func makeDefaults() throws -> UserDefaults {
        let suite = "CoreographyProviderTests.\(UUID())"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func makeProvider(observer: any SystemObserving = QuietSystem()) throws -> CoreographyProvider {
        let context = ModuleContext(moduleID: "coreography", defaults: try makeDefaults(), requestRecheck: {}, open: { _ in })
        return CoreographyProvider(context: context, observer: observer)
    }

    func testRegistersTheWatcherAndRuleForItsModule() throws {
        let provider = try makeProvider()
        let watch = try XCTUnwrap(provider.watch)
        XCTAssertEqual(provider.moduleID, "coreography")
        XCTAssertEqual(watch.moduleID, "coreography")
        XCTAssertGreaterThanOrEqual(watch.watcher.cadence.interval, WatchCadence.minimumInterval)
        XCTAssertFalse(watch.watcher.cadence.resources.contains(.network), "every read is local")
        XCTAssertTrue(watch.rule is CoreographyRule)
    }

    func testTheWatcherReadsOnlyThroughTheInjectedObserver() async throws {
        let provider = try makeProvider(observer: QuietSystem())
        let watch = try XCTUnwrap(provider.watch)
        let observation = await watch.watcher.observe()
        XCTAssertEqual(observation.moduleID, "coreography")
        XCTAssertTrue(observation.failures.isEmpty)
        XCTAssertTrue(observation.completedScopes.isSuperset(of: [CoreographyWatch.memoryScope, CoreographyWatch.thermalScope,
                                                                   CoreographyWatch.startupVolumeScope]))
    }

    func testEveryRouteTheRuleBuildsIsAllowedByTheProvider() throws {
        let provider = try makeProvider()
        let allowlist = RouteAllowlist(modules: ["coreography"], actions: ["coreography": provider.routeActions])
        let routes = [
            CoreographyWatch.route(CoreographyWatch.Action.process, context: [CoreographyWatch.nameContextKey: "Xcode"]),
            CoreographyWatch.route(CoreographyWatch.Action.memory),
            CoreographyWatch.route(CoreographyWatch.Action.thermal),
            CoreographyWatch.route(CoreographyWatch.Action.storage),
            ModuleRoute(moduleID: "coreography")
        ]
        for route in routes { XCTAssertEqual(try allowlist.validate(route), route) }
        XCTAssertThrowsError(try allowlist.validate(ModuleRoute(moduleID: "coreography", action: "process",
                                                                context: ["pid": "1"])), "only a name narrows the table")
        XCTAssertThrowsError(try allowlist.validate(ModuleRoute(moduleID: "coreography", action: "kill")))
    }

    func testAskingForSurfacesDoesNotStartTheSession() throws {
        let provider = try makeProvider()
        XCTAssertNotNil(provider.makeMenuSection())
        XCTAssertNotNil(provider.makeSettings())
        XCTAssertNil(provider.interruptionWarning)
        XCTAssertFalse(provider.hasSession, "the shell asks for these only to learn whether they exist")
    }

    // MARK: - Layout

    /// The suite's window opens at 1040 x 772 and shrinks to 880 x 720 of
    /// content. A pane that needs more than the window has sends macOS 27
    /// into an endless layout loop, and AppKit ends the app.
    func testNoSectionNeedsMoreThanTheSuitesSmallestWindow() throws {
        try assertEverySectionFits(NSSize(width: 880, height: 720), inspectorShown: false)
    }

    func testNoSectionNeedsMoreThanThatBesideTheInspector() throws {
        try assertEverySectionFits(NSSize(width: 880, height: 720), inspectorShown: true)
    }

    func testEverySectionLaysOutInTheSuitesDefaultWindow() throws {
        try assertEverySectionLaysOut(contentSize: CGSize(width: 1040, height: 720), inspectorShown: false)
    }

    func testEverySectionLaysOutInTheSuitesMinimumWindow() throws {
        try assertEverySectionLaysOut(contentSize: SuiteLayout.minimumContentSize, inspectorShown: true)
        XCTAssertGreaterThanOrEqual(SuiteLayout.minimumContentSize.height, 720,
                                    "A smaller split-view content area can abort AppKit layout")
    }

    private func assertEverySectionFits(_ smallest: NSSize, inspectorShown: Bool) throws {
        let model = try fixtureModel()
        model.inspectorShown = inspectorShown
        let hosting = NSHostingController(rootView: DashboardView(
            model: model, hud: HUDController(model: model, preferences: try makeDefaults())))
        let window = NSWindow(contentViewController: hosting)
        window.isReleasedWhenClosed = false
        // Roomy enough that a pane asking for too much is measured instead of looping.
        window.setContentSize(NSSize(width: 1800, height: 1000))
        // Only a window on screen lays out the split views; nobody has to see it.
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }

        RunLoop.main.run(until: Date() + 0.5)
        let columns = sideColumns(in: hosting.view)
        XCTAssertEqual(columns.count, inspectorShown ? 2 : 1)
        for column in columns {
            XCTAssertEqual(column.viewController.view.frame.width, column.maximumThickness, "nobody can drag it any wider")
        }

        for section in DashboardSection.allCases {
            model.navigate(to: section)
            RunLoop.main.run(until: Date() + 0.15)
            let needed = hosting.sizeThatFits(in: NSSize(width: 1, height: 1))
            XCTAssertGreaterThan(needed.width, 1, "\(section.title) was laid out")
            XCTAssertLessThanOrEqual(needed.width, smallest.width, section.title)
            XCTAssertLessThanOrEqual(needed.height, smallest.height, section.title)
        }
    }

    /// Measure the real dashboard in a titled window with the suite's toolbar.
    /// `sizeThatFits` in an oversized window does not exercise the title-bar
    /// constraint pass that crashed when System Monitor opened. A bare
    /// NSHostingController expands 720-point content to its 784-point minimum;
    /// changing sections must not grow it beyond that bounded minimum.
    private func assertEverySectionLaysOut(contentSize: CGSize, inspectorShown: Bool) throws {
        let model = try fixtureModel()
        model.inspectorShown = inspectorShown
        let hosting = NSHostingController(rootView: DashboardView(
            model: model, hud: HUDController(model: model, preferences: try makeDefaults()))
            .navigationTitle("System Monitor")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("All Tools", systemImage: "square.grid.2x2") {}
                }
            })
        hosting.sizingOptions = []
        hosting.view.frame = NSRect(origin: .zero, size: contentSize)
        let window = NSWindow(contentRect: hosting.view.frame, styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting.view
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }

        var measuredSize: CGSize?
        for section in DashboardSection.allCases {
            model.navigate(to: section)
            RunLoop.main.run(until: Date() + 0.15)
            hosting.view.layoutSubtreeIfNeeded()
            let size = hosting.view.frame.size
            XCTAssertLessThanOrEqual(size.width, contentSize.width, "\(section.title) must not widen the window")
            XCTAssertLessThanOrEqual(size.height, 784, "\(section.title) must stay within the pane minimum")
            if let measuredSize {
                XCTAssertEqual(size, measuredSize, "\(section.title) must not grow the window again")
            }
            measuredSize = size
        }
    }

    /// The open columns beside the page: the sidebar and the inspector.
    private func sideColumns(in view: NSView) -> [NSSplitViewItem] {
        let columns = ((view as? NSSplitView)?.delegate as? NSSplitViewController)?.splitViewItems ?? []
        return columns.filter { !$0.isCollapsed && ($0.behavior == .sidebar || $0.behavior == .inspector) }
            + view.subviews.flatMap { sideColumns(in: $0) }
    }

    // MARK: - Navigation

    private func fixtureModel() throws -> DashboardModel {
        DashboardModel(monitor: try SystemMonitor(driver: StillHost()), interval: .seconds(60), preferences: try makeDefaults())
    }

    func testAProcessRouteFiltersTheTableAndSelectsNothing() throws {
        let model = try fixtureModel()
        model.detailPane = .sensors
        CoreographyNavigation.apply(
            CoreographyWatch.route(CoreographyWatch.Action.process, context: [CoreographyWatch.nameContextKey: "Xcode"]), to: model)
        XCTAssertEqual(model.section, .processes)
        XCTAssertEqual(model.detailPane, .processes)
        XCTAssertEqual(model.processSort, .cpu)
        XCTAssertEqual(model.processFilter, "Xcode")
        XCTAssertNil(model.selectedProcessRow, "a suggestion never selects a process to act on")
    }

    func testOtherRoutesOnlyChangeTheView() throws {
        let model = try fixtureModel()
        CoreographyNavigation.apply(CoreographyWatch.route(CoreographyWatch.Action.memory), to: model)
        XCTAssertEqual(model.section, .memory)
        XCTAssertEqual(model.processSort, .memory)
        CoreographyNavigation.apply(CoreographyWatch.route(CoreographyWatch.Action.storage), to: model)
        XCTAssertEqual(model.section, .storage)
        XCTAssertEqual(model.processSort, .diskWrite)
        CoreographyNavigation.apply(CoreographyWatch.route(CoreographyWatch.Action.thermal), to: model)
        XCTAssertEqual(model.section, .power)
        XCTAssertEqual(model.detailPane, .sensors)

        model.processFilter = "mine"
        CoreographyNavigation.apply(ModuleRoute(moduleID: "coreography"), to: model)
        CoreographyNavigation.apply(ModuleRoute(moduleID: "dockvac", action: "process", context: ["name": "x"]), to: model)
        XCTAssertEqual(model.processFilter, "mine", "a bare or foreign route leaves the pane as it was")
        XCTAssertEqual(model.section, .power)
    }
}

/// A Mac with nothing to report.
private struct QuietSystem: SystemObserving {
    func processCPUTimes() async -> Result<[ProcessCPUTime], ObservationFailure> { .success([]) }
    func memoryPressure() async -> Result<ObservedMemoryPressure, ObservationFailure> { .success(.normal) }
    func thermalPressure() async -> Result<ObservedThermalPressure, ObservationFailure> { .success(.nominal) }
    func startupVolume() async -> Result<VolumeSpace, ObservationFailure> {
        .success(VolumeSpace(totalBytes: 1_000_000_000_000, availableBytes: 600_000_000_000))
    }
}

/// A host that is never sampled in these tests.
private actor StillHost: HostSampleReading {
    func read() async -> RawHostSnapshot {
        RawHostSnapshot(
            clockID: UUID(), monotonicNanoseconds: 0, wallTime: Date(timeIntervalSince1970: 1_700_000_000),
            inventory: HostInventory(operatingSystem: "Fixture", architecture: "fixture", logicalCPUCount: 1, physicalMemoryBytes: 1 << 20),
            cpu: .failure(.unsupportedPlatform), memory: .failure(.unsupportedPlatform),
            swap: .failure(.unsupportedPlatform), memoryPressure: .failure(.unsupportedPlatform),
            thermalPressure: .failure(.unsupportedPlatform)
        )
    }
}
