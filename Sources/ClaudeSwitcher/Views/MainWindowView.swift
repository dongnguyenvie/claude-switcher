import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct MainWindowView: View {
    @EnvironmentObject var manager: AccountManager
    @State private var selection: Account.ID?
    @State private var showSaveSheet = false
    @State private var renameTarget: Account?
    @State private var errorMessage: String?

    @State private var showArchivePicker = false
    @State private var pendingImport: ImportSource?
    @State private var showAddAccountSheet = false

    var body: some View {
        NavigationSplitView {
            AccountListView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let id = selection, let account = manager.accounts.first(where: { $0.id == id }) {
                AccountDetailView(
                    account: account,
                    onRename: { renameTarget = account },
                    onExport: { exportAccount(account) },
                    onError: { errorMessage = $0 }
                )
            } else if manager.accounts.isEmpty {
                FirstRunView(onImport: { showSaveSheet = true })
            } else {
                EmptyDetailView()
            }
        }
        .toolbar(content: toolbarGroup)
        .sheet(isPresented: $showSaveSheet) {
            SaveAccountSheet { name in perform { try manager.save(name: name) } }
        }
        .sheet(item: $renameTarget) { account in
            RenameAccountSheet(account: account) { newName in
                perform { try manager.rename(account, to: newName) }
            }
        }
        .sheet(item: $pendingImport) { src in
            ImportSheet(source: src) { name in runImport(src, as: name) }
        }
        .sheet(isPresented: $showAddAccountSheet) {
            AddAccountSheet { displayName in
                perform { _ = try manager.createAndLogin(displayName: displayName) }
            }
        }
        .fileImporter(
            isPresented: $showArchivePicker,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in handlePicker(result) { pendingImport = .archive($0) } }
        .alert("Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .overlay(alignment: .bottom) {
            if !manager.lastMessage.isEmpty {
                StatusToast(text: manager.lastMessage).padding(.bottom, 12)
            }
        }
    }

    @ToolbarContentBuilder
    private func toolbarGroup() -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showAddAccountSheet = true } label: {
                Label("Add Account", systemImage: "person.badge.plus")
            }
            Button { showSaveSheet = true } label: {
                Label("Save Current", systemImage: "square.and.arrow.down")
            }
            importMenu
            Button { performAsync { try await manager.switchNext() } } label: {
                Label("Next", systemImage: "arrow.right.circle")
            }.disabled(manager.accounts.isEmpty || manager.isBusy)
            Button { perform { try manager.syncSessions() } } label: {
                Label("Sync Sessions", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { manager.refreshAllUsage() } label: {
                Label("Check Usage", systemImage: "gauge.with.dots.needle.67percent")
            }.disabled(manager.accounts.isEmpty)
            Button { manager.refresh() } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
    }

    private var importMenu: some View {
        Menu {
            Button {
                showArchivePicker = true
            } label: {
                Label("From archive (.zip)…", systemImage: "doc.zipper")
            }
            Button {
                pickExternalDirectory()
            } label: {
                Label("From external directory…", systemImage: "folder")
            }
            if !manager.externalSources.isEmpty {
                Divider()
                Section("Detected external apps") {
                    ForEach(manager.externalSources) { src in
                        Button {
                            pendingImport = .external(src)
                        } label: {
                            Label(".claude-\(src.variant)", systemImage: "shippingbox")
                        }
                    }
                }
            }
        } label: {
            Label("Import", systemImage: "tray.and.arrow.down")
        }
    }

    // MARK: - Actions

    private func handlePicker(_ result: Result<[URL], Error>, _ assign: (URL) -> Void) {
        switch result {
        case .success(let urls):
            if let url = urls.first { assign(url) }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    private func runImport(_ src: ImportSource, as name: String) {
        perform {
            switch src {
            case .external(let s):  try manager.importFromExternal(s, as: name)
            case .directory(let u): try manager.importFromDirectory(u, as: name)
            case .archive(let u):   try manager.importFromArchive(u, as: name)
            }
        }
    }

    private func pickExternalDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.title = "Choose Claude directory"
        panel.message = "Pick a .claude (or .claude-*) directory to import."
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingImport = .directory(url)
    }

    private func exportAccount(_ account: Account) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(account.name).zip"
        panel.title = "Export \(account.name)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { try manager.exportToArchive(account, destination: url) }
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

struct EmptyDetailView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 56)).foregroundStyle(.secondary)
            Text("Select an account").font(.title3).bold()
            Text("Pick an account on the left, or save the current one.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusToast: View {
    let text: String
    var body: some View {
        Text(text).font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.secondary.opacity(0.3)))
    }
}
