import Foundation
import RepoMenCore

/// Asks Apple's `symbolscache` how big macOS's symbol cache is: read-only, with
/// fixed arguments and as the current user. Emptying it stays with the person,
/// who runs the command its card shows.
enum SymbolCacheTool {
    /// - Parameter timeout: it answers within milliseconds; a service that
    ///   hangs must not hold up the other sizes.
    static func measure(tool: URL = URL(fileURLWithPath: "/usr/bin/symbolscache"),
                        timeout: TimeInterval = 10) -> ManagedStorageArea.State {
        guard let status = status(of: tool, timeout: timeout), let bytes = SymbolCacheStatus.bytes(in: status) else {
            return .failed("symbolscache did not report the size of this cache.")
        }
        return .measured(bytes)
    }

    private static func status(of tool: URL, timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["status"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        guard (try? process.run()) != nil else { return nil }

        // Not terminate(): a tool that blocks or ignores that signal would hold this up for ever.
        let watchdog = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
