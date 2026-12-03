using System.Drawing.Drawing2D;
using Microsoft.Win32;

namespace ClaudeRotate;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (args.Contains("--self-test")) return SelfTest.Run() ? 0 : 1;
        using var mutex = new Mutex(true, "ClaudeRotate.SingleInstance", out var first);
        if (!first) return 0;
        ApplicationConfiguration.Initialize();
        Application.Run(new Tray());
        return 0;
    }
}

sealed class Tray : ApplicationContext
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    readonly Core core = Core.ForThisUser();
    readonly NotifyIcon icon;
    readonly Control ui = new();
    readonly System.Windows.Forms.Timer timer = new() { Interval = 10_000 };
    List<Profile> profiles = [];
    string? current;
    string? pendingName;
    (string Id, DateTime Since)? seen;
    bool busy;

    public Tray()
    {
        _ = ui.Handle;
        icon = new NotifyIcon { Icon = MakeIcon(), Text = "ClaudeRotate", Visible = true, ContextMenuStrip = new ContextMenuStrip { ShowItemToolTips = true } };
        icon.ContextMenuStrip.Opening += (_, e) => { Build(); e.Cancel = false; };
        icon.MouseClick += (_, e) =>
        {
            // The same menu on left click. NotifyIcon positions it correctly only through this method.
            if (e.Button == MouseButtons.Left)
                typeof(NotifyIcon).GetMethod("ShowContextMenu", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)?.Invoke(icon, null);
        };
        timer.Tick += (_, _) => Reload();
        timer.Start();
        Reload();
    }

    static Icon MakeIcon()
    {
        using var bitmap = new Bitmap(32, 32);
        using var g = Graphics.FromImage(bitmap);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using var brush = new SolidBrush(Color.FromArgb(37, 99, 235));
        g.FillEllipse(brush, 1, 1, 30, 30);
        using var pen = new Pen(Color.White, 3) { EndCap = LineCap.ArrowAnchor };
        g.DrawArc(pen, 8, 8, 16, 16, 200, 140);
        g.DrawArc(pen, 8, 8, 16, 16, 20, 140);
        return Icon.FromHandle(bitmap.GetHicon());
    }

    void Reload()
    {
        if (busy) return;
        profiles = core.LoadProfiles();
        current = core.CurrentAccount();
        if (current != null && profiles.All(p => p.Id != current))
        {
            profiles.Add(new Profile { Id = current, Name = pendingName ?? $"Account {profiles.Count(p => !p.CodeOnly) + 1}" });
            pendingName = null;
            Save();
        }
        LearnOrg();
        var l = current != null && core.AllLimits(profiles).TryGetValue(current, out var v) ? v : null;
        icon.Text = l == null ? "ClaudeRotate" : $"ClaudeRotate: 5h {l.ShownSession():0}%, week {(l.ShownWeek() is { } w ? $"{w:0}%" : "?")}";
    }

    // Claude's limits file names organizations, not accounts. A sample written while
    // an account is logged in tells which organization belongs to it.
    void LearnOrg()
    {
        if (current == null) { seen = null; return; }
        if (seen?.Id != current) seen = (current, DateTime.UtcNow);
        var samples = core.Samples();
        if (samples.Count == 0 || samples[^1].Limits.At <= seen!.Value.Since) return;
        var org = samples[^1].Org;
        var mine = profiles.First(p => p.Id == current);
        if (mine.Org == org || profiles.Any(p => p.Org == org)) return;
        mine.Org = org;
        Save();
    }

    void Save() { try { core.SaveProfiles(profiles); } catch (Exception e) { Error("Could not save the account list", e.Message); } }

    void Build()
    {
        Reload();
        var menu = icon.ContextMenuStrip!;
        menu.Items.Clear();
        var limits = core.AllLimits(profiles);
        foreach (var p in profiles)
        {
            limits.TryGetValue(p.Id, out var l);
            var item = new ToolStripMenuItem($"{p.Name.Replace("&", "&&")}    5h {(l == null ? "?" : $"{l.ShownSession():0}%")}   week {(l?.ShownWeek() is { } w ? $"{w:0}%" : "?")}")
            {
                Checked = p.Id == current, Enabled = !busy,
                ToolTipText = l == null ? "Claude has not saved limits yet" : $"Saved by Claude at {l.At.ToLocalTime():g}",
            };
            if (!p.CodeOnly) item.DropDownItems.Add(p.Id == current ? "Open Claude" : "Switch Claude to this account", null, (_, _) => Select(p));
            item.DropDownItems.Add("Open Claude Code", null, (_, _) => OpenCode(p));
            item.DropDownItems.Add("Rename…", null, (_, _) => Rename(p));
            var remove = item.DropDownItems.Add("Remove…", null, (_, _) => Remove(p));
            remove.Enabled = p.Id != current;
            menu.Items.Add(item);
        }
        if (profiles.Count == 0) menu.Items.Add("Log in to Claude. Your account will show up here.").Enabled = false;
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Add Claude account…", null, (_, _) => AddDesktop()).Enabled = !busy;
        menu.Items.Add("Add Claude Code profile…", null, (_, _) => AddCode());
        menu.Items.Add("Import profiles…", null, (_, _) => ImportAll());
        menu.Items.Add("Clean up…", null, (_, _) => new CleanupForm(core, Restart).Show()).Enabled = !busy;
        menu.Items.Add(new ToolStripSeparator());
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        var auto = new ToolStripMenuItem("Open at login") { Checked = key?.GetValue("ClaudeRotate") != null };
        auto.Click += (_, _) => SetAutostart(!auto.Checked);
        menu.Items.Add(auto);
        menu.Items.Add("Quit ClaudeRotate", null, (_, _) => { icon.Visible = false; ExitThread(); });
    }

    static void SetAutostart(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) key.SetValue("ClaudeRotate", $"\"{Environment.ProcessPath}\""); else key.DeleteValue("ClaudeRotate", false);
    }

    static void Error(string title, string text) => MessageBox.Show(text, title, MessageBoxButtons.OK, MessageBoxIcon.Warning);

    void Restart(Action change)
    {
        if (busy) return;
        busy = true;
        Task.Run(() =>
        {
            string? failure = null;
            var quit = ClaudeApp.Quit(() => (bool)ui.Invoke(() => MessageBox.Show(
                "Claude is still running in the tray. Right-click its icon and choose Quit, then press OK.", "ClaudeRotate", MessageBoxButtons.OKCancel) == DialogResult.OK));
            if (quit) { try { change(); } catch (Exception e) { failure = e.Message + "\n\nYour previous login was kept."; } }
            else failure = "Claude did not quit. Nothing was changed.";
            ui.Invoke(() =>
            {
                busy = false;
                if (quit) ClaudeApp.Start();
                if (failure != null) { pendingName = null; Error("That did not work", failure); }
                Reload();
            });
        });
    }

    void Select(Profile p) { if (p.Id == current) ClaudeApp.Start(); else Restart(() => core.SwitchLogin(p.Id)); }

    void OpenCode(Profile p)
    {
        try
        {
            if (p.CodeDir == null) { p.CodeDir = core.NewCodeDir(p.Name); Save(); }
            core.OpenCode(p);
        }
        catch (Exception e) { Error("Could not open Claude Code", e.Message); }
    }

    void AddDesktop()
    {
        if (Prompt.Ask("Add a Claude account", "Claude will restart on the login screen. Name:") is not { } name) return;
        pendingName = name;
        Restart(core.ClearLogin);
    }

    void AddCode()
    {
        if (Prompt.Ask("Add a Claude Code profile", "It gets its own folder and login. Name:") is not { } name) return;
        try { profiles.Add(new Profile { Id = "code-" + Guid.NewGuid(), Name = name, CodeDir = core.NewCodeDir(name) }); Save(); }
        catch (Exception e) { Error("Could not create the profile", e.Message); }
    }

    void Rename(Profile p) { if (Prompt.Ask("Rename", "Name:", p.Name) is { } name) { p.Name = name; Save(); } }

    void Remove(Profile p)
    {
        if (MessageBox.Show($"The saved login of “{p.Name}” is deleted from this PC and cannot be recovered. Claude Code folders are kept.",
            "Remove account?", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK) return;
        core.DeleteLogin(p.Id);
        profiles.Remove(p);
        Save();
    }

    void ImportAll()
    {
        var found = core.ImportCandidates(profiles);
        if (found.Count == 0) { Error("Nothing to import", "No new profiles were found."); return; }
        var notes = new List<string>();
        foreach (var c in found) { try { core.Import(c); notes.Add(c.Name + ": imported"); } catch (Exception e) { notes.Add(c.Name + ": " + e.Message); } }
        Reload();
        MessageBox.Show(string.Join("\n", notes), "Import");
    }
}

