// Accounts, limits and the login swap. No network code and no decryption:
// login data is moved as opaque files that only Claude itself can read.
import AppKit

let fm = FileManager.default
// CLAUDEROTATE_HOME points the whole program at a fake home folder in tests.
let home = ProcessInfo.processInfo.environment["CLAUDEROTATE_HOME"].map { URL(fileURLWithPath: $0) }
    ?? fm.homeDirectoryForCurrentUser
let support = home.appendingPathComponent("Library/Application Support")
let dataDir = support.appendingPathComponent("Claude")
let storeDir = support.appendingPathComponent("ClaudeRotate")
let configFile = dataDir.appendingPathComponent("config.json")
let cookiesFile = dataDir.appendingPathComponent("Cookies")
let registryFile = dataDir.appendingPathComponent("ant-device-registry.json")
let profilesFile = storeDir.appendingPathComponent("profiles.json")
let accountKey = "lastKnownAccountUuid"
let claudeBundleId = "com.anthropic.claudefordesktop"
let claudeApp = URL(fileURLWithPath: "/Applications/Claude.app")

struct Profile: Codable, Equatable {
    var id: String              // account uuid for Desktop, "code-…" for Claude Code only
    var name: String
    var org: String? = nil      // organization id that Claude uses in its limits file
    var codeDir: String? = nil  // CLAUDE_CONFIG_DIR for Claude Code
    var codeOnly: Bool { id.hasPrefix("code-") }
}

struct Limits: Equatable {
    var session: Double?
    var week: Double?
    var sessionReset: Date? = nil
    var weekReset: Date? = nil
    var at: Date
}

struct RotateError: Error, CustomStringConvertible { let description: String }

// MARK: - Files

