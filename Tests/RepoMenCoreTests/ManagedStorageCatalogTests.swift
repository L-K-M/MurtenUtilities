import XCTest
@testable import RepoMenCore

final class ManagedStorageCatalogTests: XCTestCase {
    private var root: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        root = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ManagedStorage-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
                   ?? root.path)
    }

    override func tearDownWithError() throws {
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try? fileManager.removeItem(at: root)
    }

    private func areas() -> [ManagedStorageArea] {
        ManagedStorageCatalog.areas(home: root,
            systemApplicationSupport: root.appendingPathComponent("SystemSupport"),
            systemAssets: root.appendingPathComponent("Assets"),
            simulatorSupport: root.appendingPathComponent("CoreSimulator"),
            symbolCache: root.appendingPathComponent("Symbols"))
    }

    func testCatalogSeparatesAndroidDevicesAndSDKsFromArqCacheAndLogs() {
        let paths = Set(areas().map(\.path))
        for path in ["Library/Android/sdk", ".android/avd", ".cache/uv",
                     "SystemSupport/ArqAgent/cache.noindex", "SystemSupport/ArqAgent/logs"] {
            XCTAssertTrue(paths.contains(root.appendingPathComponent(path).path), path)
        }
        XCTAssertEqual(Set(areas().map(\.id)).count, areas().count)
        XCTAssertTrue(areas().allSatisfy { $0.state == .unmeasured })
        XCTAssertTrue(areas().allSatisfy { $0.documentationURL?.scheme == "https" })
    }

    func testListsOnlyInstalledSimulatorRuntimesAndPutsThemFirst() throws {
        XCTAssertFalse(areas().contains { $0.title.localizedCaseInsensitiveContains("simulator") },
                       "a Mac without Xcode sees no simulator card")

        for asset in ["iOSSimulatorRuntime/1.asset", "appleTVOSSimulatorRuntime/2.asset", "xrOSSimulatorRuntime",
                      "MetalToolchain/3.asset"] {
            try fileManager.createDirectory(at: root.appendingPathComponent("Assets/com_apple_MobileAsset_\(asset)"),
                                            withIntermediateDirectories: true)
        }
        XCTAssertEqual(areas().prefix(3).map(\.title), ["tvOS simulator runtimes", "iOS simulator runtimes", "Android SDK packages"],
                       "a deleted runtime leaves its catalog folder behind; other macOS downloads are not simulators")

        let images = root.appendingPathComponent("CoreSimulator/Images")
        try fileManager.createDirectory(at: images, withIntermediateDirectories: true)
        try Data().write(to: images.appendingPathComponent("images.plist"))
        XCTAssertFalse(areas().contains { $0.path == images.path }, "the index alone is no runtime")
        try Data().write(to: images.appendingPathComponent("A1B2.dmg"))
        let found = try XCTUnwrap(areas().first { $0.path == images.path })
        XCTAssertEqual(found.command, "xcrun simctl runtime list", "the copied command only lists; it removes nothing")
        XCTAssertEqual(Set(areas().map(\.id)).count, areas().count)
    }

    func testSimulatorCachesAreListedOnlyWhenThereAreAny() throws {
        // What Xcode 27 leaves on a Mac whose runtimes need no cache.
        let caches = root.appendingPathComponent("CoreSimulator/Caches/dyld")
        try fileManager.createDirectory(at: caches.appendingPathComponent("26A434/inc"), withIntermediateDirectories: true)
        XCTAssertFalse(areas().contains { $0.path == caches.path })

        let runtime = caches.appendingPathComponent("26A434/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77")
        try fileManager.createDirectory(at: runtime, withIntermediateDirectories: true)
        try Data([1]).write(to: runtime.appendingPathComponent("dyld_sim_shared_cache_arm64"))
        let card = try XCTUnwrap(areas().first)
        XCTAssertEqual(card.path, caches.path)
        let command = try XCTUnwrap(card.command)
        XCTAssertTrue(card.instructions.contains(command), "the copied command is explained before it is run")
    }

    func testTheSymbolCacheIsListedWhereItExistsAndSizedByItsOwnTool() throws {
        XCTAssertFalse(areas().contains { $0.sizing == .symbolCacheTool })
        let folder = root.appendingPathComponent("Symbols")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let card = try XCTUnwrap(areas().first)
        XCTAssertEqual(card.path, folder.path)
        XCTAssertEqual(card.sizing, .symbolCacheTool, "only root can read the folder, so walking it would show zero")
        XCTAssertEqual(card.command, "symbolscache delete")
        XCTAssertTrue(card.instructions.contains("symbolscache delete"), "the copied command is explained before it is run")
        XCTAssertEqual(areas().filter { $0.sizing == .symbolCacheTool }.count, 1)
    }

    func testTheSymbolCacheStatusIsReadInItsBinaryUnits() throws {
        let status = "Target Status\n    used entries:      7979\n    bytes total:       36.35 GB\n"
        XCTAssertEqual(Double(try XCTUnwrap(SymbolCacheStatus.bytes(in: status))), 39.03e9, accuracy: 0.01e9)
        XCTAssertEqual(SymbolCacheStatus.bytes(in: "bytes total:       16.00 KB"), 16_384)
        for answer in ["", "bytes total: lots", "used entries: 12"] { XCTAssertNil(SymbolCacheStatus.bytes(in: answer), answer) }
    }

    func testDiscoversVersionedAndroidStudioAndSparkleStagingOnly() throws {
        for relative in ["Library/Caches/Google/AndroidStudio2026.1/index",
                         "Library/Caches/Google/Chrome/Default/Cache",
                         "Library/Caches/com.example.editor/org.sparkle-project.Sparkle/Installation/staging"] {
            try fileManager.createDirectory(at: root.appendingPathComponent(relative), withIntermediateDirectories: true)
        }
        let found = areas()
        XCTAssertTrue(found.contains { $0.path.hasSuffix("Google/AndroidStudio2026.1") })
        XCTAssertTrue(found.contains { $0.path.hasSuffix("com.example.editor/org.sparkle-project.Sparkle") })
        XCTAssertFalse(found.contains { $0.path.hasSuffix("Google/Chrome") })
    }

    func testMeasurementDistinguishesMissingAndEmptyWithoutWriting() throws {
        let area = try XCTUnwrap(areas().first { $0.title == "uv cache" })
        XCTAssertEqual(ManagedStorageCatalog.measure(area), .missing)
        let url = URL(fileURLWithPath: area.path)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        XCTAssertEqual(ManagedStorageCatalog.measure(area), .measured(0))
        let data = Data((0..<16_384).map { UInt8(truncatingIfNeeded: $0) })
        let entry = url.appendingPathComponent("cache-entry")
        try data.write(to: entry)
        guard case .measured(let bytes) = ManagedStorageCatalog.measure(area) else {
            return XCTFail("Expected an allocated size")
        }
        XCTAssertGreaterThanOrEqual(bytes, 16_384)
        XCTAssertEqual(try Data(contentsOf: entry), data)
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: url.path), ["cache-entry"])
    }

    func testRefusesSymlinkedMeasurementAndDiscovery() throws {
        let area = try XCTUnwrap(areas().first { $0.title == "Android SDK packages" })
        let link = URL(fileURLWithPath: area.path)
        try fileManager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: root)
        guard case .failed = ManagedStorageCatalog.measure(area) else {
            return XCTFail("A symlink must not produce an apparently complete size")
        }
        let target = root.appendingPathComponent("elsewhere/org.sparkle-project.Sparkle/Installation")
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        let caches = root.appendingPathComponent("Library/Caches")
        try fileManager.createDirectory(at: caches, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: caches.appendingPathComponent("com.example.link"),
                                          withDestinationURL: target.deletingLastPathComponent().deletingLastPathComponent())
        XCTAssertFalse(areas().contains { $0.path.contains("com.example.link") })
    }

    func testUnreadableEntriesArePartialRatherThanZeroSuccess() throws {
        let area = try XCTUnwrap(areas().first { $0.title == "uv cache" })
        let url = URL(fileURLWithPath: area.path)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
        guard case .partial = ManagedStorageCatalog.measure(area) else {
            return XCTFail("An unreadable directory must be reported as a partial size")
        }
    }
}
