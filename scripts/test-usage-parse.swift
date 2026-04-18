#!/usr/bin/env swift
// Standalone test: feed a saved claude /usage raw output into the parser.
// Run: swift scripts/test-usage-parse.swift /tmp/claude-usage-raw.txt

import Foundation

func clean(_ s: String) -> String {
    let csi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]")
    let osc = try! NSRegularExpression(pattern: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)")
    let other = try! NSRegularExpression(pattern: "\u{1B}[()][AB012]")
    var out = csi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    out = osc.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
    out = other.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
    out = out.replacingOccurrences(of: "\r", with: "\n")
    out = out.replacingOccurrences(of: "\u{00}", with: "")
    return out
}

func firstMatch(pattern: String, in text: String, ci: Bool = false) -> [String]? {
    var opts: NSRegularExpression.Options = [.dotMatchesLineSeparators]
    if ci { opts.insert(.caseInsensitive) }
    guard let rx = try? NSRegularExpression(pattern: pattern, options: opts),
          let m = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<m.numberOfRanges).map { idx -> String in
        guard let r = Range(m.range(at: idx), in: text) else { return "" }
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

let path = CommandLine.arguments.dropFirst().first ?? "/tmp/claude-usage-raw.txt"
let raw = try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
let cleaned = clean(raw)

print("--- cleaned (first 800 chars) ---")
print(String(cleaned.prefix(800)))
print("--- session ---")
print(extract(near: "Current session", in: cleaned) ?? "(nil)")
print("--- week ---")
print(extract(near: "Current week", in: cleaned) ?? "(nil)")
