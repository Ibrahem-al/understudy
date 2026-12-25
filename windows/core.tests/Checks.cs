global using System.Text.Json.Nodes;
global using Xunit;
global using static Understudy.Tests.Make;
using System.Runtime.CompilerServices;
using System.Text.Json;

namespace Understudy.Tests;

/// <summary>Goes on after a failed check and lists all of them at the end, because most tests here go through long lists of sentences.</summary>
public abstract class Checks : IDisposable
{
    private readonly List<string> failed = [];
    protected void Expect(bool ok, string? about = null, [CallerArgumentExpression(nameof(ok))] string what = "", [CallerLineNumber] int line = 0) { if (!ok) lock (failed) failed.Add($"{line}: {about ?? what.Cut(300)}"); }
    protected void Fail(string about, [CallerLineNumber] int line = 0) => Expect(false, about, "", line);
    /// <summary>Waits for something that has to happen by itself.</summary>
    protected async Task Eventually(string what, Func<bool> f, int tries = 300, [CallerLineNumber] int line = 0) { for (var i = 0; i < tries; i++) { if (f()) return; await Task.Delay(10); } Fail($"never happened: {what}", line); }
    protected static async Task<bool> Throws<T>(Func<Task> what) where T : Exception { try { await what(); return false; } catch (T) { return true; } }
    public virtual void Dispose()
    {
        GC.SuppressFinalize(this);
        if (failed.Count > 0) Assert.Fail($"{failed.Count} failed:\n" + string.Join('\n', failed.Take(60)));
    }
}

public static class Make
{
    public static Uri U(string s) => Links.Parse(s) ?? throw new Failure($"not an address: {s}");
    /// <summary>What the model sends: names and values in turn.</summary>
    public static object[] D(params object[] pairs) => pairs;
    public static JsonElement Json(object[] pairs) => JsonSerializer.SerializeToElement(Enumerable.Range(0, pairs.Length / 2).ToDictionary(i => (string)pairs[2 * i], i => pairs[2 * i + 1]));
    public static Act A(object[] pairs) => Act.From(Json(pairs));
    public static Control C(string role = "", string name = "", bool secret = false, bool card = false, bool message = false, string? submits = null, string around = "", string language = "") => new(role, name, secret, card, message, submits, around, false, language);
    /// <summary>What comes through the pipe.</summary>
    public static JsonObject O(params object[] pairs) => (JsonObject)JsonSerializer.SerializeToNode(Enumerable.Range(0, pairs.Length / 2).ToDictionary(i => (string)pairs[2 * i], i => pairs[2 * i + 1]))!;
    public static int Id(this JsonObject o) => (int)o["id"]!;
    public static string Temp(string name = "tasks") => System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us-{name}-{Guid.NewGuid()}.json");
    public static string Text(object[] pairs) => string.Join(' ', pairs);
}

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
