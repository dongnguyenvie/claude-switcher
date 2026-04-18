import SwiftUI
import AppKit

struct AliasCardView: View {
    let account: Account
    @State private var installed: Bool = false
    @State private var nativeDirExists: Bool = false
    @State private var errorMsg: String?
    @State private var justCopied: Bool = false

    private var aliasLine: String { AliasService.aliasLine(for: account.name) }
    private var shellSafe: Bool { AliasService.isShellSafe(account.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Terminal Alias").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if installed {
                    Label("Installed", systemImage: "checkmark.seal.fill")
                        .font(.caption).foregroundStyle(.green)
                }
            }

            Text(aliasLine)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2).truncationMode(.middle)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

            if !shellSafe {
                warn("Account name has chars unsafe for a shell alias. Rename to letters/digits/- only.")
            } else if !nativeDirExists {
                warn("~/.claude-\(account.name) doesn't exist yet. Log in there first (Add Account) or alias call will fail.")
            }

            HStack(spacing: 8) {
                Button(justCopied ? "Copied" : "Copy line") { copy() }
                    .controlSize(.small)

                if installed {
                    Button("Remove from ~/.zshrc") { toggle(install: false) }
                        .controlSize(.small)
                } else {
                    Button("Install in ~/.zshrc") { toggle(install: true) }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(!shellSafe)
                }
                Spacer()
            }

            if let e = errorMsg {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            Text("Then `source ~/.zshrc` or open a new terminal. Invoke with `\(AliasService.aliasName(for: account.name))`.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .onAppear(perform: refresh)
        .onChange(of: account.name) { _ in refresh() }
    }

    private func warn(_ msg: String) -> some View {
        Label(msg, systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func refresh() {
        installed = AliasService.isInstalled(for: account.name)
        let candidate = (NSHomeDirectory() as NSString).appendingPathComponent(".claude-\(account.name)")
        nativeDirExists = FileManager.default.fileExists(atPath: candidate)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(aliasLine, forType: .string)
        justCopied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            justCopied = false
        }
    }

    private func toggle(install: Bool) {
        do {
            if install { try AliasService.install(for: account.name) }
            else { try AliasService.uninstall(for: account.name) }
            errorMsg = nil
            refresh()
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}
