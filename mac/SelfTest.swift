// Runs only inside a fake home folder (CLAUDEROTATE_HOME), never on real data.
import Foundation

func selfTest() -> Bool {
    guard ProcessInfo.processInfo.environment["CLAUDEROTATE_HOME"] != nil, subfolders(home).isEmpty else {
        print("Set CLAUDEROTATE_HOME to an empty folder first."); return false
    }
    var ok = true
    func check(_ name: String, _ pass: Bool) { print(pass ? "ok   " : "FAIL ", name); if !pass { ok = false } }
    let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222"
    func cookieValue(_ file: URL) -> String { ((try? run("/usr/bin/sqlite3", [file.path, "select v from t"])) ?? "").trimmingCharacters(in: .newlines) }
    func fill(_ dir: URL, _ id: String, _ token: String) throws {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeJSON(["oauth:tokenCacheV2": token, accountKey: id, "locale": "en", "big": 1795962929406], dir.appendingPathComponent("config.json"))
        try writeJSON([id: "key-" + token], dir.appendingPathComponent("ant-device-registry.json"))
        try? fm.removeItem(at: dir.appendingPathComponent("Cookies"))
        try run("/usr/bin/sqlite3", [dir.appendingPathComponent("Cookies").path, "create table t(v); insert into t values('\(token)')"])
    }
    do {
        try fill(dataDir, a, "A1")
        let other = support.appendingPathComponent("Claude-O'Neil")
        try fill(other, b, "B1")
        check("finds Claude-* profile", importCandidates([]).map(\.name) == ["O'Neil"])
        try importProfile(importCandidates([])[0])
        check("import keeps the original", cookieValue(other.appendingPathComponent("Cookies")) == "B1")
        check("import is not offered twice", importCandidates(loadProfiles()).isEmpty)
        try switchLogin(to: b)
        check("switch to B: account", currentAccount() == b)
        check("switch to B: cookies", cookieValue(cookiesFile) == "B1")
        check("switch to B: token", readJSON(configFile)["oauth:tokenCacheV2"] as? String == "B1")
        check("settings stay", number(readJSON(configFile)["big"]) == 1795962929406 && readJSON(configFile)["locale"] as? String == "en")
        check("both device keys kept", readJSON(registryFile).count == 2)
        try switchLogin(to: a)
        check("back to A", currentAccount() == a && cookieValue(cookiesFile) == "A1")
        try fill(dataDir, a, "A2")
        try switchLogin(to: b)
        try switchLogin(to: a)
        check("newest login is kept", cookieValue(cookiesFile) == "A2")
        let before = try Data(contentsOf: configFile)
        try? withRollback {
            try clearFilesForTest()
            throw RotateError(description: "test")
        }
        check("failed change is undone", (try? Data(contentsOf: configFile)) == before && cookieValue(cookiesFile) == "A2")
        check("unknown account is refused", (try? switchLogin(to: "33333333-3333-4333-8333-333333333333")) == nil && currentAccount() == a)
        try Data("broken".utf8).write(to: configFile)
        check("broken config is refused", (try? switchLogin(to: b)) == nil && (try? String(contentsOf: configFile, encoding: .utf8)) == "broken")
        try fill(dataDir, a, "A3")
        try clearLogin()
        check("add account logs out only locally", currentAccount() == nil && hasSavedLogin(a) && !fm.fileExists(atPath: cookiesFile.path))
        let mode = (try fm.attributesOfItem(atPath: loginDir(a).appendingPathComponent("Cookies").path)[.posixPermissions] as? Int) ?? 0
        check("saved login is private", mode == 0o600)

        try writeJSON(["samples": [["t": Date().timeIntervalSince1970 * 1000 - 60000, "org": "o1", "u": ["fh": 51, "sd": 81]]]],
                      dataDir.appendingPathComponent("plan-usage-history.json"))
        let l = limits(for: [Profile(id: a, name: "A", org: "o1")])[a]
        check("limits from Claude's file", shownSession(l) == 51 && shownWeek(l) == 81)
        check("old session counts as reset", shownSession(Limits(session: 90, week: 1, at: Date().addingTimeInterval(-6 * 3600))) == 0)
        check("no data is not 0%", shownSession(nil) == nil)
        let evil = try newCodeDir("../../x; rm 'y'")
        check("folder name is safe", evil.deletingLastPathComponent().lastPathComponent == ".claude-rotate" && evil.lastPathComponent == "x-rm-y")
        check("shell quoting", codeScript("/a'b").contains("'/a'\\''b'"))

        let repo = home.appendingPathComponent("repo")
        func g(_ d: URL, _ s: [String]) throws { try run("/usr/bin/git", ["-C", d.path, "-c", "user.name=t", "-c", "user.email=t@example.invalid"] + s) }
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        try g(repo, ["init", "-q"]); try g(repo, ["commit", "-q", "--allow-empty", "-m", "1"])
        func tree(_ n: String) -> URL { repo.appendingPathComponent(".claude/worktrees/" + n) }
        for n in ["clean", "dirty", "locked"] { try g(repo, ["worktree", "add", "-q", "-b", n, tree(n).path]) }
        try Data("x".utf8).write(to: tree("dirty").appendingPathComponent("new.txt"))
        try g(repo, ["worktree", "lock", tree("locked").path])
        try g(repo, ["worktree", "add", "-q", "--detach", tree("lost").path])
        try g(tree("lost"), ["commit", "-q", "--allow-empty", "-m", "only here"])
        check("clean worktree offered", worktreeIsSafe(tree("clean"), repo: repo))
        check("unsaved worktree protected", !worktreeIsSafe(tree("dirty"), repo: repo))
        check("locked worktree protected", !worktreeIsSafe(tree("locked"), repo: repo))
        check("worktree with lost commits protected", !worktreeIsSafe(tree("lost"), repo: repo))
        check("main repo protected", !worktreeIsSafe(repo, repo: repo))
    } catch { check("unexpected error: \(error)", false) }
    return ok
}

private func clearFilesForTest() throws {
    try replaceCookies(with: nil)
    try writeJSON(["gone": true], configFile)
}
