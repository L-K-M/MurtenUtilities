import DoctorCore
import SwiftUI

struct UnidentifiedProgramRow: View {
    let program: UnidentifiedProgram

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(program.name).font(.body.weight(.medium))
                Spacer()
                Text("Process \(String(program.id))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !origin.isEmpty {
                Text(origin).font(.callout).foregroundStyle(.secondary)
            }
            if let path = program.launchPath {
                Text(path)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 2)
    }

    private var origin: String {
        let started = program.startedAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
        switch (started, program.startedBy) {
        case (let started?, let app?): return "Started \(started) by \(app)"
        case (let started?, nil): return "Started \(started)"
        case (nil, let app?): return "Started by \(app)"
        case (nil, nil): return ""
        }
    }
}
