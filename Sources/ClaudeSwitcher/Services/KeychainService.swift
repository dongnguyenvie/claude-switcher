import Foundation
import CryptoKit

/// Claude Code stores its OAuth token in the macOS Keychain under a service
/// name derived from the config dir path:
///   - default `~/.claude` → `Claude Code-credentials` (no suffix)
///   - else → `Claude Code-credentials-<sha256(path)[0..8]>`
///
/// The switcher app swaps `~/.claude.json` and `~/.claude/` between accounts,
/// but without also swapping the keychain entry every account ends up sharing
/// the token from whichever account last logged in — so `/usage` reports the
/// wrong account. This service dumps/restores that entry alongside the file
/// swap so each account's real token rides along.
enum KeychainService {
    static let defaultServiceName = "Claude Code-credentials"

    enum KeychainError: LocalizedError {
        case writeFailed(Int32, String)
        var errorDescription: String? {
            switch self {
            case .writeFailed(let code, let msg):
                return "security add-generic-password exited \(code): \(msg)"
            }
        }
    }

    /// macOS short login name — matches the `acct` field Claude Code writes.
    static var currentUserAccount: String { NSUserName() }

    /// Hashed service name for a given config dir path.
    /// Empty string in → default name (the "no suffix" case).
    static func serviceName(forConfigDir path: String) -> String {
        if path == (NSHomeDirectory() as NSString).appendingPathComponent(".claude") {
            return defaultServiceName
        }
        let digest = SHA256.hash(data: Data(path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return defaultServiceName + "-" + String(hex.prefix(8))
    }

    /// Returns the raw password string, or nil if the entry doesn't exist.
    static func read(service: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-w", "-s", service]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let s = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty ? nil : s
        } catch {
            return nil
        }
    }

    /// Upserts the keychain entry. Passes the value on argv — acceptable for a
    /// local, user-owned process; avoids the password-prompt-pipe dance.
    static func write(service: String, account: String = currentUserAccount, value: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["add-generic-password", "-U", "-s", service, "-a", account, "-w", value]
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw KeychainError.writeFailed(p.terminationStatus, msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
