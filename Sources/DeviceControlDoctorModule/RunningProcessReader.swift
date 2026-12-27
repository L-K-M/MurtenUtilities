import Darwin
import DoctorCore
import Foundation

/// Reads the running processes. Tests pass their own.
protocol RunningProcessReading: Sendable {
    func read() throws -> [RunningProcess]
}

/// Asks the kernel, the way macOS does before it decides about a file. That
/// needs no permission and starts no other program.
struct RunningProcessReader: RunningProcessReading {
    func read() throws -> [RunningProcess] {
        try processIDs().compactMap(process)
    }

    private func processIDs() throws -> [Int32] {
        // Room for processes that start between the two calls.
        let capacity = Int(proc_listallpids(nil, 0)) + 256
        var ids = [Int32](repeating: 0, count: capacity)
        let count = proc_listallpids(&ids, Int32(capacity * MemoryLayout<Int32>.stride))
        guard count > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // 0 is the kernel, which runs from no file.
        return ids.prefix(Int(count)).filter { $0 > 0 }
    }

    /// nil for a process that has ended or is ending.
    private func process(_ id: Int32) -> RunningProcess? {
        let file = programFile(of: id)

        // The lookup fails for an ending process, too. Reading its state
        // afterwards tells the two apart: by now it is gone or marked.
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
        guard proc_pidinfo(id, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size,
              info.pbsi_flags & UInt32(PROC_FLAG_INEXIT) == 0 else { return nil }

        let name = withUnsafeBytes(of: info.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return RunningProcess(
            id: id, parentID: Int32(bitPattern: info.pbsi_ppid), shortName: name, file: file,
            launchPath: file == .missing ? launchPath(of: id) : nil,
            startedAt: file == .missing ? startDate(of: id) : nil
        )
    }

    private func programFile(of id: Int32) -> RunningProcess.ProgramFile {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        errno = 0
        guard proc_pidpath(id, &path, UInt32(path.count)) <= 0 else { return .found }
        // ENOENT when the file was deleted, ESRCH when its folder was as well.
        return errno == ENOENT || errno == ESRCH ? .missing : .unknown
    }

    /// nil for another user's process, whose arguments aren't readable.
    private func launchPath(of id: Int32) -> String? {
        var query = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0 else { return nil }
        var arguments = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, UInt32(query.count), &arguments, &size, nil, 0) == 0 else { return nil }
        // The number of arguments comes first, then the path.
        let path = arguments.prefix(size).dropFirst(MemoryLayout<Int32>.size).prefix { $0 != 0 }
        return path.isEmpty ? nil : String(decoding: path, as: UTF8.self)
    }

    private func startDate(of id: Int32) -> Date? {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, id]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, UInt32(query.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }
}
