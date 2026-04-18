import SwiftUI

struct AccountDetailView: View {
    @EnvironmentObject var manager: AccountManager
    let account: Account
    let onRename: () -> Void
    let onExport: () -> Void
    let onError: (String) -> Void

    @State private var confirmRemove = false
    @State private var confirmDeactivate = false

    private var isCurrent: Bool { account.name == manager.currentAccountName }
    private var isRefreshingUsage: Bool { manager.refreshingUsage.contains(account.name) }
    private var usage: UsageInfo? { manager.usageByAccount[account.name] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                infoCard
                usageCard
                AliasCardView(account: account)
                actionBar
            }
            .padding(24)
        }
        .confirmationDialog(
            "Deactivate '\(account.name)'?",
            isPresented: $confirmDeactivate,
            titleVisibility: .visible
        ) {
            Button("Deactivate", role: .destructive) {
                perform { try manager.deactivate() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Clears ~/.claude.json and ~/.claude. Current session state will be saved back to this slot first.")
        }
        .confirmationDialog(
            "Remove account '\(account.name)'?",
            isPresented: $confirmRemove,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                perform { try manager.remove(account) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This deletes the saved config and home dir copy. Cannot be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(isCurrent ? .green : .secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.name).font(.title2).bold()
                if isCurrent {
                    Label("Currently active", systemImage: "checkmark.seal.fill")
                        .font(.caption).foregroundStyle(.green)
                } else {
                    Text("Inactive").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow("Config", account.jsonPath.path)
            infoRow("Home Dir", account.dirPath.path)
            if let date = account.modifiedAt {
                infoRow("Last Saved", date.formatted(date: .long, time: .standard))
            }
            infoRow("Config Size", ByteCountFormatter.string(fromByteCount: account.sizeBytes, countStyle: .file))
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(value).font(.callout).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Usage").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    manager.refreshUsage(for: account)
                } label: {
                    if isRefreshingUsage {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .disabled(isRefreshingUsage)
            }
            if let u = usage {
                if let s = u.session { usageRow("Session", s) }
                if let w = u.week { usageRow("Week", w) }
                if let err = u.errorMessage, !u.hasAny {
                    Text(err).font(.caption).foregroundStyle(.orange)
                }
                Text("Updated \(u.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text(isRefreshingUsage ? "Checking…" : "No usage data yet. Click Refresh.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func usageRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Text(value).font(.callout).textSelection(.enabled)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            if isCurrent {
                Button(role: .destructive) { confirmDeactivate = true } label: {
                    Label("Deactivate", systemImage: "power.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button {
                    performAsync { try await manager.switchTo(account) }
                } label: {
                    HStack {
                        if manager.isBusy {
                            ProgressView().controlSize(.small)
                            Text("Activating…")
                        } else {
                            Label("Activate", systemImage: "arrow.left.arrow.right")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(manager.isBusy)
            }

            Button(action: onRename) {
                Label("Rename", systemImage: "pencil")
            }
            .controlSize(.large)

            Button(action: onExport) {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .controlSize(.large)

            Button(role: .destructive) { confirmRemove = true } label: {
                Label("Remove", systemImage: "trash")
            }
            .controlSize(.large)
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { onError(error.localizedDescription) }
    }

    private func performAsync(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() }
            catch { onError(error.localizedDescription) }
        }
    }
}
