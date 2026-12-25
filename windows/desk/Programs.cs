using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Xml.Linq;
using Microsoft.Win32;
using Windows.ApplicationModel;
using Windows.Win32;
using Windows.Win32.Storage.FileSystem;

namespace Understudy.Windows;

/// <summary>The programs on this PC: what the Start menu has, what Windows knows by a short name, and what each file says about itself.</summary>
public sealed class Programs : IApps
{
    /// <summary>One that the Start menu has. <c>Id</c>: how Windows starts it from there, with everything its shortcut says.</summary>
    internal sealed record Entry(AppFacts Facts, string Id, bool HasArguments);
    private volatile Dictionary<string, Entry> entries = new(StringComparer.OrdinalIgnoreCase);
    private volatile AppList list = new([]);
    private readonly System.Collections.Concurrent.ConcurrentDictionary<string, AppFacts?> files = new(StringComparer.OrdinalIgnoreCase);
    private Task? reading;
    private double read = double.NegativeInfinity;
    private static readonly string windows = Folder(Environment.SpecialFolder.Windows), local = Folder(Environment.SpecialFolder.LocalApplicationData), roaming = Folder(Environment.SpecialFolder.ApplicationData);
    private static readonly string[] installed = [.. new[] { Folder(Environment.SpecialFolder.ProgramFiles), Folder(Environment.SpecialFolder.ProgramFilesX86), Environment.GetEnvironmentVariable("ProgramW6432") ?? "", windows, Path.Combine(local, "Programs") }.Where(p => p.Length > 3).Distinct()];
    private static string Folder(Environment.SpecialFolder f) => Environment.GetFolderPath(f);
    private static bool IsUnder(string p, string folder) => folder != "" && p.StartsWith(folder.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);

    /// <summary>Reads the Start menu, unless that was done a moment ago. It takes about a second, so it is done before anybody asks.</summary>
    public Task Read(double notOlderThan = 0)
    {
        lock (files)
        {
            if (reading is { IsCompleted: false } r) return r;
            if (Awake.Now - read < notOlderThan) return Task.CompletedTask;
            var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var t = new Thread(() => { try { Take(StartMenu()); read = Awake.Now; done.SetResult(); } catch (Exception e) { Later.Trouble(e); done.SetResult(); } }) { IsBackground = true, Name = "programs" };
            t.SetApartmentState(ApartmentState.STA);
            t.Start();
            return reading = done.Task;
        }
    }
    private void Take(List<Entry> all)
    {
        Dictionary<string, Entry> d = new(StringComparer.OrdinalIgnoreCase);
        foreach (var e in all) d.TryAdd(e.Facts.Path, e);
        (entries, list) = (d, new(all.Select(e => e.Facts)));
        files.Clear();
    }

    // MARK: The Start menu

