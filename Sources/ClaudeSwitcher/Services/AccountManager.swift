import Foundation
import Combine

@MainActor
final class AccountManager: ObservableObject {
    @Published private(set) var accounts: [Account] = []
    @Published private(set) var currentAccountName: String?
    @Published var lastMessage: String = ""
    @Published var isBusy: Bool = false

    private let fm = FileManager.default
    private let home: URL
    let claudeConfig: URL
    let claudeDir: URL
    let backupDir: URL
    private let indexFile: URL
    private let currentFile: URL
    private let io: ImportExportService
    private let usage: UsageService

    @Published private(set) var externalSources: [ExternalSource] = []
    @Published private(set) var usageByAccount: [String: UsageInfo] = [:]
    @Published private(set) var refreshingUsage: Set<String> = []

    init() {
        self.home = fm.homeDirectoryForCurrentUser
        self.claudeConfig = home.appendingPathComponent(".claude.json")
        self.claudeDir = home.appendingPathComponent(".claude")
        self.backupDir = home.appendingPathComponent(".claude-accounts")
        self.indexFile = backupDir.appendingPathComponent(".current_index")
        self.currentFile = backupDir.appendingPathComponent(".current")
        self.io = ImportExportService(home: home, backupDir: backupDir)
        self.usage = UsageService(backupDir: backupDir)
        ensureBackupDir()
        refresh()
        bootstrapCredentialsFromAliasKeychain()
    }

    // MARK: - Keychain credential sidecars

    /// Path to `<name>.credentials` — dumped Keychain value for the account.
    private func credentialsFile(for name: String) -> URL {
        backupDir.appendingPathComponent("\(name).credentials")
    }

