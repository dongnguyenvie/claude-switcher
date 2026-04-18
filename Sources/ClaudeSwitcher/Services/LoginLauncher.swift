import Foundation
import AppKit

enum LoginLauncherError: LocalizedError {
    case writeFailed(String)
    case openFailed(String)

    var errorDescription: String? {
        switch self {
        case .writeFailed(let m): return "Couldn't prepare login script: \(m)"
        case .openFailed(let m):  return "Couldn't open Terminal: \(m)"
        }
    }
}

enum LoginLauncher {
    static var tmpDir: URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("claude-switcher", isDirectory: true)
    }

    /// Writes a `.command` that runs `claude auth login` then drops into the
    /// interactive `claude` REPL. The REPL step is essential — `auth login`
    /// alone only writes the ~800-byte OAuth blob, while the REPL's first
    /// render populates `.claude.json` to ~22 KB plus `sessions/` and
    /// `settings.json`. We detect that "viable" state from AccountManager and
    /// auto-import; the user can `/exit` the REPL any time after.
    /// Using a `.command` file (vs AppleScript `do script`) sidesteps the
    /// Automation permission prompt that blocks first-run users.
    static func openTerminalForLogin(configDir: URL, slug: String) throws {
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let script = """
        #!/bin/bash
        export CLAUDE_CONFIG_DIR=\(shellSingleQuote(configDir.path))
        echo "Logging into Claude for: $CLAUDE_CONFIG_DIR"
        echo
        if claude auth login; then
          echo
          echo "Logged in. Starting claude once to finish setup."
          echo "Accept any prompts, then type /exit or close this window."
          echo
          exec claude
        else
          status=$?
          echo
          echo "Login exited with status $status. You can close this window or rerun: claude auth login"
        fi
        """

        let file = tmpDir.appendingPathComponent("login-\(slug).command")
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: file.path
            )
        } catch {
            throw LoginLauncherError.writeFailed(error.localizedDescription)
        }

        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open(
            [file],
            withApplicationAt: terminal,
            configuration: cfg
        ) { _, error in
            if error != nil {
                // Fallback: let LaunchServices pick the handler for .command.
                NSWorkspace.shared.open(file)
            }
        }
    }

    private static func shellSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
