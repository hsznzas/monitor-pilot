import SwiftUI

/// "App version & updates" box for the Overview tab.
struct UpdateBox: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        GroupBox("App version & updates") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("Monitor Pilot \(updater.current)").font(.headline)
                    statusText
                    Spacer()
                    actionButton
                }
                if updater.updateAvailable, let r = updater.latest, !r.notes.isEmpty {
                    Text("What's new in \(r.version)").font(.caption.bold())
                    Text(r.notes).font(.caption).foregroundStyle(.secondary).lineLimit(8).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Check for updates automatically", isOn: $updater.autoCheck)
                Toggle("Install updates automatically", isOn: $updater.autoInstall).disabled(!updater.autoCheck)
                if let t = updater.lastCheck {
                    Text("Last checked \(t.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    @ViewBuilder private var statusText: some View {
        switch updater.phase {
        case .checking: ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary)
        case .upToDate: Label("Up to date", systemImage: "checkmark.circle").foregroundStyle(.green)
        case .available: Label("Version \(updater.latest?.version ?? "") is ready", systemImage: "arrow.down.circle").foregroundStyle(.blue)
        case .working(let s): ProgressView().controlSize(.small); Text(s).foregroundStyle(.secondary)
        case .failed(let s): Text(s).foregroundStyle(.red).font(.caption).lineLimit(3)
        case .idle: EmptyView()
        }
    }

    @ViewBuilder private var actionButton: some View {
        if updater.updateAvailable {
            Button("Update now") { Task { await updater.install() } }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)
        } else {
            Button("Check now") { Task { await updater.check() } }
                .disabled(isWorking || updater.phase == .checking)
        }
    }

    private var isWorking: Bool { if case .working = updater.phase { return true } else { return false } }
}

/// Small strip for the menu bar panel, shown only when an update is waiting.
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if updater.updateAvailable, let r = updater.latest {
            HStack {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                if case .working(let s) = updater.phase {
                    Text(s).font(.caption)
                } else {
                    Text("Version \(r.version) is ready").font(.caption)
                }
                Spacer()
                Button("Update") { Task { await updater.install() } }
                    .controlSize(.small)
                    .disabled({ if case .working = updater.phase { return true } else { return false } }())
            }
            Divider()
        }
    }
}