    /// Writes the blob to `<name>.credentials` with 0600 perms.
    private func writeCredentials(_ value: String, for name: String) {
        let url = credentialsFile(for: name)
        guard let data = value.data(using: .utf8) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func readCredentials(for name: String) -> String? {
        let url = credentialsFile(for: name)
        guard let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Dumps the CURRENT default Keychain entry (`Claude Code-credentials`)
    /// into `<name>.credentials`. Called before a swap so the token refreshed
    /// under the outgoing account gets saved back into its slot.
    private func captureDefaultKeychain(for name: String) {
        if let value = KeychainService.read(service: KeychainService.defaultServiceName) {
            writeCredentials(value, for: name)
        }
    }

    /// First-run migration. For each account that doesn't yet have a sidecar,
    /// try to read the token from `Claude Code-credentials-<hash(~/.claude-<name>)>`
    /// — the entry the alias flow (`CLAUDE_CONFIG_DIR=~/.claude-<name> claude`)
    /// populates. This lets existing users upgrade without re-logging in.
    private func bootstrapCredentialsFromAliasKeychain() {
        for account in accounts {
            let sidecar = credentialsFile(for: account.name)
            if fm.fileExists(atPath: sidecar.path) { continue }
            let aliasDir = home.appendingPathComponent(".claude-\(account.name)").path
            let service = KeychainService.serviceName(forConfigDir: aliasDir)
            if service == KeychainService.defaultServiceName { continue }
            if let value = KeychainService.read(service: service) {
                writeCredentials(value, for: account.name)
            }
        }
        // Also seed the currently-active slot from the default entry — its
        // token is authoritative for whoever is live right now.
        if let current = currentAccountName,
           !fm.fileExists(atPath: credentialsFile(for: current).path) {
            captureDefaultKeychain(for: current)
        }
    }

    static func slugify(_ input: String) -> String {
        let lower = input.lowercased()
        let mapped = lower.map { c -> Character in
            (c.isLetter || c.isNumber) ? c : "-"
        }
        var slug = String(mapped)
        while slug.contains("--") {
            slug = slug.replacingOccurrences(of: "--", with: "-")
        }
        return slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func validate(name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AccountError.invalidName("Name cannot be empty.") }
        guard trimmed.count <= 64 else { throw AccountError.invalidName("Name too long (max 64 chars).") }
        if trimmed.hasPrefix(".") { throw AccountError.invalidName("Name cannot start with '.'.") }
        if trimmed == ".." || trimmed.contains("..") { throw AccountError.invalidName("Name cannot contain '..'.") }
        let bad: Set<Character> = ["/", "\\", ":", "\0"]
        if trimmed.contains(where: { bad.contains($0) }) {
            throw AccountError.invalidName("Name cannot contain / \\ : or null.")
        }
        return trimmed
    }

    func ensureBackupDir() {
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
    }

    var hasActiveConfig: Bool {
        fm.fileExists(atPath: claudeConfig.path)
    }

    func refresh() {
        ensureBackupDir()
        let files = (try? fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        let jsons = files.filter { url in
            guard url.pathExtension == "json",
                  !url.lastPathComponent.hasPrefix(".") else { return false }
            // Skip sidecar files like "<name>.usage.json"
            let stem = url.deletingPathExtension().lastPathComponent
            return !stem.hasSuffix(".usage")
        }
        accounts = jsons.map { url in
            let name = url.deletingPathExtension().lastPathComponent
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let dir = backupDir.appendingPathComponent("\(name)-dir")
            return Account(
                name: name,
                jsonPath: url,
                dirPath: dir,
                modifiedAt: values?.contentModificationDate,
                sizeBytes: Int64(values?.fileSize ?? 0)
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        currentAccountName = detectCurrentAccount()
        externalSources = io.detectExternalSources()
        var cache: [String: UsageInfo] = [:]
        for a in accounts {
            if let u = usage.cachedUsage(for: a.name) { cache[a.name] = u }
        }
        usageByAccount = cache
    }

    func refreshUsage(for account: Account) {
        let name = account.name
        guard !refreshingUsage.contains(name) else { return }
        refreshingUsage.insert(name)
        announce("Fetching usage for \(name)…")
        let svc = usage
        Task.detached { [weak self] in
            let result: UsageInfo
            do {
                result = try svc.fetchUsage(for: account)
            } catch {
                result = UsageInfo(session: nil, week: nil, updatedAt: Date(), errorMessage: error.localizedDescription)
            }
            svc.writeUsage(result, for: name)
            await self?.applyUsageResult(result, for: name)
        }
    }

    func refreshAllUsage() {
        for a in accounts { refreshUsage(for: a) }
    }

    private func applyUsageResult(_ result: UsageInfo, for name: String) {
        usageByAccount[name] = result
        refreshingUsage.remove(name)
        announce(result.errorMessage ?? "Updated usage for \(name)")
    }

    private func detectCurrentAccount() -> String? {
        guard fm.fileExists(atPath: claudeConfig.path) else { return nil }
        if let marker = try? String(contentsOf: currentFile, encoding: .utf8) {
            let name = marker.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, accounts.contains(where: { $0.name == name }) {
                return name
            }
        }
        guard let current = try? Data(contentsOf: claudeConfig) else { return nil }
        for account in accounts {
            if let saved = try? Data(contentsOf: account.jsonPath), saved == current {
                return account.name
            }
        }
        return nil
    }

    private func writeCurrentMarker(_ name: String?) {
        if let name {
            try? name.write(to: currentFile, atomically: true, encoding: .utf8)
        } else {
            try? fm.removeItem(at: currentFile)
        }
    }

    // MARK: - Operations

    func save(name: String) throws {
        guard fm.fileExists(atPath: claudeConfig.path) else {
            throw AccountError.noActiveConfig
        }
        let safe = try Self.validate(name: name)
        let dest = backupDir.appendingPathComponent("\(safe).json")
        try? fm.removeItem(at: dest)
        try fm.copyItem(at: claudeConfig, to: dest)
        let destDir = backupDir.appendingPathComponent("\(safe)-dir")
        if fm.fileExists(atPath: claudeDir.path) {
            try? fm.removeItem(at: destDir)
            try fm.copyItem(at: claudeDir, to: destDir)
        }
        captureDefaultKeychain(for: safe)
        writeCurrentMarker(safe)
        announce("Saved account: \(safe)")
        refresh()
    }

    /// Creates `~/.claude-<slug>` (if missing) and opens Terminal running
    /// `claude auth login && exec claude`. The REPL step is required because
    /// `auth login` alone leaves the dir at ~800 B (OAuth blob only) — the
    /// REPL's first render is what writes `sessions/`, `settings.json`, and
    /// grows `.claude.json` to ~22 KB. `watchForViableDir` polls until that
    /// state is reached, then auto-imports.
    @discardableResult
    func createAndLogin(displayName: String) throws -> String {
        let slug = Self.slugify(displayName)
        let safe = try Self.validate(name: slug)
        // "accounts" would resolve to ~/.claude-accounts which IS our backupDir.
        if safe == "accounts" {
            throw AccountError.invalidName("'accounts' is reserved (collides with ~/.claude-accounts).")
        }
        // Bail early if a slot by this name already exists — login would
        // succeed but auto-import couldn't promote it, confusing the user.
        let existingSlot = backupDir.appendingPathComponent("\(safe).json")
        if fm.fileExists(atPath: existingSlot.path) {
            throw AccountError.alreadyExists(safe)
        }
        let target = home.appendingPathComponent(".claude-\(safe)")
        let existingConfig = target.appendingPathComponent(".claude.json")
        if fm.fileExists(atPath: existingConfig.path) {
            throw AccountError.invalidName(
                "~/.claude-\(safe) already has a .claude.json. Use Import → Detected external apps instead (login would overwrite its keychain token)."
            )
        }
        if !fm.fileExists(atPath: target.path) {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
        }
        try LoginLauncher.openTerminalForLogin(configDir: target, slug: safe)
        watchForViableDir(targetDir: target, accountName: safe)
        announce("Opened Terminal for '\(safe)'. Finish login and let claude open once — the slot will import automatically.")
        return safe
    }

    /// Polls `~/.claude-<slug>` until it looks "viable" for import:
    ///   - `.claude.json` > 5 KB (post-REPL size; `auth login` alone leaves
    ///     it at ~800 B)
    ///   - at least one `sessions/*.json` file (proves REPL ran)
    /// Then triggers auto-import. Gives up after ~15 minutes so an abandoned
    /// login doesn't leak the task forever.
    private func watchForViableDir(targetDir: URL, accountName: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let maxTicks = 450 // 450 * 2s = 15 min
            for _ in 0..<maxTicks {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard self.isDirViable(targetDir) else { continue }
                // Debounce: give claude a moment to finish any in-flight writes
                // so we don't snapshot a half-written .claude.json.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.autoImportAfterLogin(targetDir: targetDir, accountName: accountName)
                return
            }
        }
    }

    private func isDirViable(_ targetDir: URL) -> Bool {
        let config = targetDir.appendingPathComponent(".claude.json")
        guard let size = (try? fm.attributesOfItem(atPath: config.path))?[.size] as? Int,
              size > 5000 else { return false }
        let sessions = targetDir.appendingPathComponent("sessions")
        let entries = (try? fm.contentsOfDirectory(atPath: sessions.path)) ?? []
        return entries.contains(where: { $0.hasSuffix(".json") })
    }

    private func autoImportAfterLogin(targetDir: URL, accountName: String) {
        if accounts.contains(where: { $0.name == accountName }) {
            announce("Login completed for '\(accountName)' (already imported).")
            refresh()
            return
        }
        do {
            try io.importFromExternal(sourceDir: targetDir, as: accountName)
            seedCredentialsFromConfigDir(targetDir, for: accountName)
            announce("Login complete — imported '\(accountName)'.")
            refresh()
        } catch {
            announce("Login complete but auto-import failed: \(error.localizedDescription). Use Import → Detected external apps.")
            refresh()
        }
    }

    func switchTo(_ account: Account) async throws {
        guard fm.fileExists(atPath: account.jsonPath.path) else {
            throw AccountError.notFound(account.name)
        }
        guard !isBusy else { return }
        let savedCurrent: String? = {
            guard fm.fileExists(atPath: claudeConfig.path),
                  let n = currentAccountName,
                  n != account.name,
                  accounts.contains(where: { $0.name == n }) else { return nil }
            return n
        }()
        // Snapshot the outgoing account's live token (may have refreshed since
        // last switch) before we overwrite the default Keychain entry.
        if let outgoing = savedCurrent {
            captureDefaultKeychain(for: outgoing)
        }
        let plan = SwitchPlan(
            configPath: claudeConfig,
            dirPath: claudeDir,
            backupDir: backupDir,
            currentName: savedCurrent,
            targetJson: account.jsonPath,
            targetDir: account.dirPath
        )
        isBusy = true
        announce("Switching to \(account.name)…")
        defer { isBusy = false }
        try await Task.detached(priority: .userInitiated) {
            try AccountManager.performSwap(plan)
        }.value
        restoreKeychain(for: account.name)
        writeCurrentMarker(account.name)
        announce("Switched to: \(account.name)")
        refresh()
    }

    /// Loads the target account's saved token into `Claude Code-credentials`.
    /// If no sidecar exists, warns loudly — the file swap alone will leave
    /// `/usage` pointing at whoever last logged in.
    private func restoreKeychain(for name: String) {
        guard let value = readCredentials(for: name) else {
            announce("No saved keychain token for \(name) — /usage may report the wrong account. Re-login once to seed it.")
            return
        }
        do {
            try KeychainService.write(service: KeychainService.defaultServiceName, value: value)
        } catch {
            announce("Keychain update failed: \(error.localizedDescription)")
        }
    }

    func remove(_ account: Account) throws {
        try? fm.removeItem(at: account.jsonPath)
        try? fm.removeItem(at: account.dirPath)
        try? fm.removeItem(at: backupDir.appendingPathComponent("\(account.name).usage.json"))
        try? fm.removeItem(at: credentialsFile(for: account.name))
        if currentAccountName == account.name {
            writeCurrentMarker(nil)
        }
        announce("Removed: \(account.name)")
        refresh()
    }

    func deactivate() throws {
        if fm.fileExists(atPath: claudeConfig.path),
           let currentName = currentAccountName,
           accounts.contains(where: { $0.name == currentName }) {
            let slot = backupDir.appendingPathComponent("\(currentName).json")
            try? fm.removeItem(at: slot)
            try? fm.copyItem(at: claudeConfig, to: slot)
            let slotDir = backupDir.appendingPathComponent("\(currentName)-dir")
            if fm.fileExists(atPath: claudeDir.path) {
                try? fm.removeItem(at: slotDir)
                try? fm.copyItem(at: claudeDir, to: slotDir)
            }
            captureDefaultKeychain(for: currentName)
        }
        try? fm.removeItem(at: claudeConfig)
        try? fm.removeItem(at: claudeDir)
        writeCurrentMarker(nil)
        announce("Deactivated")
        refresh()
    }

    func rename(_ account: Account, to newName: String) throws {
        let safe = try Self.validate(name: newName)
        guard safe != account.name else { return }
        let newJson = backupDir.appendingPathComponent("\(safe).json")
        let newDir = backupDir.appendingPathComponent("\(safe)-dir")
        guard !fm.fileExists(atPath: newJson.path) else {
            throw AccountError.alreadyExists(safe)
        }
        try fm.moveItem(at: account.jsonPath, to: newJson)
        if fm.fileExists(atPath: account.dirPath.path) {
            try fm.moveItem(at: account.dirPath, to: newDir)
        }
        let oldCreds = credentialsFile(for: account.name)
        let newCreds = credentialsFile(for: safe)
        if fm.fileExists(atPath: oldCreds.path) {
            try? fm.removeItem(at: newCreds)
            try? fm.moveItem(at: oldCreds, to: newCreds)
        }
        if currentAccountName == account.name {
            writeCurrentMarker(safe)
        }
        announce("Renamed \(account.name) → \(safe)")
        refresh()
    }

    func switchNext() async throws {
        guard !accounts.isEmpty else { throw AccountError.noAccounts }
        let idx: Int
        if let current = currentAccountName,
           let i = accounts.firstIndex(where: { $0.name == current }) {
            idx = (i + 1) % accounts.count
        } else {
            let legacy = Int((try? String(contentsOf: indexFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "0") ?? 0
            idx = (legacy + 1) % accounts.count
        }
        try await switchTo(accounts[idx])
        try? String(idx).write(to: indexFile, atomically: true, encoding: .utf8)
    }

    private struct SwitchPlan: Sendable {
        let configPath: URL
        let dirPath: URL
        let backupDir: URL
        let currentName: String?
        let targetJson: URL
        let targetDir: URL
    }

    nonisolated private static func performSwap(_ plan: SwitchPlan) throws {
        let fm = FileManager.default
        if let current = plan.currentName {
            let curJson = plan.backupDir.appendingPathComponent("\(current).json")
            try? fm.removeItem(at: curJson)
            try? fm.copyItem(at: plan.configPath, to: curJson)
            let curDir = plan.backupDir.appendingPathComponent("\(current)-dir")
            if fm.fileExists(atPath: plan.dirPath.path) {
                try? fm.removeItem(at: curDir)
                try? fm.copyItem(at: plan.dirPath, to: curDir)
            }
        }
        try? fm.removeItem(at: plan.configPath)
        try fm.copyItem(at: plan.targetJson, to: plan.configPath)
        if fm.fileExists(atPath: plan.targetDir.path) {
            try? fm.removeItem(at: plan.dirPath)
            try fm.copyItem(at: plan.targetDir, to: plan.dirPath)
        }
    }

    func syncSessions() throws {
        let tmp = fm.temporaryDirectory.appendingPathComponent("claude-sync-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let currentProjects = claudeDir.appendingPathComponent("projects")
        if fm.fileExists(atPath: currentProjects.path) {
            try mergeCopy(from: currentProjects, into: tmp, overwrite: true)
        }
        for account in accounts {
            let src = account.dirPath.appendingPathComponent("projects")
            if fm.fileExists(atPath: src.path) {
                try mergeCopy(from: src, into: tmp, overwrite: false)
            }
        }

        let tmpContents = (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []
        guard !tmpContents.isEmpty else {
            announce("Nothing to sync")
            return
        }

        try fm.createDirectory(at: currentProjects, withIntermediateDirectories: true)
        try mergeCopy(from: tmp, into: currentProjects, overwrite: true)
        for account in accounts {
            let dest = account.dirPath.appendingPathComponent("projects")
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            try mergeCopy(from: tmp, into: dest, overwrite: true)
        }
        announce("Cross-synced \(accounts.count) account(s)")
    }

    private func mergeCopy(from src: URL, into dest: URL, overwrite: Bool) throws {
        let entries = (try? fm.contentsOfDirectory(atPath: src.path)) ?? []
        for entry in entries {
            let s = src.appendingPathComponent(entry)
            let d = dest.appendingPathComponent(entry)
            if fm.fileExists(atPath: d.path) {
                if overwrite { try? fm.removeItem(at: d) } else { continue }
            }
            try fm.copyItem(at: s, to: d)
        }
    }

    // MARK: - Import / Export

    func importFromExternal(_ source: ExternalSource, as name: String) throws {
        try io.importFromExternal(sourceDir: source.url, as: name)
        seedCredentialsFromConfigDir(source.url, for: name)
        announce("Imported \(source.variant) → \(name)")
        refresh()
    }

    func importFromDirectory(_ dir: URL, as name: String) throws {
        try io.importFromExternal(sourceDir: dir, as: name)
        seedCredentialsFromConfigDir(dir, for: name)
        announce("Imported \(dir.lastPathComponent) → \(name)")
        refresh()
    }

    /// Reads the Keychain entry that Claude Code wrote for a specific config
    /// dir (the alias / per-account dir flow) and saves it as this account's
    /// sidecar, so future switches can restore the right token.
    private func seedCredentialsFromConfigDir(_ dir: URL, for name: String) {
        let service = KeychainService.serviceName(forConfigDir: dir.path)
        if service == KeychainService.defaultServiceName { return }
        if let value = KeychainService.read(service: service) {
            writeCredentials(value, for: name)
        }
    }

    func importFromArchive(_ url: URL, as name: String) throws {
        try io.importFromZip(archiveURL: url, as: name)
        announce("Imported archive → \(name)")
        refresh()
    }

    func exportToArchive(_ account: Account, destination: URL) throws {
        try io.exportToZip(account: account, destination: destination)
        announce("Exported \(account.name) → \(destination.lastPathComponent)")
    }

    private func announce(_ msg: String) {
        lastMessage = msg
    }
}

enum AccountError: LocalizedError {
    case noActiveConfig
    case notFound(String)
    case alreadyExists(String)
    case noAccounts
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .noActiveConfig: return "No active ~/.claude.json — log in with `claude login` first."
        case .notFound(let n): return "Account '\(n)' not found."
        case .alreadyExists(let n): return "An account named '\(n)' already exists."
        case .noAccounts: return "No saved accounts yet."
        case .invalidName(let r): return "Invalid account name. \(r)"
        }
    }
}
