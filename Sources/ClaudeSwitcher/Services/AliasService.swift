import Foundation

/// Installs shell aliases of the form:
///     alias claude-<name>='CLAUDE_CONFIG_DIR=~/.claude-<name> claude'
/// into the user's ~/.zshrc so they can invoke a specific account from any
/// terminal without switching the live ~/.claude config. Lines are tagged with
/// a marker comment so we can detect/remove them idempotently.
enum AliasService {
    static let marker = "# claude-switcher"

    static func rcFile() -> URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".zshrc")
    }

    static func aliasName(for account: String) -> String {
        "claude-\(account)"
    }

    static func aliasLine(for account: String) -> String {
        "alias \(aliasName(for: account))='CLAUDE_CONFIG_DIR=~/.claude-\(account) claude'  \(marker)"
    }

    /// Alias names can only contain letters, digits, hyphens, underscores.
    /// Anything else (spaces, dots, emoji) produces a broken shell alias.
    static func isShellSafe(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { c in
            c.isLetter || c.isNumber || c == "-" || c == "_"
        }
    }

    static func isInstalled(for account: String) -> Bool {
        let rc = rcFile()
        guard let content = try? String(contentsOf: rc, encoding: .utf8) else { return false }
        let needle = "alias \(aliasName(for: account))="
        return content.split(separator: "\n", omittingEmptySubsequences: false).contains {
            $0.contains(needle) && $0.contains(marker)
        }
    }

    static func install(for account: String) throws {
        if isInstalled(for: account) { return }
        let rc = rcFile()
        var content = (try? String(contentsOf: rc, encoding: .utf8)) ?? ""
        if !content.isEmpty && !content.hasSuffix("\n") { content += "\n" }
        content += aliasLine(for: account) + "\n"
        try content.write(to: rc, atomically: true, encoding: .utf8)
    }

    static func uninstall(for account: String) throws {
        let rc = rcFile()
        guard let content = try? String(contentsOf: rc, encoding: .utf8) else { return }
        let needle = "alias \(aliasName(for: account))="
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { !($0.contains(needle) && $0.contains(marker)) }
        let newContent = kept.joined(separator: "\n")
        try newContent.write(to: rc, atomically: true, encoding: .utf8)
    }
}
