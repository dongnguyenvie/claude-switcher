import SwiftUI
import AppKit

struct MenuBarContent: View {
    @EnvironmentObject var manager: AccountManager
    @State private var showSaveSheet = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Divider()
            accountsList
            Divider()
            actions
        }
        .padding(12)
        .frame(width: 280)
        .onAppear { manager.refresh() }
        .sheet(isPresented: $showSaveSheet) {
            SaveAccountSheet { name in
                perform { try manager.save(name: name) }
            }
        }
        .alert("Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Claude Switcher").font(.caption).foregroundStyle(.secondary)
                Text(manager.currentAccountName ?? "No active account")
                    .font(.body).bold()
            }
            Spacer()
        }
    }

    private var accountsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            if manager.accounts.isEmpty {
                emptyState
            } else {
                ForEach(manager.accounts) { account in
                    Button {
                        performAsync { try await manager.switchTo(account) }
                    } label: {
                        HStack {
                            Image(systemName: account.name == manager.currentAccountName
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(account.name == manager.currentAccountName ? .green : .secondary)
                            Text(account.name)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 3)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if manager.hasActiveConfig {
            VStack(alignment: .leading, spacing: 6) {
                Text("No saved accounts yet.")
                    .font(.callout).foregroundStyle(.secondary)
                Button {
                    showSaveSheet = true
                } label: {
                    HStack {
                        Image(systemName: "square.and.arrow.down")
                        Text("Import current account")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("No active session.").font(.callout).foregroundStyle(.secondary)
                Text("Run `claude login` first.").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 4) {
            menuButton("Save current as…", icon: "square.and.arrow.down") { showSaveSheet = true }
            menuButton("Switch to next", icon: "arrow.right.circle") {
                performAsync { try await manager.switchNext() }
            }
            .disabled(manager.accounts.isEmpty || manager.isBusy)
            menuButton("Sync sessions", icon: "arrow.triangle.2.circlepath") {
                perform { try manager.syncSessions() }
            }
            Divider().padding(.vertical, 2)
            menuButton("Open window", icon: "macwindow") {
                NSApp.activate(ignoringOtherApps: true)
                for w in NSApp.windows where w.canBecomeMain { w.makeKeyAndOrderFront(nil) }
            }
            menuButton("Quit", icon: "power") { NSApp.terminate(nil) }
        }
    }

    private func menuButton(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon).frame(width: 18)
                Text(title)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { errorMessage = error.localizedDescription }
    }

    private func performAsync(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() }
            catch { errorMessage = error.localizedDescription }
        }
    }
}
