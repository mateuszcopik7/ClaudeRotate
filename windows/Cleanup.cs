// Finds leftovers. Nothing is deleted for good: folders go to the Recycle Bin.
using System.Diagnostics;
using Microsoft.VisualBasic.FileIO;

namespace ClaudeRotate;

public sealed record Junk(string Title, string Detail, string Path, string? Repo)
{
    public override string ToString() => $"{Title}   ({Detail})";
}

public static class Cleanup
{
    static readonly string[] Caches = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GPUPersistentCache", "GraphiteDawnCache"];

    public static string? Git(string dir, params string[] args)
    {
        try
        {
            var start = new ProcessStartInfo("git") { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true };
            start.ArgumentList.Add("-C");
            start.ArgumentList.Add(dir);
            foreach (var a in args) start.ArgumentList.Add(a);
            using var p = Process.Start(start)!;
            p.ErrorDataReceived += (_, _) => { };
            p.BeginErrorReadLine();
            var text = p.StandardOutput.ReadToEnd();
            p.WaitForExit();
            return p.ExitCode == 0 ? text.Trim() : null;
        }
        catch (System.ComponentModel.Win32Exception) { return null; }
    }

    // Safe only if: linked worktree, not locked, nothing unsaved, and every commit is on another ref.
    public static bool WorktreeIsSafe(string tree, string repo)
    {
        if (!File.Exists(Path.Combine(tree, ".git"))) return false;
        if (new DirectoryInfo(tree).Attributes.HasFlag(FileAttributes.ReparsePoint)) return false;
        var root = Path.GetFullPath(Path.Combine(repo, ".claude", "worktrees")) + Path.DirectorySeparatorChar;
        if (!Path.GetFullPath(tree).StartsWith(root, StringComparison.OrdinalIgnoreCase)) return false;
        if (Git(tree, "status", "--porcelain", "--untracked-files=all") != "") return false;
        if (Git(tree, "rev-parse", "--absolute-git-dir") is not { } gitDir || File.Exists(Path.Combine(gitDir, "locked"))) return false;
        if (Git(tree, "symbolic-ref", "-q", "HEAD") != null) return true;
        return Git(tree, "rev-list", "--max-count=1", "HEAD", "--not", "--branches", "--remotes", "--tags") == "";
    }

    public static List<Junk> Find(Core core)
    {
        var found = new List<Junk>();
        try
        {
            var data = core.DataDir();
            found.AddRange(Caches.Select(c => Path.Combine(data, c)).Where(Directory.Exists)
                .Select(p => new Junk(Path.GetFileName(p), "cache, Claude will restart", p, null)));
        }
        catch (RotateException) { }
        if (Core.Read(Path.Combine(core.Home, ".claude.json"))["projects"] is System.Text.Json.Nodes.JsonObject projects)
            foreach (var repo in projects.Select(p => Path.GetFullPath(p.Key).Split(@"\.claude\worktrees\")[0]).Distinct(StringComparer.OrdinalIgnoreCase))
            {
                var root = Path.Combine(repo, ".claude", "worktrees");
                if (!Directory.Exists(root)) continue;
                found.AddRange(Directory.GetDirectories(root).Where(t => WorktreeIsSafe(t, repo))
                    .Select(t => new Junk(Path.GetFileName(t), "worktree, no unsaved changes: " + repo, t, repo)));
            }
        return found;
    }

    public static void Clean(Junk item)
    {
        if (item.Repo != null && !WorktreeIsSafe(item.Path, item.Repo)) throw new RotateException(item.Title + " has unsaved changes. Skipped.");
        // Windows refuses to move folders that are in use, which protects worktrees that are still open.
        FileSystem.DeleteDirectory(item.Path, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);
    }
}
