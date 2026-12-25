using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using Windows.Win32.UI.Shell;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Windows;

/// <summary>A program with windows on the user's screen, for a task that works in it.</summary>
internal sealed class RealApp : Reach, IApp
{
    public string Path { get; }
    public string Title { get; }
    public int Pid { get; }
   
    /// <summary>Things on the screen that nobody presses anything in: a word about what lies under the mouse, a shadow, what helps with typing Chinese.</summary>
    private static readonly HashSet<string> nothing = ["tooltips_class32", "SysShadow", "MSCTFIME UI", "IME", "Default IME", "CiceroUIWndFrame", "GDI+ Hook Window Class"];
    public RealApp(string path, string title, int pid, Pass pass) : base(new("reads " + title), new("presses in " + title), pass) => (Path, Title, Pid) = (path, title, pid);
    protected override bool IsPage => false;
    public bool HasQuit => Win.HasEnded(Pid);
    private bool IsOurs(HWND h) => Win.Real(h) == Pid;
    /// <summary>The window that the user would see in front, or a sleeping one when there is no other.</summary>
    private HWND Main { get { var all = Win.All().Where(h => IsOurs(h) && Win.IsProper(h)).ToList(); return all.FirstOrDefault(h => !Win.IsMinimised(h), all.FirstOrDefault()); } }
    protected override HWND Window => Main;
    /// <summary>A question of Windows itself, such as for a file, belongs to the window it was asked in.</summary>
    protected override bool IsHere(HWND h) => IsOurs(h) || IsOurs(Win.Root(h));
    public bool IsInFront => IsFront;

    /// <summary>A window can close while it is being read, and then it is read as it is without it.</summary>
    public override async Task<List<Node>> Look()
    {
        for (var k = 0; ; k++)
        {
            try { return await Once(); }
            catch (Eyes.Gone) when (k < 3 && !HasQuit) { await Task.Delay(60); }
        }
    }
    private async Task<List<Node>> Once()
    {
        if (HasQuit) throw new Quit(Title);
        if (Win.IsAbove(Pid)) throw Win.Above(Title);
        var main = Main;
        if (main.IsNull) return [];
        if (Win.IsMinimised(main) && Pass.MayTouch) await ComeForward();
        // The top one comes first here and last there. What isn't a window of its own lies on one: menus, lists that open, dialogs.
        var on = Win.All().Where(h => h != main && !Win.IsMinimised(h) && !nothing.Contains(Win.Class(h)) && (Win.Root(h) == main || IsOurs(h) && !Win.IsProper(h) && !Win.IsDesktop(h)) && Win.Pid(h) != Win.Us && !Win.Frame(h).IsEmpty).Reverse().ToList();
        return await Eyes.Do(() =>
        {
            List<Node> all = [Eyes.Node(Eyes.Whole(main), false)];
            // Windows counts an edge that one doesn't see as part of the window. Its picture is without it, and places are counted from the picture's corner.
            if (Win.Frame(main) is { IsEmpty: false } seenAs) all[0].Rect = seenAs;
            var seen = all[0].All().Select(n => n.Key).ToHashSet();
            foreach (var h in on)
            {
                // Windows asks for a password there, or for a yes as administrator. That is nobody's but the user's.
                if (Win.Pid(h) != Pid && (Win.IsAbove(Win.Pid(h)) || Win.IsDesktop(h))) continue;
                try
                {
                    var e = Eyes.Few(h);
                    if (seen.Contains(Eyes.Key(e))) continue;
                    var isDialog = Win.Class(h) == "#32770" || !Win.Owner(h).IsNull && (Win.Style(h) & (uint)WINDOW_STYLE.WS_DLGFRAME) != 0;
                    var n = Eyes.Node(Eyes.Whole(h), false, isDialog);
                    // An empty layer that only casts a shadow says nothing.
                    if (n.Children.Count == 0 && n.Name == "") continue;
                    all.Add(n);
                    seen.UnionWith(n.All().Select(x => x.Key));
                }
                catch (Eyes.Gone) { } // closed just now
            }
            Reading.GiveKeyboard(all, Eyes.Focused() is { } has ? Eyes.Key(has) : null);
            return all;
        });
    }
    public async Task<List<Node>> Others()
    {
        var main = Main;
        var all = Win.All().Where(h => h != main && IsOurs(h) && Win.IsProper(h) && Win.Title(h) != "").ToList();
        return await Eyes.Do(() => all.Select(h => new Node { Key = $"window {Win.N(h)}", Type = Node.Window, Name = Win.Title(h), Rect = Win.Frame(h), Handle = h }).ToList());
    }
    public override async Task<bool> Raise(Node window)
    {
        if (window.Handle is not HWND h) return true; // the one that is read is the one in front
        if (Pass.Refusal is { } no) throw new Failure(no);
        if (!Pass.MayTouch) throw new NeedsHands();
        return await Bring(h);
    }
    public override async Task<Node?> Focused()
    {
        if (!IsFront) { if (!Pass.MayTouch) return null; await ToFront(); }
        return await Eyes.Do(() => Eyes.Focused() is { } e && IsFront ? Eyes.Node(e, false) : null);
    }
    protected override async Task<(IUIAutomationElement? First, string End)> Within(bool isAsked) => (isAsked && Main is { IsNull: false } m ? await Eyes.Do(() => First(Eyes.Whole(m))) : null, "");
    /// <summary>The biggest thing in the window that can be scrolled.</summary>
    private static IUIAutomationElement? First(IUIAutomationElement e)
    {
        (IUIAutomationElement? E, double Size) best = (null, 0);
        void look(IUIAutomationElement x, int depth)
        {
            var r = Eyes.Rect(x);
            if (Eyes.Flag(x, UIA_PROPERTY_ID.UIA_IsScrollPatternAvailablePropertyId) && Eyes.Number(x, UIA_PROPERTY_ID.UIA_ControlTypePropertyId) is not (Node.Edit or Node.ComboBox) && r.Width * r.Height > best.Size) best = (x, r.Width * r.Height);
            if (depth < 60) foreach (var c in Eyes.Inside(x)) look(c, depth + 1);
        }
        look(e, 0);
        return best.E;
    }
    public override async Task<bool> ComeForward()
    {
        if (HasQuit) throw new Quit(Title);
        if (Main is not { IsNull: false } m) return false;
        if (Win.IsAbove(Pid)) throw Win.Above(Title);
        return await Bring(m);
    }
    public Task<Picture> Shoot() => Main is { IsNull: false } m ? Pictures.Window(m) : throw new Quit(Title);
}