func readJSON(_ url: URL) -> [String: Any] {
    guard let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

func writePrivate(_ data: Data, _ url: URL) throws {
    try data.write(to: url, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

func writeJSON(_ object: [String: Any], _ url: URL) throws {
    try writePrivate(JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), url)
}

func makePrivateDir(_ url: URL) throws {
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
}

@discardableResult
func run(_ tool: String, _ args: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = args
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        throw RotateError(description: "\(tool) failed with code \(process.terminationStatus)")
    }
    return String(decoding: data, as: UTF8.self)
}

func loadProfiles() -> [Profile] {
    guard let data = try? Data(contentsOf: profilesFile) else { return [] }
    return (try? JSONDecoder().decode([Profile].self, from: data)) ?? []
}

func saveProfiles(_ profiles: [Profile]) throws {
    try makePrivateDir(storeDir)
    try writePrivate(JSONEncoder().encode(profiles), profilesFile)
}

// MARK: - Login swap

func isLoginKey(_ key: String) -> Bool { key.hasPrefix("oauth:") }
func hasLogin(_ config: [String: Any]) -> Bool { config.keys.contains(where: isLoginKey) }
func loginDir(_ id: String) -> URL { storeDir.appendingPathComponent("logins").appendingPathComponent(id) }
func isAccountId(_ id: String) -> Bool { UUID(uuidString: id) != nil }

func account(in config: [String: Any]) -> String? {
    guard hasLogin(config), let id = config[accountKey] as? String, isAccountId(id) else { return nil }
    return id
}

func currentAccount() -> String? { account(in: readJSON(configFile)) }

func readConfig() throws -> [String: Any] {
    let config = readJSON(configFile)
    // A failed read must never become an empty file written over the real one.
    if config.isEmpty { throw RotateError(description: "Cannot read \(configFile.path)") }
    return config
}

// Copies the login found in a Claude data folder. The folder itself is not changed.
func saveLogin(from source: URL) throws {
    let config = readJSON(source.appendingPathComponent("config.json"))
    guard let id = account(in: config) else { return }
    let cookies = source.appendingPathComponent("Cookies")
    guard fm.fileExists(atPath: cookies.path) else { throw RotateError(description: "Cookies file is missing.") }
    let target = loginDir(id)
    let draft = loginDir(id + ".new")
    try? fm.removeItem(at: draft)
    try makePrivateDir(draft)
    let copy = draft.appendingPathComponent("Cookies")
    try run("/usr/bin/sqlite3", [cookies.path, ".backup '\(copy.path.replacingOccurrences(of: "'", with: "''"))'"])
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
    var login = config.filter { isLoginKey($0.key) }
    login[accountKey] = id
    if let entry = readJSON(source.appendingPathComponent("ant-device-registry.json"))[id] { login["registry"] = entry }
    try writeJSON(login, draft.appendingPathComponent("login.json"))
    // The old copy is replaced only after the new one is complete.
    try? fm.removeItem(at: target)
    try fm.moveItem(at: draft, to: target)
}

func hasSavedLogin(_ id: String) -> Bool {
    let login = readJSON(loginDir(id).appendingPathComponent("login.json"))
    return hasLogin(login) && fm.fileExists(atPath: loginDir(id).appendingPathComponent("Cookies").path)
}

let swapFiles = ["config.json", "Cookies", "Cookies-journal", "Cookies-wal", "Cookies-shm", "ant-device-registry.json"]

// Runs `change`; on any error puts every login file back exactly as it was.
func withRollback(_ change: () throws -> Void) throws {
    let backup = storeDir.appendingPathComponent("rollback")
    try? fm.removeItem(at: backup)
    try makePrivateDir(storeDir)
    try makePrivateDir(backup)
    for name in swapFiles where fm.fileExists(atPath: dataDir.appendingPathComponent(name).path) {
        try fm.copyItem(at: dataDir.appendingPathComponent(name), to: backup.appendingPathComponent(name))
    }
    do {
        try change()
    } catch {
        for name in swapFiles {
            let live = dataDir.appendingPathComponent(name), saved = backup.appendingPathComponent(name)
            try? fm.removeItem(at: live)
            if fm.fileExists(atPath: saved.path) { try fm.copyItem(at: saved, to: live) }
        }
        throw error
    }
}

func replaceCookies(with source: URL?) throws {
    for suffix in ["", "-journal", "-wal", "-shm"] { try? fm.removeItem(atPath: cookiesFile.path + suffix) }
    if let source {
        try fm.copyItem(at: source, to: cookiesFile)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cookiesFile.path)
    }
}

func switchLogin(to id: String) throws {
    guard hasSavedLogin(id) else { throw RotateError(description: "There is no saved login for this account.") }
    try saveLogin(from: dataDir)
    try withRollback {
        let login = readJSON(loginDir(id).appendingPathComponent("login.json"))
        var config = try readConfig().filter { !isLoginKey($0.key) }
        for (key, value) in login where isLoginKey(key) { config[key] = value }
        config[accountKey] = id
        try replaceCookies(with: loginDir(id).appendingPathComponent("Cookies"))
        try writeJSON(config, configFile)
        if let entry = login["registry"] {
            var registry = readJSON(registryFile)
            registry[id] = entry
            try writeJSON(registry, registryFile)
        }
    }
}

func clearLogin() throws {
    try saveLogin(from: dataDir)
    try withRollback {
        let config = try readConfig().filter { !isLoginKey($0.key) }
        try replaceCookies(with: nil)
        try writeJSON(config, configFile)
    }
}

// MARK: - Limits, read only from files Claude writes itself

func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

func isoDate(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = f.date(from: text) { return date }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: text)
}

struct Sample { let org: String; let limits: Limits }

func desktopSamples() -> [Sample] {
    let list = readJSON(dataDir.appendingPathComponent("plan-usage-history.json"))["samples"] as? [[String: Any]] ?? []
    return list.compactMap { item in
        guard let t = number(item["t"]), let org = item["org"] as? String,
              let used = item["u"] as? [String: Any], !used.isEmpty else { return nil }
        return Sample(org: org, limits: Limits(session: number(used["fh"]), week: number(used["sd"]),
                                               at: Date(timeIntervalSince1970: t / 1000)))
    }
}

// Claude Code keeps its last limits check in .claude.json, with the account id.
func codeLimits(_ file: URL) -> (account: String, limits: Limits)? {
    guard let cache = readJSON(file)["cachedUsageUtilization"] as? [String: Any],
          let id = cache["accountUuid"] as? String, let at = number(cache["fetchedAtMs"]),
          let data = cache["utilization"] as? [String: Any] else { return nil }
    let five = data["five_hour"] as? [String: Any], week = data["seven_day"] as? [String: Any]
    return (id, Limits(session: number(five?["utilization"]), week: number(week?["utilization"]),
                       sessionReset: isoDate(five?["resets_at"]), weekReset: isoDate(week?["resets_at"]),
                       at: Date(timeIntervalSince1970: at / 1000)))
}

func limits(for profiles: [Profile]) -> [String: Limits] {
    let samples = desktopSamples()
    var result = [String: Limits]()
    func offer(_ id: String, _ value: Limits) {
        if let old = result[id], old.at >= value.at { return }
        result[id] = value
    }
    for profile in profiles {
        if let org = profile.org, let last = samples.last(where: { $0.org == org }) { offer(profile.id, last.limits) }
        if let dir = profile.codeDir, let own = codeLimits(URL(fileURLWithPath: dir).appendingPathComponent(".claude.json")) {
            offer(profile.id, own.limits)
        }
    }
    if let main = codeLimits(home.appendingPathComponent(".claude.json")),
       profiles.contains(where: { $0.id == main.account }) { offer(main.account, main.limits) }
    return result
}

// A 5-hour window that was measured over 5 hours ago is over. Same for 7 days.
func shownSession(_ l: Limits?, now: Date = Date()) -> Double? {
    guard let l else { return nil }
    if let reset = l.sessionReset, reset < now { return 0 }
    return now.timeIntervalSince(l.at) > 5 * 3600 ? 0 : (l.session ?? 0)
}

func shownWeek(_ l: Limits?, now: Date = Date()) -> Double? {
    guard let l else { return nil }
    if let reset = l.weekReset, reset < now { return 0 }
    return now.timeIntervalSince(l.at) > 7 * 86400 ? 0 : l.week
}

// MARK: - Claude Code profiles

func slug(_ name: String) -> String {
    let ascii = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name
    let clean = ascii.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "-" }
    let text = String(clean).split(separator: "-").joined(separator: "-")
    return text.isEmpty ? "profile" : String(text.prefix(32))
}