static class Prompt
{
    public static string? Ask(string title, string text, string value = "")
    {
        using var form = new Form { Text = title, ClientSize = new Size(380, 110), FormBorderStyle = FormBorderStyle.FixedDialog, StartPosition = FormStartPosition.CenterScreen, MaximizeBox = false, MinimizeBox = false, TopMost = true };
        var label = new Label { Text = text, Location = new Point(12, 12), Size = new Size(356, 20) };
        var box = new TextBox { Text = value, Location = new Point(12, 36), Width = 356, MaxLength = 40 };
        var ok = new Button { Text = "OK", DialogResult = DialogResult.OK, Location = new Point(212, 72) };
        var cancel = new Button { Text = "Cancel", DialogResult = DialogResult.Cancel, Location = new Point(293, 72) };
        form.Controls.AddRange([label, box, ok, cancel]);
        form.AcceptButton = ok;
        form.CancelButton = cancel;
        return form.ShowDialog() == DialogResult.OK && box.Text.Trim() != "" ? box.Text.Trim() : null;
    }
}

sealed class CleanupForm : Form
{
    public CleanupForm(Core core, Action<Action> restart)
    {
        Text = "Clean up";
        ClientSize = new Size(600, 380);
        StartPosition = FormStartPosition.CenterScreen;
        var list = new CheckedListBox { Dock = DockStyle.Fill, CheckOnClick = true };
        var button = new Button { Text = "Move selected to the Recycle Bin", Dock = DockStyle.Bottom, Height = 40 };
        Controls.Add(list);
        Controls.Add(button);
        // Nothing is selected for the user.
        Shown += async (_, _) => list.Items.AddRange((await Task.Run(() => Cleanup.Find(core))).Cast<object>().ToArray());
        button.Click += (_, _) =>
        {
            var items = list.CheckedItems.Cast<Junk>().ToList();
            if (items.Count == 0 || MessageBox.Show($"Move {items.Count} folder(s) to the Recycle Bin?", "Clean up", MessageBoxButtons.OKCancel) != DialogResult.OK) return;
            void Work()
            {
                var failed = new List<string>();
                foreach (var item in items) { try { Cleanup.Clean(item); } catch (Exception e) { failed.Add(item.Title + ": " + e.Message); } }
                if (failed.Count > 0) MessageBox.Show(string.Join("\n", failed), "Some items were skipped");
            }
            if (items.Any(i => i.Repo == null)) restart(Work); else Work();
            Close();
        };
    }
}
