using System.Diagnostics;

namespace ClaudeRotate;

// Finds, closes and starts Claude Desktop. The Claude Code command has the same process name,
// so only a process that owns the Claude Desktop program file counts.
public static class ClaudeApp
{
    static string? PathOf(Process p)
    {
        try { return p.MainModule?.FileName; }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { return null; }
    }

    static bool IsDesktop(string? path) => path != null &&
        (path.Contains(@"\AnthropicClaude\", StringComparison.OrdinalIgnoreCase) ||
         path.Contains(@"\WindowsApps\Claude_", StringComparison.OrdinalIgnoreCase));

    static List<Process> Running() => Process.GetProcessesByName("claude").Where(p => IsDesktop(PathOf(p))).ToList();

    public static bool IsRunning => Running().Count > 0;

    // Asks the windows to close. Closing can leave Claude in the tray, so after a while the user is asked to quit it there.
    public static bool Quit(Func<bool> askUser)
    {
        foreach (var p in Running()) p.CloseMainWindow();
        if (Wait(8)) return true;
        return askUser() && Wait(30);
    }

    static bool Wait(int seconds)
    {
        for (var i = 0; i < seconds * 2; i++)
        {
            if (!IsRunning) return true;
            Thread.Sleep(500);
        }
        return false;
    }

    public static void Start()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var classic = Path.Combine(local, "AnthropicClaude", "claude.exe");
        if (File.Exists(classic)) { Process.Start(new ProcessStartInfo(classic) { UseShellExecute = true }); return; }
        var packages = Path.Combine(local, "Packages");
        var family = Directory.Exists(packages) ? Directory.GetDirectories(packages, "Claude_*").Select(Path.GetFileName).FirstOrDefault() : null;
        if (family != null) Process.Start(new ProcessStartInfo("explorer.exe", $@"shell:AppsFolder\{family}!Claude") { UseShellExecute = true });
        else MessageBox.Show("Please start Claude from the Start menu.", "ClaudeRotate");
    }
}
