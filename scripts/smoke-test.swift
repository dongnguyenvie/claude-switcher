#!/usr/bin/env swift
// Manual round-trip smoke test. Run from repo root:
//   swift scripts/smoke-test.swift
// Does not touch real ~/.claude-accounts — uses a temp sandbox.

import Foundation

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser

// Sandbox
let sandbox = fm.temporaryDirectory.appendingPathComponent("cs-smoke-\(UUID().uuidString)")
try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: sandbox) }

let backupDir = sandbox.appendingPathComponent(".claude-accounts")
try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

// Build a fake external dir in the sandbox mimicking ~/.claude-phoenix
let fakeExternal = sandbox.appendingPathComponent(".claude-phoenix")
try fm.createDirectory(at: fakeExternal, withIntermediateDirectories: true)
try #"{ "ok": true }"#.write(
    to: fakeExternal.appendingPathComponent(".claude.json"),
    atomically: true, encoding: .utf8)
let projects = fakeExternal.appendingPathComponent("projects")
try fm.createDirectory(at: projects, withIntermediateDirectories: true)
try "session-data".write(
    to: projects.appendingPathComponent("sample.jsonl"),
    atomically: true, encoding: .utf8)
try "theme=dark".write(
    to: fakeExternal.appendingPathComponent("settings.json"),
    atomically: true, encoding: .utf8)

// --- Simulate external import (mirrors ImportExportService.importFromExternal) ---
func importExternal(source: URL, as name: String) throws {
    let config = source.appendingPathComponent(".claude.json")
    let jsonDest = backupDir.appendingPathComponent("\(name).json")
    let dirDest = backupDir.appendingPathComponent("\(name)-dir")
    try fm.copyItem(at: config, to: jsonDest)
    try fm.createDirectory(at: dirDest, withIntermediateDirectories: true)
    for item in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        where item.lastPathComponent != ".claude.json" {
        try fm.copyItem(at: item, to: dirDest.appendingPathComponent(item.lastPathComponent))
    }
}

try importExternal(source: fakeExternal, as: "phoenix")

let importedJson = backupDir.appendingPathComponent("phoenix.json")
let importedDir = backupDir.appendingPathComponent("phoenix-dir")
assert(fm.fileExists(atPath: importedJson.path), "json missing")
assert(fm.fileExists(atPath: importedDir.appendingPathComponent("projects/sample.jsonl").path))
assert(fm.fileExists(atPath: importedDir.appendingPathComponent("settings.json").path))
assert(!fm.fileExists(atPath: importedDir.appendingPathComponent(".claude.json").path),
       "internal .claude.json should have been stripped")
print("✅ external import OK")

// --- Simulate zip export+import ---
func zipExport(name: String, to archive: URL) throws {
    let stage = sandbox.appendingPathComponent("stage-\(UUID().uuidString)")
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    try fm.copyItem(
        at: backupDir.appendingPathComponent("\(name).json"),
        to: stage.appendingPathComponent("config.json"))
    let homeStage = stage.appendingPathComponent("home")
    try fm.createDirectory(at: homeStage, withIntermediateDirectories: true)
    for item in try fm.contentsOfDirectory(at: backupDir.appendingPathComponent("\(name)-dir"), includingPropertiesForKeys: nil) {
        try fm.copyItem(at: item, to: homeStage.appendingPathComponent(item.lastPathComponent))
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    p.arguments = ["-r", "-q", "-y", archive.path, "."]
    p.currentDirectoryURL = stage
    try p.run(); p.waitUntilExit()
    assert(p.terminationStatus == 0)
}

func zipImport(archive: URL, as name: String) throws {
    let stage = sandbox.appendingPathComponent("unstage-\(UUID().uuidString)")
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    p.arguments = ["-q", "-o", archive.path, "-d", stage.path]
    try p.run(); p.waitUntilExit()
    assert(p.terminationStatus == 0)
    try fm.copyItem(
        at: stage.appendingPathComponent("config.json"),
        to: backupDir.appendingPathComponent("\(name).json"))
    let dirDest = backupDir.appendingPathComponent("\(name)-dir")
    try fm.createDirectory(at: dirDest, withIntermediateDirectories: true)
    for item in try fm.contentsOfDirectory(at: stage.appendingPathComponent("home"), includingPropertiesForKeys: nil) {
        try fm.copyItem(at: item, to: dirDest.appendingPathComponent(item.lastPathComponent))
    }
}

let archive = sandbox.appendingPathComponent("phoenix.zip")
try zipExport(name: "phoenix", to: archive)
assert(fm.fileExists(atPath: archive.path), "archive not created")
try zipImport(archive: archive, as: "phoenix2")
assert(fm.fileExists(atPath: backupDir.appendingPathComponent("phoenix2.json").path))
assert(fm.fileExists(atPath: backupDir.appendingPathComponent("phoenix2-dir/projects/sample.jsonl").path))
let originalConfig = try String(contentsOf: backupDir.appendingPathComponent("phoenix.json"))
let rtConfig = try String(contentsOf: backupDir.appendingPathComponent("phoenix2.json"))
assert(originalConfig == rtConfig, "config round-trip mismatch")
print("✅ zip export + import round-trip OK")
print("all good")
