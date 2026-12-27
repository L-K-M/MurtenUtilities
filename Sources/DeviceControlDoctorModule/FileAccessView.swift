import DoctorCore
import SwiftUI

/// For a permission that is on while macOS still refuses files or drives.
struct FileAccessView: View {
    @EnvironmentObject private var fileAccess: FileAccessStore
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        Form {
            Section("Programs to restart") {
                programs
                checkStatus
            }
            Section("Permissions") {
                recheck
            }
        }
        .formStyle(.grouped)
        .navigationTitle("File Access")
        .tint(DoctorStyle.accent)
        .frame(minWidth: 500, idealWidth: 560, minHeight: 320, idealHeight: 500)
        .task { await fileAccess.check() }
        // A restarted program drops off the list when you come back.
        .onChange(of: controlActiveState) { _, state in
            guard state == .key else { return }
            Task { await fileAccess.check() }
        }
    }

    // MARK: - Programs

    @ViewBuilder private var programs: some View {
        if let failure = fileAccess.failure {
            Label("The running programs couldn’t be read. \(failure)", systemImage: "exclamationmark.triangle")
        } else if let report = fileAccess.report {
            if report.programs.isEmpty {
                Text(report.uncheckedCount == 0
                    ? "None. macOS can identify every program that is running."
                    : "None found among the programs that could be checked.")
            } else {
                Text("macOS can’t identify these programs, because their files were deleted or replaced while they were running. It can then refuse files to them and to everything the same app started.")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(report.programs) { UnidentifiedProgramRow(program: $0) }
                Text("Quit each program and open it again, or restart the app that started it. If you don’t recognize one, restart your Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Checking the running programs…").foregroundStyle(.secondary)
        }
    }

    private var checkStatus: some View {
        HStack {
            if let report = fileAccess.report {
                Text(summary(of: report)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Check Again") { Task { await fileAccess.check() } }
        }
    }

    private func summary(of report: FileAccessReport) -> String {
        let checked = report.identifiedCount + report.programs.count
        let time = report.checkedAt.formatted(date: .omitted, time: .shortened)
        let summary = "Checked \(checked.formatted()) programs at \(time)"
        guard report.uncheckedCount > 0 else { return summary }
        return summary + ", couldn’t check \(report.uncheckedCount.formatted())"
    }

    // MARK: - Permissions

    @ViewBuilder private var recheck: some View {
        Text("If a permission is on but files are still refused, macOS may be using an old answer. It can look every permission up again. That doesn’t change any of them.")
            .fixedSize(horizontal: false, vertical: true)
        if fileAccess.report?.programs.isEmpty == false {
            Label("Restart the programs above first, or files can be refused again.", systemImage: "exclamationmark.triangle")
        }
        HStack {
            if let request = fileAccess.request {
                Text(outcome(of: request)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Ask macOS to Check Again") {
                fileAccess.askForRecheck()
                guard let request = fileAccess.request else { return }
                // VoiceOver stays on the button and would not read the new text.
                AccessibilityNotification.Announcement(outcome(of: request)).post()
            }
            .disabled(!fileAccess.canAskForRecheck)
        }
    }

    private func outcome(of request: FileAccessStore.Request) -> String {
        switch request {
        case .sent(let date):
            "Asked at \(date.formatted(date: .omitted, time: .standard)). Try the file again."
        case .failed(let status):
            "macOS didn’t take the request (error \(status))."
        }
    }
}
