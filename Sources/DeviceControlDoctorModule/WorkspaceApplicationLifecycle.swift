import AppKit
import Darwin
import DoctorCore
import Foundation
import Security

/// The process whose identity TCC attributes another process's requests to.
enum ProcessResponsibility: Equatable, Sendable {
    /// The responsible process macOS reported: the process itself for most
    /// apps and daemons, or the app a helper or XPC service works for.
    case process(Int32)
    /// macOS refuses responsibility lookups to an unprivileged caller for
    /// every process another user owns: launchd, WindowServer, tccd and the
    /// other system daemons, role accounts, and other login sessions. Such a
    /// process is attributed by its own identity and its live parent chain.
    case unreadable(parentProcessIdentifier: Int32)
}

struct ProcessIdentity: Equatable, Sendable {
    let processIdentifier: Int32
    let program: ProgramFile
    let signingIdentifier: String?
    let enclosingAppIdentifier: String?
    /// It was in an app's folder that is gone as well, so nothing tells which
    /// app that was.
    let enclosingAppIsGone: Bool
    let responsibility: ProcessResponsibility
    let signingIdentityAvailable: Bool
    let userIdentifier: uid_t
    let startTime: ProcessStartTime?
    /// Ended while the list was being made. It stays in the list because a
    /// helper that still runs may belong to it.
    var hasEnded = false

    init(processIdentifier: Int32, program: ProgramFile, signingIdentifier: String?,
         enclosingAppIdentifier: String? = nil, enclosingAppIsGone: Bool = false,
         responsibility: ProcessResponsibility? = nil,
         signingIdentityAvailable: Bool = true,
         userIdentifier: uid_t = getuid(), startTime: ProcessStartTime? = nil) {
        self.processIdentifier = processIdentifier
        self.program = program
        self.signingIdentifier = signingIdentifier
        self.enclosingAppIdentifier = enclosingAppIdentifier
        self.enclosingAppIsGone = enclosingAppIsGone
        self.responsibility = responsibility ?? .process(processIdentifier)
        self.signingIdentityAvailable = signingIdentityAvailable
        self.userIdentifier = userIdentifier
        self.startTime = startTime
    }

    /// Whether only its missing file could tell that this is an affected
    /// program or an affected app's helper.
    func mayBeAffected(clientPaths: Set<String>, bundleIdentifiers: Set<String>) -> Bool {
        guard case .missing = program else { return false }
        if clientPaths.contains(where: program.canHaveBeen) { return true }
        if enclosingAppIsGone { return !bundleIdentifiers.isEmpty }

        // It can have been in an app that nothing points to: the launch path
        // may have been a link, and another user's program has none. A
        // helper's identifier often begins with its app's.
        guard let signingIdentifier else { return false }
        return bundleIdentifiers.contains { signingIdentifier.hasPrefix($0 + ".") }
    }
}

protocol ProcessInventoryReading: Sendable {
    func snapshot() async throws -> [ProcessIdentity]
}

