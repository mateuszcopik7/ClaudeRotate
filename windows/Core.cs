// Accounts, limits and the login swap. No network code and no decryption:
// login data is moved as opaque files that only Claude itself can read.
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace ClaudeRotate;

public sealed class RotateException(string message) : Exception(message);

public sealed class Profile
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string? Org { get; set; }
    public string? CodeDir { get; set; }
    public bool CodeOnly => Id.StartsWith("code-");
}

public sealed record Limits(double? Session, double? Week, DateTime At, DateTime? SessionReset = null, DateTime? WeekReset = null)
{
    // A 5-hour window that was measured over 5 hours ago is over. Same for 7 days.
    public double ShownSession() =>
        SessionReset < DateTime.UtcNow || DateTime.UtcNow - At > TimeSpan.FromHours(5) ? 0 : Session ?? 0;
    public double? ShownWeek() =>
        WeekReset < DateTime.UtcNow || DateTime.UtcNow - At > TimeSpan.FromDays(7) ? 0 : Week;
}

public sealed class Core(string home, string appData, string localAppData)
{
    const string AccountKey = "lastKnownAccountUuid";
    // Newer Chromium keeps cookies in Network\, older in the root.
    static readonly string[] SwapFiles =
    [
        "config.json", "ant-device-registry.json",
        @"Network\Cookies", @"Network\Cookies-journal", @"Network\Cookies-wal", @"Network\Cookies-shm",
        "Cookies", "Cookies-journal", "Cookies-wal", "Cookies-shm",
    ];
    static readonly string[] CookieFiles = SwapFiles[2..];

    public string Home => home;
    public string Store => Path.Combine(localAppData, "ClaudeRotate");
    string ProfilesFile => Path.Combine(Store, "profiles.json");
    string LoginDir(string id) => Path.Combine(Store, "logins", id);

