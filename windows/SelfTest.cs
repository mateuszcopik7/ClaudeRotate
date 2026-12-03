// Runs only inside a fake home folder (CLAUDEROTATE_HOME), never on real data.
using System.Text.Json.Nodes;

namespace ClaudeRotate;

static class SelfTest
{
    static readonly List<string> Log = [];
    static bool ok = true;

    static void Check(string name, bool pass) { Log.Add((pass ? "ok    " : "FAIL  ") + name); if (!pass) ok = false; }
    static bool Throws(Action a) { try { a(); return false; } catch (RotateException) { return true; } }

    public static bool Run()
    {
        var home = Environment.GetEnvironmentVariable("CLAUDEROTATE_HOME");
        if (home == null || !Directory.Exists(home) || Directory.EnumerateFileSystemEntries(home).Any()) return false;
        try { Tests(home); } catch (Exception e) { Check("unexpected error: " + e, false); }
        File.WriteAllLines(Path.Combine(home, "result.txt"), Log);
        return ok;
    }

    static void Tests(string home)
    {
        const string a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222";
        var core = Core.ForThisUser();
        var data = Path.Combine(home, "Roaming", "Claude");
        var config = Path.Combine(data, "config.json");
        var cookies = Path.Combine(data, "Network", "Cookies");
        void Fill(string id, string token)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(cookies)!);
            File.WriteAllText(config, $$"""{"oauth:tokenCacheV2":"{{token}}","lastKnownAccountUuid":"{{id}}","big":1795962929406,"locale":"pl ł"}""");
            File.WriteAllText(cookies, token);
            var file = Path.Combine(data, "ant-device-registry.json");
            var registry = Core.Read(file);
            registry[id] = "key-" + token;
            File.WriteAllText(file, registry.ToJsonString());
        }
        Check("missing Claude is refused", Throws(() => core.DataDir()));
        Fill(a, "A1");
        core.ClearLogin();
        Check("add account logs out only locally", core.CurrentAccount() == null && core.HasSavedLogin(a) && !File.Exists(cookies));
        Fill(b, "B1");
        core.SwitchLogin(a);
        Check("switch to A", core.CurrentAccount() == a && File.ReadAllText(cookies) == "A1");
        Check("settings stay", (double)Core.Read(config)["big"]! == 1795962929406 && (string)Core.Read(config)["locale"]! == "pl ł");
        Fill(a, "A2");
        core.SwitchLogin(b);
        core.SwitchLogin(a);
        Check("newest login is kept", File.ReadAllText(cookies) == "A2");
        Check("both device keys kept", Core.Read(Path.Combine(data, "ant-device-registry.json")).Count == 2);
        var before = File.ReadAllText(config);
        Check("failed change is undone", Throws(() => core.WithRollback(data, () =>
        {
            File.Delete(cookies);
            File.WriteAllText(config, "{}");
            throw new RotateException("test");
        })) && File.ReadAllText(config) == before && File.ReadAllText(cookies) == "A2");
        Check("unknown account is refused", Throws(() => core.SwitchLogin("33333333-3333-4333-8333-333333333333")));
        File.WriteAllText(config, "broken");
        Check("broken config is refused", Throws(() => core.SwitchLogin(b)) && File.ReadAllText(config) == "broken");
        Fill(a, "A3");
        var second = Path.Combine(home, "Local", "Packages", "Claude_x", "LocalCache", "Roaming", "Claude");
        Directory.CreateDirectory(second);
        File.WriteAllText(Path.Combine(second, "config.json"), "{}");
        Check("two installations are refused", Throws(() => core.SwitchLogin(b)));
        Directory.Delete(Path.Combine(home, "Local", "Packages"), true);
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        File.WriteAllText(Path.Combine(data, "plan-usage-history.json"), $$$"""{"samples":[{"t":{{{now}}},"org":"o1","u":{"fh":51,"sd":81}}]}""");
        var l = core.AllLimits([new Profile { Id = a, Org = "o1" }])[a];
        Check("limits from Claude's file", l.ShownSession() == 51 && l.ShownWeek() == 81);
        Check("old session counts as reset", new Limits(90, 1, DateTime.UtcNow.AddHours(-6)).ShownSession() == 0);
        Check("folder name is safe", Path.GetDirectoryName(core.NewCodeDir(@"..\..\x & con")) == Path.Combine(home, ".claude-rotate"));
        var saved = new List<Profile> { new() { Id = a, Name = "Ż", Org = "o1" } };
        core.SaveProfiles(saved);
        Check("account list is saved", core.LoadProfiles()[0].Name == "Ż");

        var repo = Path.Combine(home, "repo");
        Directory.CreateDirectory(repo);
        void G(string dir, params string[] args)
        {
            if (Cleanup.Git(dir, ["-c", "user.name=t", "-c", "user.email=t@example.invalid", .. args]) == null) throw new Exception("git " + string.Join(" ", args));
        }
        string Tree(string n) => Path.Combine(repo, ".claude", "worktrees", n);
        G(repo, "init", "-q");
        G(repo, "commit", "-q", "--allow-empty", "-m", "1");
        foreach (var n in new[] { "clean", "dirty", "locked" }) G(repo, "worktree", "add", "-q", "-b", n, Tree(n));
        File.WriteAllText(Path.Combine(Tree("dirty"), "new.txt"), "x");
        G(repo, "worktree", "lock", Tree("locked"));
        G(repo, "worktree", "add", "-q", "--detach", Tree("lost"));
        G(Tree("lost"), "commit", "-q", "--allow-empty", "-m", "only here");
        Check("clean worktree offered", Cleanup.WorktreeIsSafe(Tree("clean"), repo));
        Check("unsaved worktree protected", !Cleanup.WorktreeIsSafe(Tree("dirty"), repo));
        Check("locked worktree protected", !Cleanup.WorktreeIsSafe(Tree("locked"), repo));
        Check("worktree with lost commits protected", !Cleanup.WorktreeIsSafe(Tree("lost"), repo));
        Check("main repo protected", !Cleanup.WorktreeIsSafe(repo, repo));
    }
}
