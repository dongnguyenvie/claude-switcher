import Foundation

struct ExternalSource: Identifiable, Hashable {
    let url: URL
    let variant: String          // e.g. "phoenix" from ".claude-phoenix"
    let hasHomeContents: Bool    // has siblings beyond just .claude.json
    var id: String { url.path }
}

enum ImportExportError: LocalizedError {
    case externalMissingConfig
    case archiveMissingConfig
    case nameTaken(String)
    case shellFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .externalMissingConfig:
            return "Directory doesn't contain a .claude.json at its root."
        case .archiveMissingConfig:
            return "Archive is missing config.json — not a valid ClaudeSwitcher export."
        case .nameTaken(let n):
            return "An account named '\(n)' already exists."
        case .shellFailed(let name, let code):
            return "\(name) exited with status \(code)."
        }
    }
}

@MainActor
final class ImportExportService {
    private let fm = FileManager.default
    private let home: URL
    private let backupDir: URL

    init(home: URL, backupDir: URL) {
        self.home = home
        self.backupDir = backupDir
    }

    // MARK: - Detect external sources

    func detectExternalSources() -> [ExternalSource] {
        let entries = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return entries.compactMap { url -> ExternalSource? in
            let name = url.lastPathComponent
            guard name.hasPrefix(".claude-"), name != ".claude-accounts" else { return nil }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { return nil }
            let config = url.appendingPathComponent(".claude.json")
            guard fm.fileExists(atPath: config.path) else { return nil }
            let contents = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
            let hasHome = contents.contains { $0 != ".claude.json" }
            return ExternalSource(
                url: url,
                variant: String(name.dropFirst(".claude-".count)),
                hasHomeContents: hasHome
            )
        }.sorted { $0.variant < $1.variant }
    }

    /// Files and top-level dirs that regenerate on first claude launch or are
    /// shell-history noise. Skipping them keeps slots lean — `plugins/marketplaces`
    /// alone can pull megabytes of upstream plugin source.
    private static let importSkip: Set<String> = [
        ".claude.json",          // copied to slot root as <name>.json, not into dir
        "cache",                 // cache/changelog.md is 200+ KB, regenerates
        "history.jsonl",         // per-dir shell history
        "shell-snapshots",       // same
        "backups"                // claude's own rolling .claude.json backups
    ]

    // MARK: - Import from external app dir

    func importFromExternal(sourceDir: URL, as accountName: String) throws {
        let config = sourceDir.appendingPathComponent(".claude.json")
        guard fm.fileExists(atPath: config.path) else {
            throw ImportExportError.externalMissingConfig
        }
        let safe = try AccountManager.validate(name: accountName)
        try ensureNameFree(safe)

        let jsonDest = backupDir.appendingPathComponent("\(safe).json")
        let dirDest = backupDir.appendingPathComponent("\(safe)-dir")
        try fm.copyItem(at: config, to: jsonDest)
        try fm.createDirectory(at: dirDest, withIntermediateDirectories: true)

        let items = (try? fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil)) ?? []
        for item in items where !Self.importSkip.contains(item.lastPathComponent) {
            let dst = dirDest.appendingPathComponent(item.lastPathComponent)
            if item.lastPathComponent == "plugins" {
                try copyPluginsLean(from: item, to: dst)
            } else {
                try fm.copyItem(at: item, to: dst)
            }
        }
    }

    /// Copies `plugins/` but drops `marketplaces/` (MB of upstream plugin
    /// source that regenerates from `known_marketplaces.json` anyway).
    private func copyPluginsLean(from src: URL, to dst: URL) throws {
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let entries = (try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent != "marketplaces" {
            try fm.copyItem(at: entry, to: dst.appendingPathComponent(entry.lastPathComponent))
        }
    }

    // MARK: - Zip export

    func exportToZip(account: Account, destination: URL) throws {
        let staging = fm.temporaryDirectory.appendingPathComponent("claude-export-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try fm.copyItem(at: account.jsonPath, to: staging.appendingPathComponent("config.json"))
        let homeStage = staging.appendingPathComponent("home")
        try fm.createDirectory(at: homeStage, withIntermediateDirectories: true)
        if fm.fileExists(atPath: account.dirPath.path) {
            let items = (try? fm.contentsOfDirectory(at: account.dirPath, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                try fm.copyItem(at: item, to: homeStage.appendingPathComponent(item.lastPathComponent))
            }
        }
        let manifest: [String: Any] = [
            "format": 1,
            "account": account.name,
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "tool": "ClaudeSwitcher"
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
        try data.write(to: staging.appendingPathComponent("manifest.json"))

        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try runProcess("/usr/bin/zip", args: ["-r", "-q", "-y", destination.path, "."], cwd: staging)
    }

    // MARK: - Zip import

    func importFromZip(archiveURL: URL, as accountName: String) throws {
        let safe = try AccountManager.validate(name: accountName)
        try ensureNameFree(safe)
        let staging = fm.temporaryDirectory.appendingPathComponent("claude-import-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try runProcess("/usr/bin/unzip", args: ["-q", "-o", archiveURL.path, "-d", staging.path])

        let root = unwrapSingleChildDir(staging) ?? staging
        let configSrc = root.appendingPathComponent("config.json")
        guard fm.fileExists(atPath: configSrc.path) else {
            throw ImportExportError.archiveMissingConfig
        }

        let jsonDest = backupDir.appendingPathComponent("\(safe).json")
        let dirDest = backupDir.appendingPathComponent("\(safe)-dir")
        try fm.copyItem(at: configSrc, to: jsonDest)
        try fm.createDirectory(at: dirDest, withIntermediateDirectories: true)

        let homeSrc = root.appendingPathComponent("home")
        if fm.fileExists(atPath: homeSrc.path) {
            let items = (try? fm.contentsOfDirectory(at: homeSrc, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                try fm.copyItem(at: item, to: dirDest.appendingPathComponent(item.lastPathComponent))
            }
        }
    }

    // MARK: - Helpers

    private func ensureNameFree(_ name: String) throws {
        let json = backupDir.appendingPathComponent("\(name).json")
        let dir = backupDir.appendingPathComponent("\(name)-dir")
        if fm.fileExists(atPath: json.path) || fm.fileExists(atPath: dir.path) {
            throw ImportExportError.nameTaken(name)
        }
    }

    private func unwrapSingleChildDir(_ url: URL) -> URL? {
        let items = (try? fm.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }) ?? []
        guard items.count == 1 else { return nil }
        let child = url.appendingPathComponent(items[0])
        let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        return isDir ? child : nil
    }

    @discardableResult
    private func runProcess(_ path: String, args: [String], cwd: URL? = nil) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw ImportExportError.shellFailed((path as NSString).lastPathComponent, p.terminationStatus)
        }
        return p.terminationStatus
    }
}