/// Reads every PID through libproc, then obtains the executable's signing
/// identifier through Security.framework. Unlike `NSWorkspace`, this also
/// covers helpers, agents, command-line tools, and background-only apps.
struct SystemProcessInventory: ProcessInventoryReading {
    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t
    private static let responsibleFunction: ResponsibleFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    private typealias CodeSigningOperation = @convention(c) (pid_t, UInt32, UnsafeMutableRawPointer?, Int) -> Int32
    private static let codeSigningOperation: CodeSigningOperation? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "csops") else {
            return nil
        }
        return unsafeBitCast(symbol, to: CodeSigningOperation.self)
    }()
    /// `CS_OPS_IDENTITY` in xnu's <sys/codesign.h>, which the SDK omits.
    private static let codeSigningIdentityOperation: UInt32 = 11
    /// `CS_OPS_STATUS` in the same header, and its flag `CS_SIGNED`.
    private static let codeSigningStatusOperation: UInt32 = 0
    private static let codeSignedFlag: UInt32 = 0x2000_0000
    /// The blob `CS_OPS_IDENTITY` returns: a 4-byte magic and a 4-byte
    /// big-endian total length, then the NUL-terminated identifier.
    private static let kernelIdentityHeaderSize = 8

    func snapshot() async throws -> [ProcessIdentity] {
        try await Task.detached(priority: .userInitiated) {
            try Self.readSnapshot()
        }.value
    }

    private static func readSnapshot() throws -> [ProcessIdentity] {
        try snapshot(listing: allProcessIdentifiers, inspecting: identity)
    }

    static func snapshot(listing processIdentifiers: () throws -> [Int32],
                         inspecting inspect: (Int32) throws -> ProcessIdentity?) throws -> [ProcessIdentity] {
        var pending = Set(try processIdentifiers())
        var seen = Set<Int32>()
        var inspected: [Int32: ProcessIdentity] = [:]

        // Signing inspection takes long enough for another process to launch.
        // Fold newly observed PIDs into the same snapshot until an enumeration
        // adds nothing; persistent churn is an explicit fail-closed result.
        for _ in 0..<32 {
            seen.formUnion(pending)
            for processIdentifier in pending {
                try Task.checkCancellation()
                inspected[processIdentifier] = try inspect(processIdentifier)
            }
            let latest = Set(try processIdentifiers())
            pending = latest.subtracting(seen)
            if pending.isEmpty {
                return inspected.values.map { process in
                    var process = process
                    process.hasEnded = !latest.contains(process.processIdentifier)
                    return process
                }
            }
        }
        throw LifecycleError.processInventoryUnstable
    }

    /// nil for a process that exited between enumeration and inspection.
    private static func identity(of processIdentifier: Int32) throws -> ProcessIdentity? {
        guard let program = try program(of: processIdentifier),
              let ownership = try ownership(of: processIdentifier),
              let responsibility = try responsibility(of: processIdentifier, ownership: ownership) else {
            return nil
        }
        let signingIdentity = signingIdentity(for: processIdentifier, program: program)
        let enclosingApp = enclosingApp(of: program)
        return ProcessIdentity(
            processIdentifier: processIdentifier,
            program: program,
            signingIdentifier: signingIdentity.identifier,
            enclosingAppIdentifier: enclosingApp.identifier,
            enclosingAppIsGone: enclosingApp.isGone,
            responsibility: responsibility,
            signingIdentityAvailable: signingIdentity.available,
            userIdentifier: ownership.userIdentifier,
            startTime: ownership.startTime
        )
    }

    private static func allProcessIdentifiers() throws -> [Int32] {
        var capacity = 2_048
        while capacity <= 131_072 {
            var processIdentifiers = [pid_t](repeating: 0, count: capacity)
            let count = proc_listallpids(&processIdentifiers,
                                         Int32(processIdentifiers.count * MemoryLayout<pid_t>.size))
            guard count >= 0 else {
                throw LifecycleError.processInventoryUnavailable(errno)
            }
            guard count < capacity else {
                capacity *= 2
                continue
            }
            return Array(processIdentifiers[0..<Int(count)]).filter { $0 > 0 }.map { Int32($0) }
        }
        throw LifecycleError.processInventoryTruncated
    }

    /// nil for a process that has ended or is ending.
    static func program(of processIdentifier: Int32) throws -> ProgramFile? {
        var buffer = [CChar](repeating: 0, count: 4_096)
        errno = 0
        if proc_pidpath(processIdentifier, &buffer, UInt32(buffer.count)) > 0 {
            return .found(path: ProgramFile.withoutLinks(String(cString: buffer)))
        }
        let pathError = errno
        return try interpretPathFailure(errorNumber: pathError, processIdentifier: processIdentifier,
                                        process: RunningProcessReader().process(processIdentifier))
    }

    /// `process` is a second look, after the lookup failed: nil if it ended.
    static func interpretPathFailure(errorNumber: Int32, processIdentifier: Int32,
                                     process: RunningProcess?) throws -> ProgramFile? {
        // Where macOS denies the lookup, it denies the second look as well,
        // which then says nothing about the process.
        guard errorNumber == ENOENT || errorNumber == ESRCH else {
            throw LifecycleError.processPathUnavailable(processIdentifier, errorNumber)
        }
        guard let process else { return nil }
        // An update or removal takes a running program's file away, which
        // happens on any Mac. Refusing then would make Reset All unusable, and
        // skipping the process could hide an affected app.
        guard process.file == .missing else {
            throw LifecycleError.processPathUnavailable(processIdentifier, errorNumber)
        }
        return .missing(launchPath: process.launchPath, name: process.shortName)
    }

    private struct Ownership {
        let userIdentifier: uid_t
        let parentProcessIdentifier: Int32
        let startTime: ProcessStartTime
    }

    /// `KERN_PROC_PID` answers for every process, including other users'.
    private static func ownership(of processIdentifier: Int32) throws -> Ownership? {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, processIdentifier]
        let queryCount = UInt32(query.count)
        var information = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        errno = 0
        let status = query.withUnsafeMutableBufferPointer {
            sysctl($0.baseAddress, queryCount, &information, &size, nil, 0)
        }
        guard let userIdentifier = try interpretUserIdentifierQuery(
            status: status,
            returnedSize: size,
            expectedSize: MemoryLayout<kinfo_proc>.size,
            userIdentifier: information.kp_eproc.e_ucred.cr_uid,
            errorNumber: errno,
            processIdentifier: processIdentifier
        ) else { return nil }
        return Ownership(userIdentifier: userIdentifier,
                         parentProcessIdentifier: information.kp_eproc.e_ppid,
                         startTime: ProcessStartTime(seconds: Int64(information.kp_proc.p_starttime.tv_sec),
                                                     microseconds: Int64(information.kp_proc.p_starttime.tv_usec)))
    }

    static func interpretUserIdentifierQuery(status: Int32, returnedSize: Int,
                                             expectedSize: Int, userIdentifier: uid_t,
                                             errorNumber: Int32,
                                             processIdentifier: Int32) throws -> uid_t? {
        if status == 0, returnedSize == expectedSize { return userIdentifier }
        // KERN_PROC_PID reports a successful zero-length result when the PID
        // exits between enumeration and inspection.
        if status == 0, returnedSize == 0 { return nil }
        if errorNumber == ESRCH { return nil }
        throw LifecycleError.processIdentityReadFailed(processIdentifier, errorNumber)
    }

    private static func responsibility(of processIdentifier: Int32,
                                       ownership: Ownership) throws -> ProcessResponsibility? {
        guard let responsibleFunction else {
            throw LifecycleError.responsibilityUnavailable
        }
        errno = 0
        let responsible = responsibleFunction(processIdentifier)
        return try interpretResponsibilityResult(
            responsible: responsible,
            errorNumber: errno,
            processIdentifier: processIdentifier,
            processUserIdentifier: ownership.userIdentifier,
            callerUserIdentifier: geteuid(),
            parentProcessIdentifier: ownership.parentProcessIdentifier
        )
    }

    static func interpretResponsibilityResult(responsible: Int32, errorNumber: Int32,
                                               processIdentifier: Int32,
                                               processUserIdentifier: uid_t,
                                               callerUserIdentifier: uid_t,
                                               parentProcessIdentifier: Int32) throws -> ProcessResponsibility? {
        if responsible >= 0 { return .process(responsible) }
        if errorNumber == ESRCH { return nil }
        // Without root, macOS denies this lookup for every process another
        // user owns, so a normal Mac always has hundreds of them (launchd,
        // WindowServer, tccd). Failing on those would make Reset All
        // unusable; attribute them by identity and parent chain instead.
        if errorNumber == EPERM, processUserIdentifier != callerUserIdentifier {
            return .unreadable(parentProcessIdentifier: parentProcessIdentifier)
        }
        // Any other failure, including a denied lookup for one of the
        // user's own processes, cannot prove that a helper is unrelated to
        // an affected app.
        throw LifecycleError.responsibilityReadFailed(processIdentifier, errorNumber)
    }

    private static func signingIdentity(for processIdentifier: Int32,
                                        program: ProgramFile) -> (identifier: String?, available: Bool) {
        if case .found(let executablePath) = program {
            let fromSignature = codeSignatureIdentity(for: processIdentifier, executablePath: executablePath)
            if fromSignature.available { return fromSignature }
        }

        // Security.framework reads the executable, which another user's
        // process may keep unreadable: roleaccountd stages root XPC
        // services (Xcode's Instruments helpers) in a root-only directory.
        // Where a running program's file is missing, another version may have
        // its place. The kernel still knows the identifier the running code
        // was signed with, and reports it without privilege.
        if let identifier = kernelSigningIdentifier(for: processIdentifier) { return (identifier, true) }
        return (nil, isUnsigned(processIdentifier))
    }

    /// Intel programs run without a signature, too.
    private static func isUnsigned(_ processIdentifier: Int32) -> Bool {
        guard let codeSigningOperation else { return false }
        var flags: UInt32 = 0
        let status = withUnsafeMutableBytes(of: &flags) {
            codeSigningOperation(processIdentifier, codeSigningStatusOperation, $0.baseAddress, $0.count)
        }
        return status == 0 && flags & codeSignedFlag == 0
    }

    private static func kernelSigningIdentifier(for processIdentifier: Int32) -> String? {
        guard let codeSigningOperation else { return nil }
        var blob = [UInt8](repeating: 0, count: 1_024)
        let status = blob.withUnsafeMutableBytes {
            codeSigningOperation(processIdentifier, codeSigningIdentityOperation,
                                 $0.baseAddress, $0.count)
        }
        return interpretKernelIdentity(status: status, blob: blob)
    }

    /// Any malformed, truncated or empty answer yields nil, which keeps the
    /// process's identity unavailable so Reset All fails closed.
    static func interpretKernelIdentity(status: Int32, blob: [UInt8]) -> String? {
        let headerSize = kernelIdentityHeaderSize
        guard status == 0, blob.count > headerSize else { return nil }
        let declaredLength = blob[4..<headerSize].reduce(0) { $0 << 8 | Int($1) }
        guard declaredLength > headerSize, declaredLength <= blob.count else { return nil }
        let identifier = blob[headerSize..<declaredLength].prefix { $0 != 0 }
        guard !identifier.isEmpty else { return nil }
        return String(bytes: identifier, encoding: .utf8)
    }

    private static func codeSignatureIdentity(for processIdentifier: Int32,
                                              executablePath: String) -> (identifier: String?, available: Bool) {
        var dynamicCode: SecCode?
        let attributes = [kSecGuestAttributePid as String: processIdentifier] as CFDictionary
        if SecCodeCopyGuestWithAttributes(nil, attributes, [], &dynamicCode) == errSecSuccess,
           let dynamicCode {
            var staticCode: SecStaticCode?
            if SecCodeCopyStaticCode(dynamicCode, [], &staticCode) == errSecSuccess,
               let staticCode,
               let identifier = signingIdentifier(for: staticCode) {
                return (identifier, true)
            }
        }

        var code: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(URL(fileURLWithPath: executablePath) as CFURL, [], &code)
        guard createStatus == errSecSuccess, let code else {
            return (nil, createStatus == errSecCSUnsigned)
        }
        var information: CFDictionary?
        let informationStatus = SecCodeCopySigningInformation(
            code, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        )
        if informationStatus == errSecCSUnsigned { return (nil, true) }
        guard informationStatus == errSecSuccess,
              let details = information as? [String: Any] else { return (nil, false) }
        return (details[kSecCodeInfoIdentifier as String] as? String, true)
    }

    private static func signingIdentifier(for code: SecStaticCode) -> String? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let details = information as? [String: Any] else { return nil }
        return details[kSecCodeInfoIdentifier as String] as? String
    }

    static func enclosingApp(of program: ProgramFile) -> (identifier: String?, isGone: Bool) {
        switch program {
        case .found(let path):
            return (appFolder(around: path).flatMap(Bundle.init(url:))?.bundleIdentifier, false)
        case .missing(let launchPath, _):
            guard let launchPath, let folder = appFolder(around: ProgramFile.withoutLinks(launchPath)) else {
                return (nil, false)
            }
            let identifier = Bundle(url: folder)?.bundleIdentifier
            return (identifier, identifier == nil)
        }
    }

    /// nil for a relative path, which comes from a shell or script. macOS asks
    /// in the name of the app that runs those, their responsible process.
    private static func appFolder(around executablePath: String) -> URL? {
        guard executablePath.hasPrefix("/") else { return nil }
        let components = URL(fileURLWithPath: executablePath).pathComponents
        guard let appIndex = components.indices.first(where: {
            components[$0].lowercased().hasSuffix(".app")
        }) else { return nil }
        return URL(fileURLWithPath: NSString.path(withComponents: Array(components[...appIndex])))
    }
}