    public static Core ForThisUser()
    {
        var test = Environment.GetEnvironmentVariable("CLAUDEROTATE_HOME");
        if (test != null) return new(test, Path.Combine(test, "Roaming"), Path.Combine(test, "Local"));
        return new(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));
    }

    // The classic installer uses Roaming\Claude; the packaged app keeps its own copy of that folder.
    // With two usable folders it is not clear which one is live, so nothing is touched.
    public string DataDir()
    {
        var all = new List<string> { Path.Combine(appData, "Claude") };
        var packages = Path.Combine(localAppData, "Packages");
        if (Directory.Exists(packages))
            all.AddRange(Directory.GetDirectories(packages, "Claude_*").Select(p => Path.Combine(p, "LocalCache", "Roaming", "Claude")));
        var found = all.Where(d => File.Exists(Path.Combine(d, "config.json"))).ToList();
        return found.Count switch
        {
            1 => found[0],
            0 => throw new RotateException("Claude Desktop data was not found. Install Claude and log in first."),
            _ => throw new RotateException("Two Claude Desktop installations were found, so nothing was changed. Please report this on GitHub."),
        };
    }

    public static JsonObject Read(string file)
    {
        try { return JsonNode.Parse(File.ReadAllText(file)) as JsonObject ?? []; }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return []; }
    }

    static void WriteAtomic(string file, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        var temp = file + ".rotate-tmp";
        File.WriteAllText(temp, text, new UTF8Encoding(false));
        File.Move(temp, file, true);
    }

    static void WriteJson(string file, JsonNode node) =>
        WriteAtomic(file, node.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));

    public List<Profile> LoadProfiles()
    {
        try { return JsonSerializer.Deserialize<List<Profile>>(File.ReadAllText(ProfilesFile)) ?? []; }
        catch (Exception e) when (e is IOException or JsonException) { return []; }
    }

    public void SaveProfiles(List<Profile> profiles) => WriteAtomic(ProfilesFile, JsonSerializer.Serialize(profiles));

    static bool IsLoginKey(string key) => key.StartsWith("oauth:");
    static bool HasLogin(JsonObject config) => config.Any(p => IsLoginKey(p.Key));
    static string? Text(JsonNode? node) => node is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    static string? AccountIn(JsonObject config)
    {
        var id = Text(config[AccountKey]);
        return HasLogin(config) && Guid.TryParseExact(id, "D", out _) ? id : null;
    }

    public string? CurrentAccount()
    {
        try { return AccountIn(Read(Path.Combine(DataDir(), "config.json"))); }
        catch (RotateException) { return null; }
    }

    public bool HasSavedLogin(string id) =>
        HasLogin(Read(Path.Combine(LoginDir(id), "login.json"))) && CookieFiles.Any(f => File.Exists(Path.Combine(LoginDir(id), f)));

    // Claude must be closed, so the cookie database and its journal are copied as they are.
    public void SaveLogin(string source)
    {
        var config = Read(Path.Combine(source, "config.json"));
        if (AccountIn(config) is not { } id) return;
        if (!File.Exists(Path.Combine(source, @"Network\Cookies")) && !File.Exists(Path.Combine(source, "Cookies")))
            throw new RotateException("Cookies file is missing.");
        var draft = LoginDir(id + ".new");
        if (Directory.Exists(draft)) Directory.Delete(draft, true);
        foreach (var f in CookieFiles) CopyIfExists(Path.Combine(source, f), Path.Combine(draft, f));
        var login = new JsonObject { [AccountKey] = id };
        foreach (var (key, value) in config) if (IsLoginKey(key)) login[key] = value?.DeepClone();
        if (Read(Path.Combine(source, "ant-device-registry.json"))[id] is { } entry) login["registry"] = entry.DeepClone();
        WriteJson(Path.Combine(draft, "login.json"), login);
        // The old copy is replaced only after the new one is complete.
        if (Directory.Exists(LoginDir(id))) Directory.Delete(LoginDir(id), true);
        Directory.Move(draft, LoginDir(id));
    }

    static void CopyIfExists(string from, string to)
    {
        if (!File.Exists(from)) return;
        Directory.CreateDirectory(Path.GetDirectoryName(to)!);
        File.Copy(from, to, true);
    }

    // Runs the change; on any error puts every login file back exactly as it was.
    public void WithRollback(string data, Action change)
    {
        var backup = Path.Combine(Store, "rollback");
        if (Directory.Exists(backup)) Directory.Delete(backup, true);
        Directory.CreateDirectory(backup);
        foreach (var f in SwapFiles) CopyIfExists(Path.Combine(data, f), Path.Combine(backup, f));
        try { change(); }
        catch
        {
            foreach (var f in SwapFiles)
            {
                File.Delete(Path.Combine(data, f));
                CopyIfExists(Path.Combine(backup, f), Path.Combine(data, f));
            }
            throw;
        }
    }

    static JsonObject WithoutLogin(string data)
    {
        var config = Read(Path.Combine(data, "config.json"));
        // A failed read must never become an empty file written over the real one.
        if (config.Count == 0) throw new RotateException("Cannot read Claude's config.json.");
        foreach (var key in config.Select(p => p.Key).Where(IsLoginKey).ToList()) config.Remove(key);
        return config;
    }

    public void SwitchLogin(string id)
    {
        if (!HasSavedLogin(id)) throw new RotateException("There is no saved login for this account.");
        var data = DataDir();
        SaveLogin(data);
        WithRollback(data, () =>
        {
            var login = Read(Path.Combine(LoginDir(id), "login.json"));
            var config = WithoutLogin(data);
            foreach (var (key, value) in login) if (IsLoginKey(key)) config[key] = value?.DeepClone();
            config[AccountKey] = id;
            foreach (var f in CookieFiles) if (File.Exists(Path.Combine(data, f))) File.Delete(Path.Combine(data, f));
            foreach (var f in CookieFiles) CopyIfExists(Path.Combine(LoginDir(id), f), Path.Combine(data, f));
            WriteJson(Path.Combine(data, "config.json"), config);
            if (login["registry"] is { } entry)
            {
                var file = Path.Combine(data, "ant-device-registry.json");
                var registry = Read(file);
                registry[id] = entry.DeepClone();
                WriteJson(file, registry);
            }
        });
    }

    public void ClearLogin()
    {
        var data = DataDir();
        SaveLogin(data);
        WithRollback(data, () =>
        {
            var config = WithoutLogin(data);
            foreach (var f in CookieFiles) if (File.Exists(Path.Combine(data, f))) File.Delete(Path.Combine(data, f));
            WriteJson(Path.Combine(data, "config.json"), config);
        });
    }

    public void DeleteLogin(string id)
    {
        if (Guid.TryParseExact(id, "D", out _) && Directory.Exists(LoginDir(id))) Directory.Delete(LoginDir(id), true);
    }

    // Limits, read only from files Claude writes itself.
    static double? Num(JsonNode? node) => node is JsonValue v && v.TryGetValue(out double d) ? d : null;
    static DateTime? Date(JsonNode? node) => DateTimeOffset.TryParse(Text(node), out var d) ? d.UtcDateTime : null;
    static DateTime Unix(double ms) => DateTimeOffset.FromUnixTimeMilliseconds((long)ms).UtcDateTime;

    public List<(string Org, Limits Limits)> Samples()
    {
        var result = new List<(string, Limits)>();
        string data;
        try { data = DataDir(); } catch (RotateException) { return result; }
        if (Read(Path.Combine(data, "plan-usage-history.json"))["samples"] is not JsonArray list) return result;
        foreach (var item in list.OfType<JsonObject>())
            if (Num(item["t"]) is { } t && Text(item["org"]) is { } org && item["u"] is JsonObject { Count: > 0 } used)
                result.Add((org, new Limits(Num(used["fh"]), Num(used["sd"]), Unix(t))));
        return result;
    }

    static (string Account, Limits Limits)? CodeLimits(string file)
    {
        if (Read(file)["cachedUsageUtilization"] is not JsonObject cache || Text(cache["accountUuid"]) is not { } id
            || Num(cache["fetchedAtMs"]) is not { } at || cache["utilization"] is not JsonObject used) return null;
        var five = used["five_hour"] as JsonObject;
        var week = used["seven_day"] as JsonObject;
        return (id, new Limits(Num(five?["utilization"]), Num(week?["utilization"]), Unix(at), Date(five?["resets_at"]), Date(week?["resets_at"])));
    }

    public Dictionary<string, Limits> AllLimits(List<Profile> profiles)
    {
        var result = new Dictionary<string, Limits>();
        void Offer(string id, Limits value) { if (!result.TryGetValue(id, out var old) || old.At < value.At) result[id] = value; }
        var samples = Samples();
        foreach (var p in profiles)
        {
            if (p.Org != null && samples.Any(s => s.Org == p.Org)) Offer(p.Id, samples.Last(s => s.Org == p.Org).Limits);
            if (p.CodeDir != null && CodeLimits(Path.Combine(p.CodeDir, ".claude.json")) is { } own) Offer(p.Id, own.Limits);
        }
        if (CodeLimits(Path.Combine(home, ".claude.json")) is { } main && profiles.Any(p => p.Id == main.Account)) Offer(main.Account, main.Limits);
        return result;
    }

    // Claude Code: every profile gets its own CLAUDE_CONFIG_DIR.
    public string NewCodeDir(string name)
    {
        var clean = new string(name.ToLowerInvariant().Select(c => char.IsAsciiLetterOrDigit(c) ? c : '-').ToArray());
        clean = string.Join("-", clean.Split('-', StringSplitOptions.RemoveEmptyEntries));
        if (clean == "") clean = "profile";
        if (clean.Length > 32) clean = clean[..32];
        var root = Path.Combine(home, ".claude-rotate");
        // "p-" keeps reserved Windows names such as "con" or "nul" valid.
        var dir = Path.Combine(root, "p-" + clean);
        for (var n = 2; Directory.Exists(dir); n++) dir = Path.Combine(root, $"p-{clean}-{n}");
        Directory.CreateDirectory(dir);
        return dir;
    }

    public void OpenCode(Profile profile)
    {
        // The folder goes through the environment, so no text is ever pasted into a command line.
        var start = new ProcessStartInfo("cmd.exe", "/k claude") { UseShellExecute = false, CreateNoWindow = false, WorkingDirectory = home };
        start.Environment["CLAUDE_CONFIG_DIR"] = profile.CodeDir;
        Process.Start(start);
    }

    public sealed record Candidate(string Name, string? Desktop, string? Code);

    public List<Candidate> ImportCandidates(List<Profile> profiles)
    {
        var found = new List<Candidate>();
        if (Directory.Exists(appData))
            foreach (var dir in Directory.GetDirectories(appData, "Claude-*"))
                if (AccountIn(Read(Path.Combine(dir, "config.json"))) is { } id && profiles.All(p => p.Id != id))
                    found.Add(new(Path.GetFileName(dir)[7..], dir, null));
        if (Directory.Exists(home))
            foreach (var dir in Directory.GetDirectories(home, ".claude-*"))
                if (File.Exists(Path.Combine(dir, ".profile-name")) && profiles.All(p => p.CodeDir != dir))
                    found.Add(new(Path.GetFileName(dir)[8..], null, dir));
        return found;
    }

    // Cookies and tokens from another data folder are encrypted with that folder's own "Local State" key on Windows.
    // Moving them would not work, so Desktop logins are only listed and must be added by logging in.
    public void Import(Candidate c)
    {
        if (c.Code == null) throw new RotateException("On Windows a Desktop login is tied to its folder. Use Add account and log in once.");
        var profiles = LoadProfiles();
        profiles.Add(new Profile { Id = "code-" + Guid.NewGuid(), Name = c.Name, CodeDir = c.Code });
        SaveProfiles(profiles);
    }
}
