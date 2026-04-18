#!/usr/bin/env swift
// Live smoke test for UsageService.fetchUsage:
//   swift scripts/test-usage-live.swift
// Mirrors the in-app pipeline: open pty, run `claude /usage` against the
// user's real $HOME, parse result.

import Foundation
import Darwin

func locateClaude() -> String? {
    let fm = FileManager.default
    let candidates = [
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
        "\(NSHomeDirectory())/.local/bin/claude"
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

guard let cmd = locateClaude() else { fatalError("claude not found") }
print("using: \(cmd)")

var master: Int32 = -1
var slave: Int32 = -1
guard openpty(&master, &slave, nil, nil, nil) == 0 else { fatalError("openpty") }

let home = NSHomeDirectory()
let cfg = CommandLine.arguments.dropFirst().first ?? "\(home)/.claude-capybara"
print("CLAUDE_CONFIG_DIR: \(cfg)")

let p = Process()
p.executableURL = URL(fileURLWithPath: cmd)
p.arguments = ["/usage"]
p.currentDirectoryURL = URL(fileURLWithPath: home)
let slaveH = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
p.standardInput = slaveH
p.standardOutput = slaveH
p.standardError = slaveH
var env = ProcessInfo.processInfo.environment
env["CLAUDE_CONFIG_DIR"] = cfg
env["TERM"] = "xterm-256color"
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
let killDL = Date().addingTimeInterval(2)
while p.isRunning, Date() < killDL { usleep(50_000) }
if p.isRunning { kill(p.processIdentifier, SIGKILL) }
close(master)

let raw = String(data: buffer, encoding: .utf8) ?? ""
try raw.write(toFile: "/tmp/claude-usage-live.txt", atomically: true, encoding: .utf8)
print("captured \(buffer.count) bytes → /tmp/claude-usage-live.txt")

// reuse parse from test-usage-parse
func clean(_ s: String) -> String {
    let csi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]")
    let osc = try! NSRegularExpression(pattern: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)")
    let other = try! NSRegularExpression(pattern: "\u{1B}[()][AB012]")
    var out = csi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    out = osc.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
    out = other.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
    out = out.replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{00}", with: "")
    return out
}
func firstMatch(pattern: String, in text: String) -> [String]? {
    guard let rx = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
          let m = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<m.numberOfRanges).map { i -> String in
        guard let r = Range(m.range(at: i), in: text) else { return "" }
        return String(text[r])
    }
}
func extract(near label: String, in text: String) -> String? {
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
let cleaned = clean(raw)
print("session: \(extract(near: "Current session", in: cleaned) ?? "(nil)")")
print("week:    \(extract(near: "Current week", in: cleaned) ?? "(nil)")")
