import Darwin
import DoctorCore
import XCTest
@testable import DeviceControlDoctorModule

@MainActor
final class WorkspaceApplicationLifecycleTests: XCTestCase {
    func testFindsBackgroundProcessBySigningIdentifier() async throws {
        let process = ProcessIdentity(processIdentifier: 98_765,
                                      executablePath: "/Applications/Helper.app/Contents/MacOS/Helper",
                                      signingIdentifier: "com.example.Helper")
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [process]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Helper"])

        XCTAssertEqual(running, [AffectedProcess(processIdentifier: 98_765,
                                                 name: "Helper",
                                                 executablePath: process.executablePath,
                                                 canRequestTermination: false)])
    }

    func testFindsCommandLineProcessByExactPath() async throws {
        let path = "/Applications/Tool With Spaces.app/Contents/MacOS/Tool With Spaces"
        let process = ProcessIdentity(processIdentifier: 98_766,
                                      executablePath: path,
                                      signingIdentifier: nil)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [process]))

        let running = try await lifecycle.runningProcesses(matching: [path])

        XCTAssertEqual(running.map(\.processIdentifier), [98_766])
        XCTAssertFalse(running[0].canRequestTermination,
                       "a non-Workspace process must remain visible so Reset All fails closed")
    }

    func testDoesNotAllowTheCurrentProcessToBeTerminated() async throws {
        let processIdentifier = ProcessInfo.processInfo.processIdentifier
        let process = ProcessIdentity(processIdentifier: processIdentifier,
                                      executablePath: Bundle.main.executableURL?.path ?? "/usr/bin/xctest",
                                      signingIdentifier: "com.example.Current")
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [process]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Current"])

        XCTAssertEqual(running.count, 1)
        XCTAssertFalse(running[0].canRequestTermination)
    }

    func testInventoryFailurePropagatesInsteadOfAssumingNothingIsRunning() async {
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(error: InventoryFixture.Error.failed))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.App"])
            XCTFail("inventory failure must fail closed")
        } catch {
            XCTAssertEqual(error as? InventoryFixture.Error, .failed)
        }
    }

    func testDisappearingProcessDuringOwnerLookupIsSkipped() throws {
        let userIdentifier = try SystemProcessInventory.interpretUserIdentifierQuery(
            status: 0,
            returnedSize: 0,
            expectedSize: 512,
            userIdentifier: getuid(),
            errorNumber: 0,
            processIdentifier: 98_767
        )

        XCTAssertNil(userIdentifier)
    }

    /// Such as the short-lived programs a build or a script starts, when the
    /// one that started them ends first.
    func testProcessesThatEndDuringTheInventoryDoNotStopReset() async throws {
        let short = ProcessIdentity(processIdentifier: 740, executablePath: "/fixture/short",
                                    signingIdentifier: "com.example.Short", responsibility: .process(741))
        let app = ProcessIdentity(processIdentifier: 742, executablePath: "/fixture/app",
                                  signingIdentifier: "com.example.App")
        var lists: [[Int32]] = [[740, 741, 742], [742]]
        let snapshot = try SystemProcessInventory.snapshot(listing: { lists.removeFirst() }) { processIdentifier in
            // 741 ended before its turn, 740 only after it.
            [740: short, 742: app][processIdentifier]
        }
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: snapshot))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.App"])

        XCTAssertEqual(running.map(\.processIdentifier), [742])
    }

    /// Reset All asks apps to quit, so one can end at any moment while a
    /// helper it started still runs.
    func testAHelperStaysAffectedWhenItsAppEndsDuringTheInventory() async throws {
        let app = ProcessIdentity(processIdentifier: 743, executablePath: "/fixture/app",
                                  signingIdentifier: "com.example.App")
        let helper = ProcessIdentity(processIdentifier: 744, executablePath: "/fixture/helper",
                                     signingIdentifier: "com.example.Helper", responsibility: .process(743))
        var lists: [[Int32]] = [[743, 744], [744]]
        let snapshot = try SystemProcessInventory.snapshot(listing: { lists.removeFirst() }) { processIdentifier in
            [743: app, 744: helper][processIdentifier]
        }
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: snapshot))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.App"])

        XCTAssertEqual(running.map(\.processIdentifier), [744], "the app itself no longer runs")
    }

    func testProcessThatEndedDuringPathLookupIsSkipped() throws {
        for code in [ENOENT, ESRCH] {
            XCTAssertNil(try SystemProcessInventory.interpretPathFailure(
                errorNumber: code, processIdentifier: 98_768, process: nil))
        }
    }

    /// A sandbox can deny every look at other processes. No answer must not
    /// pass for a process that ended.
    func testADeniedPathLookupFailsClosed() {
        for code in [EPERM, EACCES] {
            XCTAssertThrowsError(try SystemProcessInventory.interpretPathFailure(
                errorNumber: code, processIdentifier: 98_768, process: nil))
        }
    }

    func testRunningProgramWithoutItsFileIsNeitherSkippedNorRefused() throws {
        let process = RunningProcess(id: 98_768, parentID: 1, shortName: "tool", file: .missing,
                                     launchPath: "/fixture/tool")
        for code in [ENOENT, ESRCH] {
            XCTAssertEqual(try SystemProcessInventory.interpretPathFailure(
                errorNumber: code, processIdentifier: 98_768, process: process
            ), .missing(launchPath: "/fixture/tool", name: "tool"))
        }
    }

    func testUnexplainedPathFailureOfARunningProgramFailsClosed() {
        for file in [RunningProcess.ProgramFile.unknown, .found] {
            let process = RunningProcess(id: 98_769, parentID: 1, shortName: "tool", file: file)
            XCTAssertThrowsError(try SystemProcessInventory.interpretPathFailure(
                errorNumber: ENOENT, processIdentifier: 98_769, process: process))
        }
    }

    func testDeniedResponsibilityLookupForOwnProcessFailsClosed() {
        for code in [EPERM, EACCES] {
            XCTAssertThrowsError(try SystemProcessInventory.interpretResponsibilityResult(
                responsible: -1, errorNumber: code, processIdentifier: 98_770,
                processUserIdentifier: 501, callerUserIdentifier: 501,
                parentProcessIdentifier: 1
            ))
        }
    }

    func testOtherUsersDeniedResponsibilityLookupFallsBackToParentChain() throws {
        let responsibility = try SystemProcessInventory.interpretResponsibilityResult(
            responsible: -1, errorNumber: EPERM, processIdentifier: 98_772,
            processUserIdentifier: 0, callerUserIdentifier: 501,
            parentProcessIdentifier: 98_773
        )

        XCTAssertEqual(responsibility, .unreadable(parentProcessIdentifier: 98_773),
                       "macOS denies this lookup for every system daemon; that must not block Reset All")
    }

    func testOtherUsersUnexpectedResponsibilityFailureFailsClosed() {
        for code in [EACCES, EINVAL] {
            XCTAssertThrowsError(try SystemProcessInventory.interpretResponsibilityResult(
                responsible: -1, errorNumber: code, processIdentifier: 98_774,
                processUserIdentifier: 0, callerUserIdentifier: 501,
                parentProcessIdentifier: 1
            ))
        }
    }

    func testExitedProcessDuringResponsibilityLookupIsSkipped() throws {
        XCTAssertNil(try SystemProcessInventory.interpretResponsibilityResult(
            responsible: -1, errorNumber: ESRCH, processIdentifier: 98_771,
            processUserIdentifier: 0, callerUserIdentifier: 501,
            parentProcessIdentifier: 1
        ))
    }

    func testKernelIdentityIsReadFromTheCodeSigningBlob() {
        let identifier = Array("com.apple.dt.instruments.dtarbiter.xpc".utf8)
        let length = 8 + identifier.count + 1
        let blob: [UInt8] = [0xFA, 0xDE, 0x71, 0x71,
                             0, 0, UInt8(length >> 8), UInt8(length & 0xFF)]
            + identifier + [0] + [UInt8](repeating: 0xEE, count: 16)

        XCTAssertEqual(SystemProcessInventory.interpretKernelIdentity(status: 0, blob: blob),
                       "com.apple.dt.instruments.dtarbiter.xpc")
    }

    func testMalformedKernelIdentityLeavesTheIdentityUnavailable() {
        let header: [UInt8] = [0xFA, 0xDE, 0x71, 0x71]
        let cases: [(status: Int32, blob: [UInt8])] = [
            (-1, header + [0, 0, 0, 12] + Array("abc".utf8) + [0]),          // csops failed
            (0, header + [0, 0, 0, 64] + Array("abc".utf8) + [0]),           // truncated
            (0, header + [0, 0, 0, 9] + [0]),                                 // empty identifier
            (0, header + [0, 0, 0, 4]),                                       // length below header
            (0, header + [0, 0, 0, 11] + [0xC3, 0x28] + [0]),                 // invalid UTF-8
        ]
        for (status, blob) in cases {
            XCTAssertNil(SystemProcessInventory.interpretKernelIdentity(status: status, blob: blob))
        }
    }

    func testUnreadableSystemDaemonStartedByLaunchdIsNotAffected() async throws {
        let launchd = ProcessIdentity(processIdentifier: 1,
                                      executablePath: "/sbin/launchd",
                                      signingIdentifier: "com.apple.xpc.launchd",
                                      responsibility: .unreadable(parentProcessIdentifier: 0),
                                      userIdentifier: 0)
        let daemon = ProcessIdentity(processIdentifier: 720,
                                     executablePath: "/usr/libexec/tccd",
                                     signingIdentifier: "com.apple.tccd",
                                     responsibility: .unreadable(parentProcessIdentifier: 1),
                                     userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [launchd, daemon]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertTrue(running.isEmpty)
    }

    func testUnreadableProcessMatchingAClientIsAffected() async throws {
        let daemon = ProcessIdentity(processIdentifier: 721,
                                     executablePath: "/Library/PrivilegedHelperTools/com.example.Main.Daemon",
                                     signingIdentifier: "com.example.Main",
                                     responsibility: .unreadable(parentProcessIdentifier: 1),
                                     userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [daemon]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(running.map(\.processIdentifier), [721])
        XCTAssertFalse(running[0].canRequestTermination,
                       "another user's process must stay visible so Reset All waits for it")
    }

    /// A launch path can be a link, and macOS tells none for another user's
    /// program. So neither says in which app a program was.
    func testAProgramWithoutItsFileMatchesBySignatureOrName() async throws {
        let name = "com.example.Mai"
        let own = ProcessIdentity(processIdentifier: 733, program: .missing(launchPath: "/fixture/link", name: name),
                                  signingIdentifier: "com.example.Daemon")
        let anotherUsers = ProcessIdentity(processIdentifier: 733, program: .missing(launchPath: nil, name: name),
                                           signingIdentifier: "com.example.Daemon",
                                           responsibility: .unreadable(parentProcessIdentifier: 1),
                                           userIdentifier: 0)
        let suspicion: [String: [Bool]] = [
            "com.example.Daemon": [false],
            "com.example": [true],
            "/Library/PrivilegedHelperTools/com.example.Main.Daemon": [true],
            "com.example.Main": [],
            "com.example.Dae": [],
            "/Library/PrivilegedHelperTools/com.example.Other": [],
        ]
        for daemon in [own, anotherUsers] {
            for (client, expected) in suspicion {
                // A new one each time: a lifecycle remembers whom it found affected.
                let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [daemon]))
                let found = try await lifecycle.runningProcesses(matching: [client])
                XCTAssertEqual(found.map(\.mayBeUnrelated), expected, "\(client), \(daemon.program)")
            }
        }
    }

    /// Someone removed an app while its helper was running.
    func testAHelperWhoseAppIsGoneMayBelongToAnyAffectedApp() async throws {
        let program = ProgramFile.missing(launchPath: "/fixture/Gone.app/Contents/MacOS/Helper", name: "Helper")
        let enclosingApp = SystemProcessInventory.enclosingApp(of: program)
        XCTAssertNil(enclosingApp.identifier)
        XCTAssertTrue(enclosingApp.isGone)
        let helper = ProcessIdentity(processIdentifier: 745, program: program,
                                     signingIdentifier: "com.example.Helper",
                                     enclosingAppIsGone: enclosingApp.isGone)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [helper]))

        let byApp = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
        let byPath = try await lifecycle.runningProcesses(matching: ["/fixture/tool"])

        XCTAssertEqual(byApp.map(\.mayBeUnrelated), [true])
        XCTAssertEqual(byPath, [], "a path names one program, not an app with helpers")
    }

    func testOnlyAMissingAppMakesAHelperSuspicious() {
        let system = "/System/Applications/Calculator.app/Contents/MacOS/Updated"
        let updated = SystemProcessInventory.enclosingApp(of: .missing(launchPath: system, name: "Updated"))
        XCTAssertEqual(updated.identifier, "com.apple.calculator")
        XCTAssertFalse(updated.isGone)

        let elsewhere: [ProgramFile] = [
            .missing(launchPath: "/usr/local/bin/tool", name: "tool"),
            .missing(launchPath: "Tool.app/Contents/MacOS/Tool", name: "Tool"),
            .missing(launchPath: nil, name: "tool"),
            .found(path: "/fixture/Unreadable.app/Contents/MacOS/Tool"),
        ]
        for program in elsewhere {
            let app = SystemProcessInventory.enclosingApp(of: program)
            XCTAssertNil(app.identifier, "\(program)")
            XCTAssertFalse(app.isGone, "\(program)")
        }
    }

    /// macOS recorded a file that an update has since replaced by a link to
    /// the next version.
    func testFindsAPathClientWhosePlaceALinkHasTaken() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let next = folder.appendingPathComponent("next"), client = folder.appendingPathComponent("tool").path
        try Data().write(to: next)
        try FileManager.default.createSymbolicLink(atPath: client, withDestinationPath: next.path)
        let program = ProcessIdentity(processIdentifier: 746, program: .missing(launchPath: "./tool", name: "tool"),
                                      signingIdentifier: "tool")
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [program]))

        let running = try await lifecycle.runningProcesses(matching: [client])

        XCTAssertEqual(running.map(\.processIdentifier), [746])
    }

    /// Quitting an app can start its update, which replaces a helper that is
    /// still running.
    func testAffectedHelperStaysAffectedWhenAnUpdateTakesItsFileAway() async throws {
        let app = ProcessIdentity(processIdentifier: 734,
                                  executablePath: "/Applications/Main.app/Contents/MacOS/Main",
                                  signingIdentifier: "com.example.Main")
        let birth = ProcessStartTime(seconds: 100, microseconds: 0)
        let helper = ProcessIdentity(processIdentifier: 735,
                                     executablePath: "/Library/Application Support/Main/helper",
                                     signingIdentifier: "com.example.RootHelper",
                                     responsibility: .unreadable(parentProcessIdentifier: 734),
                                     userIdentifier: 0, startTime: birth)
        let withoutFile = ProcessIdentity(processIdentifier: 735,
                                          program: .missing(launchPath: nil, name: "helper"),
                                          signingIdentifier: "com.example.RootHelper",
                                          responsibility: .unreadable(parentProcessIdentifier: 1),
                                          userIdentifier: 0, startTime: birth)
        let inventory = SequencedInventory(snapshots: [[app, helper], [withoutFile]])
        let lifecycle = WorkspaceApplicationLifecycle(inventory: inventory)

        let beforeQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
        let afterQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(Set(beforeQuit.map(\.processIdentifier)), [734, 735])
        XCTAssertEqual(afterQuit.map(\.processIdentifier), [735])
    }

    func testUnreadableChildOfAffectedAppStaysAffectedAfterTheAppExits() async throws {
        let app = ProcessIdentity(processIdentifier: 722,
                                  executablePath: "/Applications/Main.app/Contents/MacOS/Main",
                                  signingIdentifier: "com.example.Main")
        let rootHelper = ProcessIdentity(processIdentifier: 723,
                                         executablePath: "/usr/local/libexec/main-root-helper",
                                         signingIdentifier: "com.example.RootHelper",
                                         responsibility: .unreadable(parentProcessIdentifier: 722),
                                         userIdentifier: 0)
        let reparented = ProcessIdentity(processIdentifier: 723,
                                         executablePath: rootHelper.executablePath,
                                         signingIdentifier: "com.example.RootHelper",
                                         responsibility: .unreadable(parentProcessIdentifier: 1),
                                         userIdentifier: 0)
        let inventory = SequencedInventory(snapshots: [[app, rootHelper], [reparented]])
        let lifecycle = WorkspaceApplicationLifecycle(inventory: inventory)

        let beforeQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
        let afterQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(Set(beforeQuit.map(\.processIdentifier)), [722, 723])
        XCTAssertEqual(Set(afterQuit.map(\.processIdentifier)), [723],
                       "a privileged child inherits the app's responsibility, even once reparented")
    }

    func testUnreadableProcessFollowsItsParentsKnownResponsibility() async throws {
        let terminal = ProcessIdentity(processIdentifier: 724,
                                       executablePath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
                                       signingIdentifier: "com.apple.Terminal")
        let shell = ProcessIdentity(processIdentifier: 725,
                                    executablePath: "/bin/zsh",
                                    signingIdentifier: "com.apple.zsh",
                                    responsibility: .process(724))
        let sudo = ProcessIdentity(processIdentifier: 726,
                                   executablePath: "/usr/bin/sudo",
                                   signingIdentifier: "com.apple.sudo",
                                   responsibility: .unreadable(parentProcessIdentifier: 725),
                                   userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [terminal, shell, sudo]))

        let running = try await lifecycle.runningProcesses(matching: ["com.apple.Terminal"])

        XCTAssertEqual(Set(running.map(\.processIdentifier)), [724, 725, 726])
    }

    func testUnreadableProcessWhoseParentExitedMidSnapshotDoesNotBlock() async throws {
        let orphan = ProcessIdentity(processIdentifier: 727,
                                     executablePath: "/usr/local/libexec/orphan",
                                     signingIdentifier: "com.example.Orphan",
                                     responsibility: .unreadable(parentProcessIdentifier: 728),
                                     userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [orphan]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertTrue(running.isEmpty,
                      "macOS reparents the orphan to launchd; the next snapshot would end its chain there too")
    }

    func testUnreadableProcessWhoseParentExitedStillMatchesByItsOwnIdentity() async throws {
        let orphan = ProcessIdentity(processIdentifier: 731,
                                     executablePath: "/usr/local/libexec/main-helper",
                                     signingIdentifier: "com.example.Main",
                                     responsibility: .unreadable(parentProcessIdentifier: 732),
                                     userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [orphan]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(running.map(\.processIdentifier), [731])
    }

    func testCyclicParentChainFailsClosed() async {
        let first = ProcessIdentity(processIdentifier: 729,
                                    executablePath: "/tmp/first",
                                    signingIdentifier: "com.example.First",
                                    responsibility: .unreadable(parentProcessIdentifier: 730),
                                    userIdentifier: 0)
        let second = ProcessIdentity(processIdentifier: 730,
                                     executablePath: "/tmp/second",
                                     signingIdentifier: "com.example.Second",
                                     responsibility: .unreadable(parentProcessIdentifier: 729),
                                     userIdentifier: 0)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [first, second]))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
            XCTFail("a cyclic parent chain must not prove that no affected helper is running")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("cycle"))
        }
    }

    func testResponsibleHelperRemainsAffectedAfterItsMainAppExits() async throws {
        let main = ProcessIdentity(processIdentifier: 701,
                                   executablePath: "/Applications/Main.app/Contents/MacOS/Main",
                                   signingIdentifier: "com.example.Main")
        let helper = ProcessIdentity(processIdentifier: 702,
                                     executablePath: "/Library/Application Support/Main/Helper",
                                     signingIdentifier: "com.example.Main.Helper",
                                     responsibility: .process(701))
        let inventory = SequencedInventory(snapshots: [[main, helper], [helper]])
        let lifecycle = WorkspaceApplicationLifecycle(inventory: inventory)

        let beforeQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
        let afterQuit = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(Set(beforeQuit.map(\.processIdentifier)), [701, 702])
        XCTAssertEqual(afterQuit.map(\.processIdentifier), [702],
                       "a helper already attributed to the app must not disappear from later checks")
    }

    func testUnknownSigningIdentityFailsClosed() async {
        let unknown = ProcessIdentity(processIdentifier: 703,
                                      executablePath: "/tmp/unknown-process",
                                      signingIdentifier: nil,
                                      enclosingAppIdentifier: "com.example.Unrelated",
                                      signingIdentityAvailable: false)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [unknown]))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
            XCTFail("an uninspectable background process must not be assumed unrelated")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("signing identity"))
        }
    }

    func testMissingResponsibleAppInAnotherSessionFailsClosed() async {
        let helper = ProcessIdentity(processIdentifier: 704,
                                     executablePath: "/tmp/other-session-helper",
                                     signingIdentifier: "com.example.Main.Helper",
                                     responsibility: .process(705),
                                     userIdentifier: getuid() + 1)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [helper]))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
            XCTFail("an unavailable responsible app must not hide an affected helper in another session")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("responsible app"))
        }
    }

    func testMissingResponsibleAncestorFailsClosed() async {
        let helper = ProcessIdentity(processIdentifier: 706,
                                     executablePath: "/tmp/nested-helper",
                                     signingIdentifier: "com.example.Main.Helper",
                                     responsibility: .process(707))
        let owner = ProcessIdentity(processIdentifier: 707,
                                    executablePath: "/tmp/intermediate-owner",
                                    signingIdentifier: "com.example.Main.Owner",
                                    responsibility: .process(708))
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [helper, owner]))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
            XCTFail("an incomplete responsibility chain must not prove that no affected helper is running")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("responsible app"))
        }
    }

    func testCyclicResponsibilityFailsClosed() async {
        let helper = ProcessIdentity(processIdentifier: 709,
                                     executablePath: "/tmp/cyclic-helper",
                                     signingIdentifier: "com.example.Main.Helper",
                                     responsibility: .process(710))
        let owner = ProcessIdentity(processIdentifier: 710,
                                    executablePath: "/tmp/cyclic-owner",
                                    signingIdentifier: "com.example.Main.Owner",
                                    responsibility: .process(709))
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [helper, owner]))

        do {
            _ = try await lifecycle.runningProcesses(matching: ["com.example.Main"])
            XCTFail("a cyclic responsibility chain must not prove that no affected helper is running")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("responsib"))
        }
    }

    func testFindsAnAffectedHelpersCompleteChainInAnotherSession() async throws {
        let helper = ProcessIdentity(processIdentifier: 711,
                                     executablePath: "/tmp/foreign-helper",
                                     signingIdentifier: "com.example.Main.Helper",
                                     responsibility: .process(712),
                                     userIdentifier: getuid() + 1)
        let owner = ProcessIdentity(processIdentifier: 712,
                                    executablePath: "/tmp/foreign-owner",
                                    signingIdentifier: "com.example.Main.Owner",
                                    responsibility: .process(713),
                                    userIdentifier: getuid() + 1)
        let app = ProcessIdentity(processIdentifier: 713,
                                  executablePath: "/tmp/foreign-app",
                                  signingIdentifier: "com.example.Main",
                                  userIdentifier: getuid() + 1)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [helper, owner, app]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.Main"])

        XCTAssertEqual(Set(running.map(\.processIdentifier)), [711, 712, 713])
    }

    func testReusedPIDDoesNotInheritAnOldHelpersAttribution() async throws {
        let app = ProcessIdentity(processIdentifier: 98_790, executablePath: "/fixture/app",
                                  signingIdentifier: "com.example.App")
        let helper = ProcessIdentity(processIdentifier: 98_791, executablePath: "/fixture/shared-helper",
                                     signingIdentifier: "com.example.Helper", responsibility: .process(98_790),
                                     startTime: .init(seconds: 100, microseconds: 0))
        let replacement = ProcessIdentity(processIdentifier: 98_791, executablePath: helper.executablePath,
                                          signingIdentifier: helper.signingIdentifier,
                                          startTime: .init(seconds: 200, microseconds: 0))
        let lifecycle = WorkspaceApplicationLifecycle(inventory: SequencedInventory(snapshots: [[app, helper], [replacement]]))
        let initiallyAffected = try await lifecycle.runningProcesses(matching: ["com.example.App"])
        XCTAssertEqual(Set(initiallyAffected.map(\.id)), [app.processIdentifier, helper.processIdentifier])

        let afterPIDReuse = try await lifecycle.runningProcesses(matching: ["com.example.App"])

        XCTAssertTrue(afterPIDReuse.isEmpty,
                      "an unrelated replacement must not inherit the cached attribution or appear as a Force Quit target")
    }

    func testForceQuitIsOfferedOnlyForVerifiedOwnProcesses() async throws {
        let birth = ProcessStartTime(seconds: 100, microseconds: 0)
        let own = ProcessIdentity(processIdentifier: 98_780, executablePath: "/fixture/own",
                                  signingIdentifier: "com.example.App", startTime: birth)
        let foreign = ProcessIdentity(processIdentifier: 98_781, executablePath: "/fixture/foreign",
                                      signingIdentifier: "com.example.App", userIdentifier: geteuid() + 1,
                                      startTime: birth)
        let unknown = ProcessIdentity(processIdentifier: 98_782, executablePath: "/fixture/unknown",
                                      signingIdentifier: "com.example.App")
        let current = ProcessIdentity(processIdentifier: ProcessInfo.processInfo.processIdentifier,
                                      executablePath: "/fixture/current", signingIdentifier: "com.example.App",
                                      startTime: birth)
        let lifecycle = WorkspaceApplicationLifecycle(inventory: InventoryFixture(processes: [own, foreign, unknown, current]))

        let running = try await lifecycle.runningProcesses(matching: ["com.example.App"])

        XCTAssertEqual(running.filter(\.canForceTerminate).map(\.id), [own.processIdentifier])
        XCTAssertEqual(running.first { $0.id == own.processIdentifier }?.startTime, birth)
    }

    func testLiveInventoryContainsTheTestProcess() async throws {
        let processes = try await liveSnapshot()
        XCTAssertTrue(processes.contains { $0.processIdentifier == ProcessInfo.processInfo.processIdentifier })
    }

    func testLiveLifecycleCanProveAnAbsentClientHasNoRunningProcesses() async throws {
        let lifecycle = WorkspaceApplicationLifecycle(
            inventory: InventoryFixture(processes: try await liveSnapshot())
        )
        let running = try await lifecycle.runningProcesses(
            matching: ["/definitely/not/a/live/executable"]
        )
        XCTAssertTrue(running.isEmpty)
    }

    /// Reset All passes bundle identifiers, so every live process, including
    /// other users' system daemons, must be attributable without privilege.
    func testLiveLifecycleCanProveAnAbsentBundleClientHasNoRunningProcesses() async throws {
        let lifecycle = WorkspaceApplicationLifecycle(
            inventory: InventoryFixture(processes: try await liveSnapshot())
        )
        let running = try await lifecycle.runningProcesses(
            matching: ["com.example.definitely-not-running"]
        )
        // A helper whose app was removed may be running on this Mac, too.
        XCTAssertTrue(running.allSatisfy(\.mayBeUnrelated))
    }

    private func liveSnapshot() async throws -> [ProcessIdentity] {
        do {
            return try await SystemProcessInventory().snapshot()
        } catch let error as LifecycleError {
            switch error {
            case .processPathUnavailable(_, let code) where [EACCES, EPERM].contains(code):
                break
            default:
                // macOS always denies responsibility lookups for other users'
                // processes to an unprivileged caller. That is the normal
                // case, not a restricted host, so it must not be skipped.
                throw error
            }
            // Some hosts restrict executable paths. Production must refuse
            // the reset there; these success-path checks require a complete,
            // readable inventory.
            throw XCTSkip("Host prevents a complete process inventory: \(error.localizedDescription)")
        }
    }
}

