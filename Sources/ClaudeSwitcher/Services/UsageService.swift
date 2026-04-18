import Foundation
import Darwin

enum UsageError: LocalizedError {
    case claudeNotFound
    case ptyFailed
    case timedOut
    case notLoggedIn

    var errorDescription: String? {
        switch self {
        case .claudeNotFound: return "`claude` CLI not found in PATH. Install Claude Code first."
        case .ptyFailed: return "Failed to open pseudo-terminal."
        case .timedOut: return "`claude /usage` timed out."
        case .notLoggedIn: return "Account not logged in. Run `CLAUDE_CONFIG_DIR=~/.claude-<name> claude /login` in this slot first."
        }
    }
}

struct UsageService {
    private let fm = FileManager.default
    private let backupDir: URL

    init(backupDir: URL) {
        self.backupDir = backupDir
    }

    func cachedUsage(for name: String) -> UsageInfo? {
        let url = backupDir.appendingPathComponent("\(name).usage.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.iso.decode(UsageInfo.self, from: data)
    }

    func writeUsage(_ info: UsageInfo, for name: String) {
        let url = backupDir.appendingPathComponent("\(name).usage.json")
        if let data = try? JSONEncoder.iso.encode(info) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    // Runs `claude /usage` against the account's native CLAUDE_CONFIG_DIR.
    // Claude Code binds OAuth tokens in the macOS Keychain using a hash of the
    // config dir path, so we must run against the user's real `~/.claude-<name>`
    // directory (which has the matching keychain entry). Copied slot dirs under
    // `~/.claude-accounts/` carry no credentials.
    func fetchUsage(for account: Account) throws -> UsageInfo {
        guard let claudePath = locateClaude() else { throw UsageError.claudeNotFound }
        let cfgDir = nativeConfigDir(for: account)
        let raw = try runInPTY(command: claudePath, args: ["/usage"], configDir: cfgDir)
        return parse(output: raw)
    }

    // Prefer `~/.claude-<name>` (or `~/.claude` when name == "claude"), since
    // it's the dir the user originally authed against and thus owns the keychain
    // item. Falls back to the saved slot dir, which won't have valid creds.
    private func nativeConfigDir(for account: Account) -> String {
        let home = NSHomeDirectory()
        let candidate = "\(home)/.claude-\(account.name)"
        if fm.fileExists(atPath: candidate) { return candidate }
        let liveClaude = "\(home)/.claude"
        if account.name == "claude" || account.name == "default",
           fm.fileExists(atPath: liveClaude) {
            return liveClaude
        }
        return account.dirPath.path
    }

    // MARK: - PTY plumbing

    private func runInPTY(command: String, args: [String], configDir: String) throws -> String {
        var master: Int32 = -1
        var slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { throw UsageError.ptyFailed }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        p.standardInput = slaveHandle
        p.standardOutput = slaveHandle
        p.standardError = slaveHandle

        var env = ProcessInfo.processInfo.environment
        env["CLAUDE_CONFIG_DIR"] = configDir
        env["TERM"] = "xterm-256color"
        if env["PATH"] == nil {
            env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"
        }
        p.environment = env

        try p.run()
        close(slave)

        var flags = fcntl(master, F_GETFL, 0)
        flags |= O_NONBLOCK
        _ = fcntl(master, F_SETFL, flags)

        var buffer = Data()
        let deadline = Date().addingTimeInterval(25)
        var escSent = false
        var trustSent = false

        while Date() < deadline {
            if !p.isRunning { break }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let n = read(master, &chunk, chunk.count)
            if n > 0 {
                buffer.append(chunk, count: n)
                let s = String(data: buffer, encoding: .utf8) ?? ""

                if !trustSent,
                   s.contains("Enter") && s.contains("confirm")
                   && (s.contains("trust") || s.contains("Trust")) {
                    usleep(250_000)
                    var cr: UInt8 = 0x0D
                    _ = write(master, &cr, 1)
                    trustSent = true
                    usleep(500_000)
                    continue
                }

                if !escSent, s.contains("% used") || s.contains("Resets") {
                    var esc: UInt8 = 0x1B
                    _ = write(master, &esc, 1)
                    escSent = true
                    usleep(500_000)
                    break
                }
            } else if n == 0 {
                break
            } else {
                usleep(100_000)
            }
        }

        p.terminate()
        let killDeadline = Date().addingTimeInterval(2)
        while p.isRunning, Date() < killDeadline { usleep(50_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }

        close(master)

        return String(data: buffer, encoding: .utf8) ?? ""
    }

    private func locateClaude() -> String? {
        let candidates = [
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(NSHomeDirectory())/.local/bin/claude",
            "\(NSHomeDirectory())/.nvm/versions/node/current/bin/claude"
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) { return c }
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                let c = "\(dir)/claude"
                if fm.isExecutableFile(atPath: c) { return c }
            }
        }
        return nil
    }

    // MARK: - Parser — tolerant of claude's shifting terminal output.

    func parse(output: String) -> UsageInfo {
        let stripped = clean(output)
        var info = UsageInfo(session: nil, week: nil, updatedAt: Date(), errorMessage: nil)
        info.session = extract(near: "Current session", in: stripped)
        info.week = extract(near: "Current week", in: stripped)
        if info.week == nil {
            if let m = firstMatch(
                pattern: #"(\d+)%\s+of\s+your\s+weekly\s+limit[^\n]*?resets\s+([^\n]+)"#,
                in: stripped, caseInsensitive: true
            ), m.count >= 3 {
                info.week = "\(m[1])% — Resets \(m[2].trimmingCharacters(in: .whitespaces))"
            }
        }
        if !info.hasAny {
            let snippet = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            if snippet.localizedCaseInsensitiveContains("Not logged in")
                || snippet.localizedCaseInsensitiveContains("Run /login") {
                info.errorMessage = "Not logged in for this slot. Run `CLAUDE_CONFIG_DIR=~/.claude-<name> claude /login` once so keychain has its creds."
            } else if snippet.isEmpty {
                info.errorMessage = "No output from `claude`. Is this account logged in?"
            } else {
                info.errorMessage = "Could not parse `claude /usage` output."
            }
        }
        return info
    }

    private func extract(near label: String, in text: String) -> String? {
        guard let r = text.range(of: label) else { return nil }
        let window = String(text[r.upperBound...].prefix(600))
        let pct = firstMatch(pattern: #"(\d+)%\s*used"#, in: window).flatMap { $0.count >= 2 ? $0[1] : nil }
        let reset = firstMatch(pattern: #"Resets\s+([^\n]+?)\s{2,}"#, in: window).flatMap { $0.count >= 2 ? $0[1] : nil }
            ?? firstMatch(pattern: #"Resets\s+([^\n]+)"#, in: window).flatMap { $0.count >= 2 ? $0[1] : nil }
        guard pct != nil || reset != nil else { return nil }
        let left = pct.map { "\($0)% used" } ?? "— usage"
        let right = reset.map { "Resets \($0.trimmingCharacters(in: .whitespaces))" } ?? ""
        return right.isEmpty ? left : "\(left) · \(right)"
    }

    private func firstMatch(pattern: String, in text: String, caseInsensitive: Bool = false) -> [String]? {
        var opts: NSRegularExpression.Options = [.dotMatchesLineSeparators]
        if caseInsensitive { opts.insert(.caseInsensitive) }
        guard let rx = try? NSRegularExpression(pattern: pattern, options: opts),
              let m = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { idx -> String in
            guard let r = Range(m.range(at: idx), in: text) else { return "" }
            return String(text[r])
        }
    }

    // Strip ANSI CSI/OSC sequences and squash terminal cursor-move artifacts.
    private func clean(_ s: String) -> String {
        let csi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]")
        let osc = try! NSRegularExpression(pattern: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)")
        let other = try! NSRegularExpression(pattern: "\u{1B}[()][AB012]")
        var out = csi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        out = osc.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        out = other.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        out = out.replacingOccurrences(of: "\r", with: "\n")
        // collapse runs of whitespace on same line
        out = out.replacingOccurrences(of: "\u{00}", with: "")
        return out
    }
}

private extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
}
private extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
