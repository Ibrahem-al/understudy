using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>Every test here is one of these. They use the mouse, the keyboard, the volume and the browsers of the PC they run on, so on somebody's own PC they only run when that is really wanted: with UNDERSTUDY_SCREEN_TESTS=1.</summary>
[AttributeUsage(AttributeTargets.Method)]
public class FactAttribute : Xunit.FactAttribute
{
    internal static string? No { get; } = Environment.GetEnvironmentVariable("GITHUB_ACTIONS") == "true" || Environment.GetEnvironmentVariable("UNDERSTUDY_SCREEN_TESTS") == "1" ? null : "It takes over the mouse, the keyboard and the browsers of this PC. To let it: UNDERSTUDY_SCREEN_TESTS=1";
    public FactAttribute() => Skip = No;
}

/// <summary>Tests with real windows. They take the mouse and the keyboard, one after the other.</summary>
public abstract class Real : Checks
{
    internal static readonly Programs Programs = new();
    internal static readonly Desktop Desktop = new(Programs);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(nint context);
    [ModuleInitializer] internal static void Use()
    {
        SetProcessDpiAwarenessContext(-4); // as the app does it: places are in real pixels
        // Never the folder or the pipe of an app that is installed here.
        Environment.SetEnvironmentVariable("UNDERSTUDY_HOME", Path.Combine(Path.GetTempPath(), $"us-home-{Environment.ProcessId}"));
        Later.Trouble = e => Console.Error.WriteLine(e);
        Rules.Apps = Programs;
        Session.Drawing = new Pictures();
    }
    protected static void Go(Func<Task> what, [CallerMemberName] string name = "") => Loop.Run(async () =>
    {
        await NoMenu();
        Shots.Note($"{name} begins with {InFront}");
        try { await what(); } finally { Shots.Note($"{name} ends with {InFront}"); }
    });
    private static string InFront => Win.Front is { IsNull: false } f ? $"“{Win.Title(f)}” of {Path.GetFileName(Win.Program(Win.Pid(f)))} in front" : "nothing in front";
    /// <summary>On a machine that has just been set up, the Start menu opens by itself, over everything, and on one of GitHub's it doesn't always go when it is told to.</summary>
    protected static async Task NoMenu()
    {
        // And its question about Linux comes when it likes.
        if (Environment.GetEnvironmentVariable("GITHUB_ACTIONS") == "true") foreach (var x in Process.GetProcessesByName("wsl")) using (x) try { x.Kill(); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        for (var k = 0; k < 8 && Win.Program(Win.Pid(Win.Front)) is { } p && Rx.Has(p, "StartMenuExperienceHost|SearchHost|CortanaUI|StartExperiencesApp|ShellExperienceHost"); k++)
        {
            await Send.Press("escape", 0, () => { });
            await Task.Delay(400);
            if (k < 2 || Environment.GetEnvironmentVariable("GITHUB_ACTIONS") != "true") continue;
            Shots.Screen("menu.png", new(0, 0, 1920, 1080));
            foreach (var x in Process.GetProcesses()) using (x) if (Rx.Is(x.ProcessName, "^(StartMenuExperienceHost|SearchHost|StartExperiencesApp|ShellExperienceHost)$")) try { x.Kill(); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
            await Task.Delay(800);
        }
    }
    /// <summary>What a task of the user's own has that is at work before them.</summary>
    protected static Pass Begun(bool hands = true) { var p = new Pass(); p.Begin(); p.Hands(hands); return p; }
    protected static async Task<bool> Until(Func<Task<bool>> f, double limit = 5) { for (var end = Awake.Now + limit; Awake.Now < end; await Task.Delay(40)) if (await f()) return true; return false; }
}

/// <summary>The practice app, started anew for one test.</summary>
internal sealed class Practice : IAsyncDisposable
{
    private static readonly string exe = Understudy.Windows.Programs.Real(Path.Combine(AppContext.BaseDirectory, "Practice.exe"))!;
    public AppSurface App { get; private set; } = null!;
    public RealApp Real { get; private set; } = null!;
    public Pass Pass { get; private set; } = null!;
    public static string Exe => exe;
    /// <param name="isOld">As an app that knows nothing of displays where everything is larger.</param>
    public static async Task<Practice> Open(string? file = null, Pass? pass = null, bool isOld = false)
    {
        if (isOld)
        {
            var i = new ProcessStartInfo(exe) { UseShellExecute = false };
            i.Environment["__COMPAT_LAYER"] = "DPIUNAWARE";
            using var its = Process.Start(i)!;
            // Until its window is there, or a second one would be started.
            for (var end = Awake.Now + 15; Awake.Now < end && !Win.All().Any(h => Win.Pid(h) == its.Id && Win.IsProper(h)); await Task.Delay(50)) { }
        }
        var p = new Practice { Pass = pass ?? new Pass() };
        if (pass == null) { p.Pass.Begin(); p.Pass.Hands(true); }
        p.Real = (RealApp)await Tests.Real.Desktop.Work(exe, file == null ? [] : [file], p.Pass, false, default);
        p.App = new AppSurface(p.Real, p.Pass, file == null ? null : [file]);
        for (var end = Awake.Now + 15; Awake.Now < end && !(await p.App.Read()).Text.Contains("Press me"); await Task.Delay(50)) { }
        return p;
    }
    public async Task<string> Text() => (await App.Read()).Text;
    /// <summary>What the app itself says has happened in it.</summary>
    public async Task<string> Said() => (await Real.Look()).SelectMany(n => n.All()).FirstOrDefault(n => n.Id == "said")?.Name ?? "";
    public async Task<bool> Says(string what, double limit = 5)
    {
        looked.Clear();
        for (var began = Awake.Now; ; await Task.Delay(40))
        {
            var from = Awake.Now;
            var said = await Said();
            looked.Add($"{from - began:0.00} to {Awake.Now - began:0.00} s: {said}");
            if (said.EndsWith(": " + what, StringComparison.Ordinal)) return true;
            if (from - began > limit) return false;
        }
    }
    private readonly List<string> looked = [];
    /// <summary>What was seen while something was waited for.</summary>
    public string Why() => string.Join('\n', looked.Count > 12 ? [.. looked.Take(6), "…", .. looked.TakeLast(6)] : looked);
    /// <summary>The number of the control with this name, as the model would find it.</summary>
    public async Task<int> Id(string name, string role = "[a-z ]+")
    {
        var (text, n) = (await Text(), System.Text.RegularExpressions.Regex.Escape(name));
        var m = Rx.Make($@"\[(\d+) {role} ""{n}").Match(text);
        if (!m.Success) m = Rx.Make($@"\[(\d+) row\][^\n]*{n}\b").Match(text);
        return m.Success ? int.Parse(m.Groups[1].Value) : throw new Failure($"no {role} {name} in\n{text}");
    }
    public async Task<string?> Do(params object[] act)
    {
        var a = Make.A(act);
        await App.About(a);
        return await App.Do(a);
    }
    public ValueTask DisposeAsync() { try { using var p = Process.GetProcessById(Real.Pid); p.Kill(); p.WaitForExit(3000); } catch (Exception e) when (e is ArgumentException or InvalidOperationException) { } return ValueTask.CompletedTask; }
}