@MainActor
final class WorkspaceApplicationLifecycle: ApplicationLifecycleManaging {
    private struct ProcessKey: Hashable {
        let processIdentifier: Int32
        let startTime: ProcessStartTime?
        /// Only where the start time is unknown: the path of a running program
        /// can change, when an update takes its file away.
        let executablePath: String?

        init(_ process: ProcessIdentity) {
            processIdentifier = process.processIdentifier
            startTime = process.startTime
            executablePath = process.startTime == nil ? process.program.path : nil
        }
    }

    private let inventory: any ProcessInventoryReading
    private let forceTerminator: any ProcessForceTerminating
    /// Once a helper has been attributed to an affected app, keep recognizing
    /// the same live process even after its responsible main app exits. Birth
    /// time prevents a replacement PID from inheriting the old attribution.
    private var implicatedProcesses = Set<ProcessKey>()

    init(inventory: any ProcessInventoryReading = SystemProcessInventory(),
         forceTerminator: (any ProcessForceTerminating)? = nil) {
        self.inventory = inventory
        self.forceTerminator = forceTerminator ?? SystemProcessForceTerminator()
    }

    func runningProcesses(matching clients: Set<String>) async throws -> [AffectedProcess] {
        let bundleIdentifiers = clients.filter(ClientIdentifier.isBundleIdentifier)
        // As recorded, too: a link may have taken that file's place since.
        let pathClients = Set(clients.filter { $0.hasPrefix("/") }.flatMap { [$0, ProgramFile.withoutLinks($0)] })
        var matches: [Int32: AffectedProcess] = [:]
        let snapshot = try await inventory.snapshot()
        let byProcessIdentifier = Dictionary(snapshot.map { ($0.processIdentifier, $0) }) { first, _ in first }
        implicatedProcesses.formIntersection(snapshot.map(ProcessKey.init))

        for process in snapshot where !process.hasEnded {
            let executablePath = process.program.path
            let running = NSRunningApplication(processIdentifier: process.processIdentifier)
            if !bundleIdentifiers.isEmpty, !process.signingIdentityAvailable {
                throw LifecycleError.processIdentityUnavailable(process.processIdentifier)
            }

            var attributedIdentifiers = Set([
                process.signingIdentifier,
                process.enclosingAppIdentifier,
                running?.bundleIdentifier
            ].compactMap { $0 })
            var attributedProcess = process
            var visited = Set<Int32>()
            while let link = Self.attributionLink(of: attributedProcess) {
                guard visited.insert(attributedProcess.processIdentifier).inserted,
                      !visited.contains(link.processIdentifier) else {
                    throw LifecycleError.responsibilityCycle(process.processIdentifier)
                }
                guard let owner = byProcessIdentifier[link.processIdentifier] else {
                    // macOS reparents an orphan to launchd, so a parent that
                    // exited mid-snapshot ends the chain exactly as the next
                    // snapshot would; failing here would only abort a reset.
                    if case .parent = link { break }
                    // An already-attributed helper must stay affected after
                    // its main app exits. Otherwise the missing owner leaves
                    // the process's relationship to affected apps unknown;
                    // unlike a parent, a stale responsible PID persists.
                    if implicatedProcesses.contains(ProcessKey(process)) { break }
                    throw LifecycleError.responsibleProcessMissing(process.processIdentifier,
                                                                   link.processIdentifier)
                }
                attributedIdentifiers.formUnion([
                    owner.signingIdentifier,
                    owner.enclosingAppIdentifier
                ].compactMap { $0 })
                attributedProcess = owner
            }

            let key = ProcessKey(process)
            let directlyMatches = pathClients.contains(executablePath)
                || !attributedIdentifiers.isDisjoint(with: bundleIdentifiers)
            if directlyMatches { implicatedProcesses.insert(key) }
            let isAffected = implicatedProcesses.contains(key)
            guard isAffected || process.mayBeAffected(clientPaths: pathClients, bundleIdentifiers: bundleIdentifiers)
            else { continue }

            matches[process.processIdentifier] = AffectedProcess(
                processIdentifier: process.processIdentifier,
                name: running?.localizedName ?? URL(fileURLWithPath: executablePath).lastPathComponent,
                executablePath: executablePath,
                canRequestTermination: running != nil
                    && process.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                startTime: process.startTime,
                canForceTerminate: process.startTime != nil
                    && process.userIdentifier == geteuid()
                    && process.processIdentifier > 1
                    && process.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                mayBeUnrelated: !isAffected
            )
        }
        return Self.sorted(matches.values)
    }

