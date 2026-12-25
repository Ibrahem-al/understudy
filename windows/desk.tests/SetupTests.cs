using System.Runtime.InteropServices.ComTypes;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.UI.Shell;

namespace Understudy.Tests;

/// <summary>What setup.ps1 leaves to the program.</summary>
public sealed class SetupTests : Checks
{
    private readonly string folder = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), $"us setup ä 日本 & (x) {Guid.NewGuid():N}")).FullName;
    public override void Dispose() { Directory.Delete(folder, true); base.Dispose(); }

    [Fact] public void RunsTheirCommands()
    {
        var file = Path.Combine(folder, "some agent.cmd");
        File.WriteAllText(file, "@echo off\r\necho first\r\necho got %1 %2 %3\r\n");
        Expect(Setup.Run(file, ["mcp", @"C:\a b\under&study^.exe", "(x)"]) is var said && said == "got \"mcp\" \"C:\\a b\\under&study^.exe\" \"(x)\"", said);
        Expect(Setup.Run(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "whoami.exe"), []).Contains('\\'));
        foreach (var bad in new[] { "%PATH%", "a\"b", "a\nb" }) { string? why = null; try { Setup.Run(file, [bad]); } catch (Failure e) { why = e.Message; } Expect(why != null, bad); }
        Expect(Setup.Tool("no-such-agent-at-all") == null);
    }
    [Fact] public void LinksFolders()
    {
        var (to, at) = (Path.Combine(folder, "real"), Path.Combine(folder, "some", "link"));
        Directory.CreateDirectory(to);
        File.WriteAllText(Path.Combine(to, "a.txt"), "here");
        Setup.Junction(at, to);
        Expect(File.ReadAllText(Path.Combine(at, "a.txt")) == "here" && new DirectoryInfo(at).LinkTarget == to, new DirectoryInfo(at).LinkTarget);
        Directory.Delete(at);
        Expect(!Directory.Exists(at) && File.Exists(Path.Combine(to, "a.txt")));
    }
    [Fact] public void MakesTheShortcut() => Loop.Run(async () =>
    {
        await Task.Yield();
        var at = Path.Combine(folder, "Understudy 日本.lnk");
        Setup.MakeShortcut(at);
        var l = (IShellLinkW)new ShellLink();
        ((IPersistFile)l).Load(at, 0);
        Expect(Read(l) is var (path, args) && path.Equals(Door.App, StringComparison.OrdinalIgnoreCase) && args == "--window", $"{Read(l)}");
    });
    private static unsafe (string, string) Read(IShellLinkW l)
    {
        Span<char> a = stackalloc char[1024], b = stackalloc char[1024];
        fixed (char* p = a, q = b) { l.GetPath(p, a.Length, null, 0); l.GetArguments(q, b.Length); }
        return (a[..Math.Max(0, a.IndexOf('\0'))].ToString(), b[..Math.Max(0, b.IndexOf('\0'))].ToString());
    }
}
