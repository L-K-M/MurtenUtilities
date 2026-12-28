import Foundation

struct ResetAllProcessRow: Identifiable {
    struct ID: Hashable {
        let processIdentifier: Int32
        let startTime: ProcessStartTime?
        /// Only where the start time is unknown: the path of a running program
        /// can change, when an update takes its file away.
        let executablePath: String?
    }

    enum State: String {
        case running = "Running"
        case quitRequested = "Quit requested"
        case forceQuitRequested = "Force quit requested"
        case stillRunning = "Still running"
        case exited = "Exited"
        case unverified = "Status unavailable"
    }

    let process: AffectedProcess
    var state: State
    var detail: String?

    var id: ID {
        ID(processIdentifier: process.processIdentifier, startTime: process.startTime,
           executablePath: process.startTime == nil ? process.executablePath : nil)
    }

    var isRunning: Bool { state != .exited && state != .unverified }

    /// What the user should know besides the state, and the whole of it.
    var note: (text: String, explanation: String)? {
        if let detail { return (detail, detail) }
        guard isRunning, process.mayBeUnrelated else { return nil }
        return ("May be unrelated",
                "Its file was deleted or replaced, so it may not be an affected app. It isn't quit automatically.")
    }
}