/// <summary>Opens, shows and closes the user's own programs.</summary>
public sealed class Desktop(Programs programs) : IDesktop
{
    private static IEnumerable<HWND> Proper => Win.All().Where(h => Win.IsProper(h) && Win.Real(h) != Win.Us);
    public List<OpenApp> Running()
    {
        var front = Who();
        List<OpenApp> all = [];
        foreach (var pid in Proper.OrderBy(Win.IsMinimised).Select(Win.Real).Distinct())
            if (Win.Program(pid) is { } p) all.Add(new(p, programs.Find(p)?.Title ?? Rules.Title(p), pid, pid == front));
        return all;
    }
    public string? InFront()
    {
        var f = Win.Front;
        if (f.IsNull) return null;
        f = Win.Root(f);
        if (Win.Pid(f) == Win.Us) f = Proper.FirstOrDefault(h => !Win.IsMinimised(h));
        return f.IsNull || Win.IsDesktop(f) ? null : Win.Program(Win.Real(f));
    }
    public int? Who() => Win.Front is var f && f.IsNull ? null : Win.Real(Win.Root(f));
    private static HWND Top(string path) => Proper.OrderBy(Win.IsMinimised).FirstOrDefault(h => string.Equals(Win.Program(Win.Real(h)), path, StringComparison.OrdinalIgnoreCase));