func newCodeDir(_ name: String) throws -> URL {
    let root = home.appendingPathComponent(".claude-rotate")
    try makePrivateDir(root)
    var dir = root.appendingPathComponent(slug(name)), n = 2
    while fm.fileExists(atPath: dir.path) { dir = root.appendingPathComponent("\(slug(name))-\(n)"); n += 1 }
    try makePrivateDir(dir)
    return dir
}

func shellQuote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

func codeScript(_ dir: String) -> String {
    "#!/bin/zsh -l\nexport CLAUDE_CONFIG_DIR=\(shellQuote(dir))\ncd ~\nexec claude\n"
}

func openClaudeCode(_ profile: Profile) throws {
    guard let dir = profile.codeDir else { return }
    let folder = storeDir.appendingPathComponent("launch")
    try makePrivateDir(folder)
    let file = folder.appendingPathComponent("\(profile.id).command")
    try Data(codeScript(dir).utf8).write(to: file, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    NSWorkspace.shared.open(file)
}

// MARK: - Import from other tools. Originals stay where they are.

struct Candidate: Equatable { let name: String; let desktop: URL?; let code: URL? }

func subfolders(_ url: URL) -> [URL] {
    ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        .sorted { $0.path < $1.path }
}

func importCandidates(_ profiles: [Profile]) -> [Candidate] {
    var found = [Candidate]()
    func desktopIfNew(_ url: URL) -> URL? {
        guard let id = account(in: readJSON(url.appendingPathComponent("config.json"))),
              fm.fileExists(atPath: url.appendingPathComponent("Cookies").path),
              !profiles.contains(where: { $0.id == id }) else { return nil }
        return url
    }
    func codeIfNew(_ url: URL) -> URL? {
        fm.fileExists(atPath: url.path) && !profiles.contains { $0.codeDir == url.path } ? url : nil
    }
    for folder in subfolders(support) where folder.lastPathComponent.hasPrefix("Claude-") {
        if let d = desktopIfNew(folder) { found.append(Candidate(name: String(folder.lastPathComponent.dropFirst(7)), desktop: d, code: nil)) }
    }
    for folder in subfolders(support.appendingPathComponent("Multi Claude/profiles")) {
        let d = desktopIfNew(folder.appendingPathComponent("desktop")), c = codeIfNew(folder.appendingPathComponent("claude-code"))
        if d != nil || c != nil { found.append(Candidate(name: folder.lastPathComponent, desktop: d, code: c)) }
    }
    for folder in subfolders(home) where folder.lastPathComponent.hasPrefix(".claude-") {
        // Only folders marked by the claude-switch CLI; other tools also use ~/.claude-* names.
        guard fm.fileExists(atPath: folder.appendingPathComponent(".profile-name").path), let c = codeIfNew(folder) else { continue }
        found.append(Candidate(name: String(folder.lastPathComponent.dropFirst(8)), desktop: nil, code: c))
    }
    return found
}

func importProfile(_ candidate: Candidate) throws {
    var profiles = loadProfiles()
    var id = "code-" + UUID().uuidString.lowercased()
    if let desktop = candidate.desktop, let uuid = account(in: readJSON(desktop.appendingPathComponent("config.json"))) {
        try saveLogin(from: desktop)
        id = uuid
    }
    profiles.append(Profile(id: id, name: candidate.name, codeDir: candidate.code?.path))
    try saveProfiles(profiles)
}

// MARK: - Claude process

func claudeInstances() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleId) }

// Asks Claude to quit and waits up to 60 s. Never kills it.
func quitClaude() -> Bool {
    claudeInstances().forEach { $0.terminate() }
    for _ in 0..<120 {
        if claudeInstances().isEmpty { return true }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return false
}

func launchClaude() { NSWorkspace.shared.openApplication(at: claudeApp, configuration: .init()) }
