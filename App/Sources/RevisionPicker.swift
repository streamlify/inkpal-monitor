import SwiftUI
import MonitorCore

/// Shown in a standalone window (a menu-bar menu can't present a sheet). Lists the latest
/// revisions; picking one starts the deploy watch and closes the window.
struct RevisionPicker: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start deploy watch").font(.headline)
            Text("Pick the revision to observe. Checkpoints fire at the schedule in Settings.")
                .font(.caption).foregroundStyle(.secondary)
            if state.revisionChoices.isEmpty {
                Text("No revisions found.").foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                List(state.revisionChoices, id: \.name) { rev in
                    Button {
                        state.confirmDeployWatch(rev)
                        dismiss()
                    } label: {
                        HStack {
                            Text(rev.name).font(.system(.body, design: .monospaced))
                            Spacer()
                            Text(Self.deployedLabel(rev.deployedAt)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 180)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    static func deployedLabel(_ date: Date?) -> String {
        guard let date else { return "—" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d, HH:mm"; return f.string(from: date)
    }
}
