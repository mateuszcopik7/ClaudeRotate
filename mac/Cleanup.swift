// Finds leftovers. Nothing is deleted for good: files go to the Trash, processes get a polite SIGTERM.
import AppKit

enum Junk {
    case cache(URL)
    case worktree(path: URL, repo: URL)
    case process(pid: pid_t, started: String)
}

struct JunkItem: Identifiable {
    let id: String
    let title: String
    let detail: String
    let bytes: Int64
    let junk: Junk
}

let cacheNames = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GPUPersistentCache", "GraphiteDawnCache"]
let serverNames: Set<String> = ["node", "bun", "deno", "vite", "next-server", "esbuild", "python", "python3", "ruby", "php"]

func folderSize(_ url: URL) -> Int64 {
    guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let file as URL in walk {
        total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
    }
    return total
}

func git(_ dir: URL, _ args: [String]) -> String? {
    try? run("/usr/bin/git", ["-C", dir.path] + args).trimmingCharacters(in: .whitespacesAndNewlines)
}

// Working folders of all processes, so nothing in use is offered.
func openFolders() -> [(pid: pid_t, cwd: String)] {
    let text = (try? run("/usr/sbin/lsof", ["-a", "-u", "\(getuid())", "-d", "cwd", "-Fn"])) ?? ""
    var result = [(pid_t, String)](), pid: pid_t = 0
    for line in text.split(separator: "\n") {
        if line.hasPrefix("p") { pid = pid_t(line.dropFirst()) ?? 0 }
        if line.hasPrefix("n") { result.append((pid, String(line.dropFirst()))) }
    }
    return result
}

func inside(_ path: String, _ folder: URL) -> Bool { path == folder.path || path.hasPrefix(folder.path + "/") }

// Repositories Claude has worked in: the parents of ".claude/worktrees" plus known project folders.
func knownRepos() -> [URL] {
    let projects = readJSON(home.appendingPathComponent(".claude.json"))["projects"] as? [String: Any] ?? [:]
    var repos = Set<String>()
    for path in projects.keys {
        let root = path.components(separatedBy: "/.claude/worktrees/")[0]
        if fm.fileExists(atPath: root + "/.claude/worktrees") { repos.insert(root) }
    }
    return repos.sorted().map { URL(fileURLWithPath: $0) }
}

// Safe only if: real linked worktree, not locked, no changes or untracked files, and every commit is on another ref.
func worktreeIsSafe(_ tree: URL, repo: URL) -> Bool {
    let dotGit = tree.appendingPathComponent(".git")
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: dotGit.path, isDirectory: &isDir), !isDir.boolValue else { return false }
    let root = repo.appendingPathComponent(".claude/worktrees").resolvingSymlinksInPath().path
    guard tree.resolvingSymlinksInPath().path.hasPrefix(root + "/") else { return false }
    guard let status = git(tree, ["status", "--porcelain", "--untracked-files=all"]), status.isEmpty else { return false }
    guard let gitDir = git(tree, ["rev-parse", "--absolute-git-dir"]), !fm.fileExists(atPath: gitDir + "/locked") else { return false }
    guard let common = git(tree, ["rev-parse", "--path-format=absolute", "--git-common-dir"]), gitDir.hasPrefix(common + "/worktrees/") else { return false }
    let branch = git(tree, ["symbolic-ref", "-q", "HEAD"])
    if branch != nil { return true }  // commits stay on their branch; only the checked-out folder goes away
    guard let lost = git(tree, ["rev-list", "--max-count=1", "HEAD", "--not", "--branches", "--remotes", "--tags"]) else { return false }
    return lost.isEmpty
}

func findCaches() -> [JunkItem] {
    cacheNames.compactMap { name in
        let url = dataDir.appendingPathComponent(name)
        guard fm.fileExists(atPath: url.path) else { return nil }
        let size = folderSize(url)
        return size == 0 ? nil : JunkItem(id: "cache:" + name, title: name, detail: "Claude rebuilds it. Claude will restart.", bytes: size, junk: .cache(url))
    }
}

func findWorktrees() -> [JunkItem] {
    let busy = openFolders()
    return knownRepos().flatMap { repo in
        subfolders(repo.appendingPathComponent(".claude/worktrees")).compactMap { tree in
            guard worktreeIsSafe(tree, repo: repo), !busy.contains(where: { inside($0.cwd, tree) }) else { return nil }
            return JunkItem(id: "tree:" + tree.path, title: tree.lastPathComponent, detail: repo.path + " · no unsaved changes",
                            bytes: folderSize(tree), junk: .worktree(path: tree, repo: repo))
        }
    }
}

func processStart(_ pid: pid_t) -> String? {
    (try? run("/bin/ps", ["-p", "\(pid)", "-o", "lstart="]))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

// Orphaned dev servers (their parent is gone) started inside a Claude worktree.
func findProcesses() -> [JunkItem] {
    let cwds = openFolders().filter { $0.cwd.contains("/.claude/worktrees/") }
    return cwds.compactMap { pid, cwd in
        guard let line = try? run("/bin/ps", ["-p", "\(pid)", "-o", "ppid=,uid=,comm="]) else { return nil }
        let parts = line.split(separator: " ", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3, parts[0] == "1", parts[1] == "\(getuid())", let started = processStart(pid) else { return nil }
        let name = (parts[2] as NSString).lastPathComponent
        guard serverNames.contains(name) else { return nil }
        return JunkItem(id: "pid:\(pid)", title: "\(name) (pid \(pid))", detail: cwd, bytes: 0, junk: .process(pid: pid, started: started))
    }
}

// Checks again right before acting, because things may have changed since the scan.
func clean(_ item: JunkItem) throws {
    switch item.junk {
    case .cache(let url):
        guard claudeInstances().isEmpty else { throw RotateError(description: "Claude is still running.") }
        try fm.trashItem(at: url, resultingItemURL: nil)
    case .worktree(let path, let repo):
        guard worktreeIsSafe(path, repo: repo), !openFolders().contains(where: { inside($0.cwd, path) }) else {
            throw RotateError(description: "\(path.lastPathComponent) is in use or has unsaved changes. Skipped.")
        }
        try fm.trashItem(at: path, resultingItemURL: nil)
        // Git forgets worktrees whose folder is missing on its own; entries are not pruned here,
        // so a folder put back from the Trash keeps working.
    case .process(let pid, let started):
        guard processStart(pid) == started else { throw RotateError(description: "Process \(pid) has already ended.") }
        kill(pid, SIGTERM)
    }
}