    func requestTermination(of processes: [AffectedProcess]) {
        for process in processes where process.canRequestTermination {
            guard process.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let application = NSRunningApplication(processIdentifier: process.processIdentifier),
                  let currentPath = application.executableURL?.path,
                  ProgramFile.withoutLinks(currentPath) == ProgramFile.withoutLinks(process.executablePath)
            else { continue }
            if let startTime = process.startTime {
                guard let current = try? SystemProcessForceTerminator.readIdentity(process.processIdentifier),
                      current.startTime == startTime,
                      current.executablePath == process.executablePath else { continue }
            }
            _ = application.terminate()
        }
    }

    func forceTerminate(_ process: AffectedProcess) throws {
        try forceTerminator.forceTerminate(process)
    }

    /// The next process whose identity a process's TCC requests may carry.
    private enum AttributionLink {
        case responsible(Int32)
        case parent(Int32)

        var processIdentifier: Int32 {
            switch self {
            case .responsible(let processIdentifier), .parent(let processIdentifier):
                return processIdentifier
            }
        }
    }

    private static let launchdProcessIdentifier: Int32 = 1

    private static func attributionLink(of process: ProcessIdentity) -> AttributionLink? {
        switch process.responsibility {
        case .process(let responsible):
            return responsible == process.processIdentifier ? nil : .responsible(responsible)
        case .unreadable(let parent):
            // A child inherits its parent's responsibility unless it opts
            // out, so following the parent can only add affected apps.
            // launchd sets responsibility for the jobs it starts, so the
            // chain carries nothing past it. Without root, a launchd job
            // working for an app (an XPC service) is matched only by its
            // own identity; its client is matched while it runs.
            return parent > launchdProcessIdentifier ? .parent(parent) : nil
        }
    }

