using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using Microsoft.Win32.SafeHandles;
using Windows.Win32;
using Windows.Win32.UI.Shell;

namespace Understudy.Windows;

/// <summary>What setup.ps1 leaves to the program, because a script can't do it with every letter that a path may have: the shortcut in the Start menu, the settings of agents, and the end of the app before an update.</summary>
public static class Setup
{
    // A test copy may be given another place for the agents' settings.
    private static string Place(string name, Environment.SpecialFolder usual) => Home.Test != null && Environment.GetEnvironmentVariable(name) is { Length: > 0 } s ? s : Environment.GetFolderPath(usual);
    public static Neighbours Here => new()
    {
        Home = Place("USERPROFILE", Environment.SpecialFolder.UserProfile), AppData = Place("APPDATA", Environment.SpecialFolder.ApplicationData),
        Tool = Tool, Run = Run, Link = Junction,
    };

    /// <summary>An agent's own command, also when this program's PATH is older than the agent.</summary>
    internal static string? Tool(string name)
    {
        string home = Place("USERPROFILE", Environment.SpecialFolder.UserProfile), local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string[] places = [Path.Combine(home, ".local", "bin"), .. (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Select(p => p.Trim('"')), Path.Combine(Place("APPDATA", Environment.SpecialFolder.ApplicationData), "npm"), Path.Combine(home, ".bun", "bin"), Path.Combine(local, "pnpm")];
        // What the Store puts there under this name can be an app with a window.
        foreach (var p in places.Where(p => Path.IsPathFullyQualified(p) && !p.Contains(@"\Microsoft\WindowsApps", StringComparison.OrdinalIgnoreCase)))
            foreach (var kind in new[] { ".exe", ".cmd", ".bat" })
                if (Path.Combine(p, name + kind) is var file && File.Exists(file)) return file;
        return null;
    }
    internal static string Run(string file, string[] args)
    {
        var i = new ProcessStartInfo { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, WorkingDirectory = Path.GetTempPath() };
        if (Path.GetExtension(file).ToLowerInvariant() is ".cmd" or ".bat")
        {
            // Such a file is read by cmd, for which these mean something also between quotes.
            if (args.Append(file).Any(a => a.AsSpan().IndexOfAny("\"%\r\n") >= 0)) throw new Failure("a % in a path can't be handed on to it");
            i.FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe");
            i.Arguments = $"/d /s /c \"{string.Join(' ', args.Prepend(file).Select(a => $"\"{a}\""))}\"";
        }
        else { i.FileName = file; foreach (var a in args) i.ArgumentList.Add(a); }
        try
        {
            using var p = Process.Start(i) ?? throw new Failure("it can't be started");
            p.StandardInput.Close();
            var (said, wrong) = (p.StandardOutput.ReadToEndAsync(), p.StandardError.ReadToEndAsync());
            if (!p.WaitForExit(60_000)) { p.Kill(true); return "it didn't end within a minute"; }
            if (!Task.WaitAll([said, wrong], 5_000)) return "";
            return Rx.Replace(said.Result + "\n" + wrong.Result, @"\x1b\[[0-9;?]*[A-Za-z]", "").Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).LastOrDefault() ?? "";
        }
        catch (Win32Exception e) { throw new Failure($"it can't be started: {e.Message}"); }
    }

    // MARK: Links

    [DllImport("kernel32.dll", EntryPoint = "CreateFileW", CharSet = CharSet.Unicode, SetLastError = true)] private static extern SafeFileHandle Open(string file, uint access, uint share, nint security, uint how, uint flags, nint template);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool DeviceIoControl(SafeFileHandle h, uint what, byte[] from, int size, nint to, int toSize, out int n, nint over);
    /// <summary>Makes a folder show up in a second place. A junction does that without the special rights that other links need.</summary>
    internal static void Junction(string at, string to)
    {
        to = Path.GetFullPath(to).TrimEnd('\\');
        if (!Rx.Is(to, @"^[A-Za-z]:\\")) throw new Failure("a folder on another computer can't be linked");
        Directory.CreateDirectory(at);
        try
        {
            using var h = Open(at, 0x4000_0000, 7, 0, 3, 0x0220_0000, 0); // GENERIC_WRITE, OPEN_EXISTING, the folder itself and not what it leads to
            if (h.IsInvalid) throw new Win32Exception();
            byte[] real = Encoding.Unicode.GetBytes(@"\??\" + to), shown = Encoding.Unicode.GetBytes(to);
            using var m = new MemoryStream();
            using (var w = new BinaryWriter(m, Encoding.Unicode, true))
            {
                w.Write(0xA000_0003); w.Write((ushort)(real.Length + shown.Length + 12)); w.Write((ushort)0); // IO_REPARSE_TAG_MOUNT_POINT
                w.Write((ushort)0); w.Write((ushort)real.Length); w.Write((ushort)(real.Length + 2)); w.Write((ushort)shown.Length);
                w.Write(real); w.Write((ushort)0); w.Write(shown); w.Write((ushort)0);
            }
            if (!DeviceIoControl(h, 0x0009_00A4, m.ToArray(), (int)m.Length, 0, 0, out _, 0)) throw new Win32Exception(); // FSCTL_SET_REPARSE_POINT
        }
        catch (Win32Exception e) { Directory.Delete(at); throw new Failure(e.Message); }
    }

    /// <summary>Understudy in the Start menu. It opens the window, not only the sign beside the clock.</summary>
    public static string Shortcut => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs, Environment.SpecialFolderOption.DoNotVerify), $"{Home.Name}.lnk");
    public static void MakeShortcut(string? at = null)
    {
        at ??= Shortcut;
        Directory.CreateDirectory(Path.GetDirectoryName(at)!);
        var l = (IShellLinkW)new ShellLink();
        l.SetPath(Door.App);
        l.SetArguments("--window");
        l.SetWorkingDirectory(Path.GetDirectoryName(Door.App)!);
        l.SetDescription("Does tasks for you in your browser and your apps");
        l.SetIconLocation(Door.App, 0);
        ((IPersistFile)l).Save(at, true);
        Marshal.FinalReleaseComObject(l);
    }

    // MARK: The end of the app

    /// <summary>The app's own window that nobody sees. Its name says which copy it belongs to.</summary>
    internal static string Ears => $"{Home.Name} {Wire.Name}";
    /// <summary>Asks the running app to end, as its own menu does. True when it doesn't run any more.</summary>
    public static bool Quit()
    {
        var h = PInvoke.FindWindowEx(default, default, null, Ears);
        if (h.IsNull) return true;
        try
        {
            using var p = Process.GetProcessById(Win.Pid(h));
            PInvoke.PostMessage(h, PInvoke.WM_CLOSE, 0, 0);
            return p.WaitForExit(10_000);
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or Win32Exception) { return PInvoke.FindWindowEx(default, default, null, Ears).IsNull; }
    }
}