private extension ProcessIdentity {
    /// A program that still has its file.
    init(processIdentifier: Int32, executablePath: String, signingIdentifier: String?,
         enclosingAppIdentifier: String? = nil, responsibility: ProcessResponsibility? = nil,
         signingIdentityAvailable: Bool = true, userIdentifier: uid_t = getuid(),
         startTime: ProcessStartTime? = nil) {
        self.init(processIdentifier: processIdentifier, program: .found(path: executablePath),
                  signingIdentifier: signingIdentifier, enclosingAppIdentifier: enclosingAppIdentifier,
                  responsibility: responsibility, signingIdentityAvailable: signingIdentityAvailable,
                  userIdentifier: userIdentifier, startTime: startTime)
    }

    var executablePath: String { program.path }
}

private struct InventoryFixture: ProcessInventoryReading {
    enum Error: Swift.Error, Equatable { case failed }

    var processes: [ProcessIdentity] = []
    var error: (any Swift.Error)?

    func snapshot() async throws -> [ProcessIdentity] {
        if let error { throw error }
        return processes
    }
}

private actor SequencedInventory: ProcessInventoryReading {
    private var snapshots: [[ProcessIdentity]]

    init(snapshots: [[ProcessIdentity]]) {
        self.snapshots = snapshots
    }

    func snapshot() async throws -> [ProcessIdentity] {
        return snapshots.isEmpty ? [] : snapshots.removeFirst()
    }
}
