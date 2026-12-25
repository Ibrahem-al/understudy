using System.Runtime.CompilerServices;

namespace Understudy.Tests;

/// <summary>A PC with a few programs, so that the rules can be tested on every system.</summary>
internal sealed class SomeApps : IApps
{
    private static AppFacts A(string path, string title, string names = "", bool browser = false, bool installed = true) =>
        new(path, title, names.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Append(title.ToLowerInvariant()).Append(Path(path)).ToHashSet(), browser, installed);
    private static string Path(string p) => p[(p.LastIndexOf('\\') + 1)..].ToLowerInvariant().Replace(".exe", "");
    public static readonly AppFacts[] All =
    [
        A(@"C:\Windows\System32\cmd.exe", "Command Prompt", "windows command processor"), A(@"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe", "Windows PowerShell"),
        A(@"C:\Program Files\PowerShell\7\pwsh.exe", "PowerShell 7"), A("app:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", "Terminal", "windowsterminal,windows terminal"), A(@"C:\Windows\regedit.exe", "Registry Editor"),
        A(@"C:\Windows\System32\Taskmgr.exe", "Task Manager"), A("app:windows.immersivecontrolpanel!settings", "Settings", "systemsettings,windows settings"), A(@"C:\Windows\explorer.exe", "File Explorer", "windows explorer"),
        A(@"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", "Microsoft Edge", "", true), A(@"C:\Program Files\Google\Chrome\Application\chrome.exe", "Google Chrome", "", true), A(@"C:\Program Files\Mozilla Firefox\firefox.exe", "Firefox", "", true),
        A("app:Microsoft.WindowsNotepad_8wekyb3d8bbwe!App", "Notepad"), A("app:Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", "Calculator", "calculatorapp"), A("app:Microsoft.OutlookForWindows_8wekyb3d8bbwe!App", "Outlook", "olk,outlook (new)"),
        A(@"C:\Users\Émile\AppData\Local\Roblox\Versions\version-1\RobloxStudioBeta.exe", "Roblox Studio"), A(@"C:\Users\Émile\AppData\Local\slack\slack.exe", "Slack"), A(@"C:\Tools\Blender.exe", "Blender", "", false, false),
        // One that somebody renamed: what the program carries inside gives it away.
        A(@"C:\Users\Émile\Desktop\Notes.exe", "Notes", "cmd,windows command processor", false, false),
    ];
    public AppFacts? Find(string name)
    {
        var n = name.Trim().ToLowerInvariant().Replace('/', '\\');
        while (n.Contains(@"\..\")) n = Rx.Replace(n, @"\\[^\\]+\\\.\.\\", @"\", false);
        return All.FirstOrDefault(a => a.Path.ToLowerInvariant() == n) ?? (n.Contains('\\') ? null : All.FirstOrDefault(a => a.Names.Contains(n.EndsWith(".exe") ? n[..^4] : n)));
    }
    public bool IsFile(string path) => path.Contains('\\') && Find(path) == null && Rx.Has(path, @"\.\w{1,6}$") || Rx.Is(path, @"^/.*\.\w+$");
    [ModuleInitializer] internal static void Use()
    {
        // Never the folder or the pipe of an app that is installed here.
        Environment.SetEnvironmentVariable("UNDERSTUDY_HOME", System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us-home-{Environment.ProcessId}"));
        Rules.Apps = new SomeApps(); Session.Drawing = new Drawn();
    }
}