    private static List<Entry> StartMenu()
    {
        List<Entry> all = [];
        var browsers = Browsers();
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
        dynamic? folder = shell.NameSpace("shell:AppsFolder");
        if (folder == null) return all;
        foreach (dynamic item in folder.Items())
        {
            try
            {
                string title = item.Name, id = item.Path;
                if (id.Contains('!') && !id.Contains('\\')) { if (Packaged(id, title) is { } f) all.Add(new(f, id, false)); continue; }
                var target = item.ExtendedProperty("System.Link.TargetParsingPath") as string ?? (Path.IsPathRooted(id) ? id : null);
                var arguments = item.ExtendedProperty("System.Link.Arguments") as string ?? "";
                if (target != null && Path.GetFileName(target).Equals("Update.exe", StringComparison.OrdinalIgnoreCase) && Rx.Has(arguments, "--processStart")) (target, arguments) = (Newest(target, arguments), "");
                if (target == null || Real(target) is not { } path || !path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) continue;
                all.Add(new(Facts(path, title, browsers, true), id, arguments.Trim() != ""));
            }
            catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException or ArgumentException or IOException) { }
        }
        // The one without arguments is the program itself, and others are places in it.
        return [.. all.OrderBy(e => e.HasArguments)];
    }
    /// <summary>Some programs are started through one that brings them up to date first. The real one lies beside it, in a folder with its version.</summary>
    private static string? Newest(string updater, string arguments)
    {
        if (Rx.Make(@"--processStart[ =]+""?([^""\s]+\.exe)").Match(arguments) is not { Success: true } m || Path.GetDirectoryName(updater) is not { } home || !Directory.Exists(home)) return null;
        return Directory.EnumerateDirectories(home, "app-*").Select(d => (At: Path.Combine(d, m.Groups[1].Value), Version: Version.TryParse(Path.GetFileName(d)[4..].Split('-')[0], out var v) ? v : new Version())).Where(x => File.Exists(x.At)).OrderByDescending(x => x.Version).Select(x => x.At).FirstOrDefault();
    }
    /// <summary>One from the Store, or one that comes with Windows the same way.</summary>
    private static AppFacts? Packaged(string id, string title)
    {
        HashSet<string> names = [title.ToLowerInvariant(), id.Split('_', '!')[0].ToLowerInvariant()];
        var path = "app:" + id;
        try
        {
            var p = AppInfo.GetFromAppUserModelId(id).Package;
            var home = p.InstalledPath;
            // What Windows itself says this package starts, by its real name.
            var app = XDocument.Load(Path.Combine(home, "AppxManifest.xml")).Descendants().FirstOrDefault(e => e.Name.LocalName == "Application" && (string?)e.Attribute("Id") == id[(id.IndexOf('!') + 1)..]);
            if ((string?)app?.Attribute("Executable") is { Length: > 0 } exe)
            {
                var file = Path.Combine(home, exe);
                names.UnionWith(Inside(file));
                // Windows's own settings are known by their file everywhere else.
                if (Path.GetFileName(file).Equals("SystemSettings.exe", StringComparison.OrdinalIgnoreCase)) path = file;
            }
        }
        catch (Exception e) when (e is COMException or IOException or UnauthorizedAccessException or ArgumentException or System.Xml.XmlException or InvalidOperationException) { }
        return new(path, title, names);
    }

    // MARK: Files

    /// <summary>What a program calls itself: that stays when somebody renames or copies it.</summary>
    private static IEnumerable<string> Inside(string path)
    {
        List<string?> all = [Path.GetFileName(path)];
        try { var i = FileVersionInfo.GetVersionInfo(path); all.AddRange([i.FileDescription, i.ProductName, i.OriginalFilename, i.InternalName]); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        // The language files of Windows's own programs are called "cmd.exe.mui".
        return all.OfType<string>().Select(s => Rx.Replace(s.Trim().ToLowerInvariant(), @"(\.exe)?(\.mui)?$", "")).Where(s => s != "");
    }
    private static AppFacts Facts(string path, string? title, IReadOnlySet<string> browsers, bool isInStart)
    {
        HashSet<string> names = [.. Inside(path)];
        string? described = null;
        try { described = FileVersionInfo.GetVersionInfo(path).FileDescription?.Trim(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        title ??= Path.GetFileName(path).Equals("explorer.exe", StringComparison.OrdinalIgnoreCase) ? "File Explorer" : described is { Length: > 0 and < 60 } ? described : Path.GetFileNameWithoutExtension(path);
        names.Add(title.ToLowerInvariant());
        var home = Path.GetDirectoryName(path) ?? "";
        // A browser lies there with helpers of its own, and each of them opens the web too.
        var isBrowser = browsers.Any(b => b.Equals(path, StringComparison.OrdinalIgnoreCase) || Path.GetDirectoryName(b) is { Length: > 3 } d && !d.Equals(windows, StringComparison.OrdinalIgnoreCase) && !d.Equals(Folder(Environment.SpecialFolder.System), StringComparison.OrdinalIgnoreCase) && (d.Equals(home, StringComparison.OrdinalIgnoreCase) || IsUnder(home, d)));
        var isInstalled = installed.Any(f => IsUnder(path, f)) || isInStart && (IsUnder(path, local) || IsUnder(path, roaming)) && !IsUnder(path, Path.GetTempPath());
        return new(path, title, names, isBrowser, isInstalled);
    }
    /// <summary>The files of all programs that Windows has down for opening web addresses.</summary>
    internal static HashSet<string> Browsers()
    {
        HashSet<string> all = new(StringComparer.OrdinalIgnoreCase);
        foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
            foreach (var at in new[] { @"SOFTWARE\Clients\StartMenuInternet", @"SOFTWARE\WOW6432Node\Clients\StartMenuInternet" })
            {
                using var k = root.OpenSubKey(at);
                foreach (var n in k?.GetSubKeyNames() ?? []) { using var c = k!.OpenSubKey(n + @"\shell\open\command"); if (c?.GetValue(null) is string s && Program(s) is { } p && Real(p) is { } r) all.Add(r); }
            }
        return all;
    }
    /// <summary>The program in a command line.</summary>
    internal static string? Program(string command)
    {
        var c = Environment.ExpandEnvironmentVariables(command.Trim());
        if (c.StartsWith('"')) return c.IndexOf('"', 1) is > 0 and var e ? c[1..e] : null;
        return c.IndexOf(".exe", StringComparison.OrdinalIgnoreCase) is > 0 and var i ? c[..(i + 4)] : c.Split(' ')[0];
    }
    /// <summary>Where a file really lies, whatever links and short names lead there. Null when there is none, or when it is on another computer.</summary>
    internal static unsafe string? Real(string path)
    {
        if (path.Contains('%')) path = Environment.ExpandEnvironmentVariables(path);
        if (!Rx.Is(path.Replace('/', '\\'), @"^[A-Za-z]:\\")) return null;
        try
        {
            using var f = File.OpenHandle(Path.GetFullPath(path), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            Span<char> b = new char[2048];
            var n = PInvoke.GetFinalPathNameByHandle(f, b, GETFINALPATHNAMEBYHANDLE_FLAGS.VOLUME_NAME_DOS);
            if (n == 0 || n >= b.Length) return Path.GetFullPath(path);
            var s = new string(b[..(int)n]);
            return s.StartsWith(@"\\?\UNC\") ? null : s.StartsWith(@"\\?\") ? s[4..] : s;
        }
        // Not everybody may read every program, and then its name has to do.
        catch (UnauthorizedAccessException) { return File.Exists(path) ? Path.GetFullPath(path) : null; }
        catch (Exception e) when (e is IOException or ArgumentException or NotSupportedException) { return null; }
    }

    public bool IsFile(string path) => Rules.IsLocalPath(path) && File.Exists(path) && Real(path) != null;
    public AppFacts? Find(string name)
    {
        name = name.Trim();
        if (name == "") return null;
        if (name.StartsWith("app:", StringComparison.OrdinalIgnoreCase)) return entries.TryGetValue(name, out var e) ? e.Facts : files.GetOrAdd(name, n => Packaged(n[4..], n[4..].Split('_', '!')[0].Split('.')[^1]));
        if (name.Contains('\\') || name.Contains('/')) return Real(name) is { } p && p.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? Of(p) : null;
        if (list.Find(name) is { } f) return f.Path.StartsWith("app:") ? f : Find(f.Path);
        // Names that one can type into the Run dialog.
        var bare = Rules.Title(name);
        if (!Rx.Is(bare, @"^[\w .+-]{2,60}$")) return null;
        {
            var n = bare;
            foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
            {
                using var k = root.OpenSubKey($@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{n}.exe");
                if (k?.GetValue(null) is string s && Real(s.Trim('"')) is { } p) return Find(p);
            }
            return new[] { Folder(Environment.SpecialFolder.System), windows }.Select(d => Path.Combine(d, n + ".exe")).FirstOrDefault(File.Exists) is { } own ? Find(own) : null;
        }
    }
    /// <summary>What a file says about itself now: another one can have taken its place since the last time.</summary>
    private AppFacts Of(string path)
    {
        var i = new FileInfo(path);
        return files.GetOrAdd($"{path}|{i.Length}|{i.LastWriteTimeUtc.Ticks}|{i.CreationTimeUtc.Ticks}", _ => Facts(path, entries.TryGetValue(path, out var e) ? e.Facts.Title : null, Browsers(), e != null))!;
    }
    public IEnumerable<AppFacts> All => entries.Values.Select(e => e.Facts);
    internal Entry? Start(string path) => entries.GetValueOrDefault(path);
}
