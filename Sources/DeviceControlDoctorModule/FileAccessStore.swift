import AppKit
import Combine
import DoctorCore

/// The File Access window's state: the programs macOS can't identify, and the
/// last time it was asked to look the permissions up again.
@MainActor final class FileAccessStore: ObservableObject {
    enum Request: Equatable {
        case sent(Date)
        case failed(UInt32)
    }

    @Published private(set) var report: FileAccessReport?
    /// Why the running programs couldn't be read.
    @Published private(set) var failure: String?
    @Published private(set) var request: Request?

    private let reader: any RunningProcessReading
    private let appName: (Int32) -> String?
    private let requestRecheck: () -> UInt32
    private let now: () -> Date
    private var isChecking = false

    /// False until a first check has ended. Before that, nothing says whether
    /// programs have to be restarted first.
    var canAskForRecheck: Bool { report != nil || failure != nil }

    init(reader: any RunningProcessReading = RunningProcessReader(),
         appName: @escaping (Int32) -> String? = { NSRunningApplication(processIdentifier: $0)?.localizedName },
         requestRecheck: @escaping () -> UInt32 = PermissionRecheck.request,
         now: @escaping () -> Date = Date.init) {
        self.reader = reader
        self.appName = appName
        self.requestRecheck = requestRecheck
        self.now = now
    }

    /// Only reads.
    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }

        let reader = self.reader
        do {
            let processes = try await Task.detached(priority: .userInitiated) { try reader.read() }.value
            let current = FileAccessReport(processes: processes, checkedAt: now(), appName: appName)
            // The last request was about other programs than the ones now listed.
            if current.programs != report?.programs { request = nil }
            report = current
            failure = nil
        } catch {
            // An old list would look like the current state.
            report = nil
            failure = error.localizedDescription
        }
    }

    /// Called only by the button. See `PermissionRecheck` for the reason.
    func askForRecheck() {
        let status = requestRecheck()
        request = status == 0 ? .sent(now()) : .failed(status)
    }
}