    public async Task Open(string path)
    {
        var h = Top(path);
        if (h.IsNull) { await Start(path, []); h = await Come(path, [], default); }
        if (Win.IsAbove(Win.Real(h))) throw Win.Above(programs.Find(path)?.Title ?? Rules.Title(path));
        if (!await Win.ComeForward(h, 2.5)) throw new Failure($"{programs.Find(path)?.Title ?? Rules.Title(path)} doesn’t come to the front");
    }
    /// <summary>Windows only lets a window forward for whoever has just been used, and passes that on when asked.</summary>
    private async Task Start(string path, IReadOnlyList<string> files)
    {
        var title = programs.Find(path)?.Title ?? Rules.Title(path);
        var entry = programs.Start(path);
        try
        {
            if (path.StartsWith("app:", StringComparison.OrdinalIgnoreCase)) await OnAShellThread(() => Activate(path[4..], files));
            else if (files.Count == 0 && entry is { HasArguments: true }) Process.Start(new ProcessStartInfo("shell:AppsFolder\\" + entry.Id) { UseShellExecute = true })?.Dispose();
            // Not through the shell, which would ask the user to let it run as administrator.
            else Process.Start(new ProcessStartInfo(path, files) { UseShellExecute = false, WorkingDirectory = System.IO.Path.GetDirectoryName(path) ?? "" })?.Dispose();
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 740) { throw Win.Above(title); }
        catch (Exception e) when (e is Win32Exception or COMException or InvalidOperationException or FileNotFoundException) { throw new Failure($"{title} can’t be opened: {e.Message.TrimEnd('.', ' ')}"); }
    }
    private static unsafe void Activate(string id, IReadOnlyList<string> files)
    {
        var m = (IApplicationActivationManager)new ApplicationActivationManager();
        PInvoke.CoAllowSetForegroundWindow(m, null);
        fixed (char* i = id)
        {
            if (files.Count == 0) { m.ActivateApplication(i, default, ACTIVATEOPTIONS.AO_NONE, out _); return; }
            var ids = new List<nint>();
            try
            {
                foreach (var f in files) { SHParseDisplayName(f, 0, out var one, 0, out _); if (one != 0) ids.Add(one); }
                Marshal.ThrowExceptionForHR(SHCreateShellItemArrayFromIDLists((uint)ids.Count, [.. ids], out var array));
                m.ActivateForFile(i, array, default, out _);
            }
            finally { ids.ForEach(Marshal.FreeCoTaskMem); }
        }
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHParseDisplayName(string name, nint context, out nint id, uint wanted, out uint has);
    [DllImport("shell32.dll")] private static extern int SHCreateShellItemArrayFromIDLists(uint count, nint[] ids, out IShellItemArray array);
    private static Task OnAShellThread(Action f)
    {
        var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var t = new Thread(() => { try { f(); done.SetResult(); } catch (Exception e) { done.SetException(e); } }) { IsBackground = true, Name = "opens" };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        return done.Task;
    }
    /// <summary>Its first window. Some programs start through another one that lies in the same folder, or are only a door to one in there.</summary>
    private async Task<HWND> Come(string path, HashSet<long> before, CancellationToken stop)
    {
        var home = path.StartsWith("app:") ? "" : System.IO.Path.GetDirectoryName(path) ?? "";
        var title = programs.Find(path)?.Title ?? Rules.Title(path);
        for (double began = Awake.Now; Awake.Now - began < 40; await Task.Delay(60, stop))
        {
            foreach (var h in Proper.Where(h => !before.Contains(Win.N(h))))
            {
                var at = Win.Program(Win.Real(h));
                if (at == null) continue;
                if (at.Equals(path, StringComparison.OrdinalIgnoreCase)) return h;
                var isBeside = home.Length > 3 && at.StartsWith(home + "\\", StringComparison.OrdinalIgnoreCase) && !home.StartsWith(Environment.GetFolderPath(Environment.SpecialFolder.Windows), StringComparison.OrdinalIgnoreCase);
                // Such as the Notepad and the Paint of today, which are started by their old names.
                var isSame = Rules.Title(path) is var n && n.Length > 2 && at.StartsWith("app:") && programs.Find(at) is { } f && f.Names.Contains(n.ToLowerInvariant());
                if (Awake.Now - began > 0.5 && (isBeside || isSame) && Rules.TheirApp(at) == null) return h;
            }
        }
        throw new Failure($"{title} was started, but no window of it came");
    }
    public async Task<IApp> Work(string path, IReadOnlyList<string> files, Pass pass, bool isBehind, CancellationToken stop)
    {
        var front = Win.Front;
        var h = Top(path);
        if (h.IsNull || files.Count > 0)
        {
            HashSet<long> before = h.IsNull ? [] : [.. Proper.Select(Win.N)];
            await Start(path, files);
            // One that is open already may show the file in the window it has.
            if (h.IsNull) h = await Come(path, before, stop);
            else if (await First(() => Come(path, before, stop), 4) is { IsNull: false } its) h = its;
        }
        var pid = Win.Real(h);
        var at = Win.Program(pid) ?? path;
        var title = programs.Find(at)?.Title ?? programs.Find(path)?.Title ?? Rules.Title(path);
        if (Win.IsAbove(pid)) throw Win.Above(title);
        var app = new RealApp(at, title, pid, pass);
        try
        {
            // A program that has just started comes to the front by itself, sometimes twice.
            if (isBehind) for (var end = Awake.Now + 1.2; Awake.Now < end && !front.IsNull && Win.IsThere(front); await Task.Delay(50, stop)) { if (app.IsInFront) { Win.PutBehind(h, front); await Win.ComeForward(front, 0.5); } }
            else await Win.ComeForward(h, 2.5);
            return app;
        }
        catch { app.Close(); throw; }
    }
    private static async Task<HWND> First(Func<Task<HWND>> f, double limit) { try { return await f().Within(limit); } catch (Failure) { return default; } }

    public bool Settings(SettingsPage p)
    {
        try { Process.Start(new ProcessStartInfo(p.Address) { UseShellExecute = true })?.Dispose(); return true; } catch (Exception e) when (e is Win32Exception or InvalidOperationException) { return false; }
    }
    public async Task<bool> Quit(OpenApp a)
    {
        List<HWND> left() => [.. Proper.Where(h => Win.Real(h) == a.Pid)];
        if (Win.IsAbove(a.Pid)) throw Win.Above(a.Title);
        foreach (var h in left()) Win.AskToClose(h);
        for (var end = Awake.Now + 5; Awake.Now < end; await Task.Delay(50)) if (left().Count == 0) return true;
        return false;
    }
}