    private static func sorted<S: Sequence>(_ processes: S) -> [AffectedProcess] where S.Element == AffectedProcess {
        processes.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.processIdentifier < $1.processIdentifier : order == .orderedAscending
        }
    }
}

/// Descriptions state what failed. Callers add what was or was not reset,
/// because the same check runs during inspection and between resets.
enum LifecycleError: LocalizedError {
    case processInventoryUnavailable(Int32)
    case processInventoryTruncated
    case processInventoryUnstable
    case processPathUnavailable(Int32, Int32)
    case processIdentityReadFailed(Int32, Int32)
    case processIdentityUnavailable(Int32)
    case responsibilityUnavailable
    case responsibilityReadFailed(Int32, Int32)
    case responsibilityCycle(Int32)
    case responsibleProcessMissing(Int32, Int32)

    var errorDescription: String? {
        switch self {
        case .processInventoryUnavailable(let code):
            return "The running-process list could not be read (error \(code))."
        case .processInventoryTruncated:
            return "The running-process list changed too quickly to inspect completely."
        case .processInventoryUnstable:
            return "New processes kept appearing during the safety check."
        case .processPathUnavailable(let processIdentifier, let code):
            return "Process \(processIdentifier) could not be identified safely (error \(code))."
        case .processIdentityReadFailed(let processIdentifier, let code):
            return "Process \(processIdentifier)'s owner could not be identified (error \(code))."
        case .processIdentityUnavailable(let processIdentifier):
            return "Process \(processIdentifier)'s signing identity could not be inspected."
        case .responsibilityUnavailable:
            return "macOS did not provide process-responsibility information."
        case .responsibilityReadFailed(let processIdentifier, let code):
            return "Process \(processIdentifier)'s responsible app could not be identified (error \(code))."
        case .responsibilityCycle(let processIdentifier):
            return "Process \(processIdentifier)'s responsibility chain contains a cycle."
        case .responsibleProcessMissing(let processIdentifier, let responsibleProcessIdentifier):
            return "Process \(processIdentifier)'s responsible app (process \(responsibleProcessIdentifier)) is no longer available to inspect."
        }
    }
}
