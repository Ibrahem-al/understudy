using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using Windows.Win32.UI.Shell;
using Id = Windows.Win32.UI.Accessibility.UIA_PROPERTY_ID;
using P = Windows.Win32.UI.Accessibility.UIA_PATTERN_ID;

namespace Understudy.Windows;

/// <summary>The user's own Edge, Chrome or Firefox, through what they tell screen readers. Nothing is installed in them, and no door for tools is opened.</summary>
/// <remarks>A browser only says of the tab on show what is on its page and where it is. Of the others there is the title.</remarks>
public sealed class Browsers : IBrowser
{
    internal sealed record Maker(string File, string Name, string Kind, string[] New);
    private static readonly Maker[] makers = [new("msedge.exe", "Microsoft Edge", "Chrome_WidgetWin_1", ["--new-window"]), new("chrome.exe", "Google Chrome", "Chrome_WidgetWin_1", ["--new-window"]), new("firefox.exe", "Firefox", "MozillaWindowClass", ["-new-window"])];
    private readonly Dictionary<long, Frame> frames = [];
    private readonly Dictionary<int, (Eyes Read, Eyes Act)> eyes = [];

    // MARK: Which windows

    private static Maker? Of(HWND h) => Win.Class(h) is var kind && makers.Any(m => m.Kind == kind) && Path.GetFileName(Win.File(Win.Pid(h)) ?? "") is var file ? makers.FirstOrDefault(m => m.Kind == kind && m.File.Equals(file, StringComparison.OrdinalIgnoreCase)) : null;
    private Frame? In(HWND h)
    {
        if (frames.TryGetValue(Win.N(h), out var f)) return Win.IsThere(h) ? f : null;
        if (!Win.IsThere(h) || Of(h) is not { } m) return null;
        var pid = Win.Pid(h);
        foreach (var old in eyes.Keys.Where(Win.HasEnded).ToList()) { eyes[old].Read.Close(); eyes[old].Act.Close(); eyes.Remove(old); }
        foreach (var gone in frames.Keys.Where(k => !Win.IsThere(Win.H(k))).ToList()) frames.Remove(gone);
        if (!eyes.TryGetValue(pid, out var e)) eyes[pid] = e = (new("reads " + m.Name), new("presses in " + m.Name));
        return frames[Win.N(h)] = new(h, m, e.Read, e.Act);
    }
    private List<Frame> All() => [.. Win.All().Where(Win.IsProper).OrderBy(Win.IsMinimised).Select(In).OfType<Frame>()];
    private Frame? In(TabId t) => In(Win.H(t.Window));

    public bool IsInFront => Win.Front is var f && !f.IsNull && Of(Win.Root(f)) != null;
    /// <summary>Whether more of it can be seen than is covered.</summary>
    public bool IsSeen(long window)
    {
        var h = Win.H(window);
        if (!Win.IsThere(h) || !PInvoke.IsWindowVisible(h) || Win.IsMinimised(h) || Win.IsCloaked(h)) return false;
        var r = Win.Frame(h);
        return new[] { (.5, .5), (.25, .3), (.75, .3), (.25, .75), (.75, .75) }.Count(p => PInvoke.WindowFromPoint(new((int)(r.X + r.Width * p.Item1), (int)(r.Y + r.Height * p.Item2))) is var at && !at.IsNull && Win.Root(Win.Top(at)) == h) >= 3;
    }

    // MARK: Tabs

    public async Task<List<OpenTab>> Tabs()
    {
        var all = All();
        // One that hangs doesn't keep the others.
        async Task<List<OpenTab>> of(Frame f) { try { return f.Tabs(await f.Look()); } catch (Exception e) when (e is Busy or Eyes.Gone) { return []; } }
        return [.. (await Task.WhenAll(all.Select(of))).SelectMany(t => t)];
    }
    public async Task<OpenTab?> At(TabId tab)
    {
        if (In(tab) is not { } f) return null;
        try
        {
            var s = await f.Patiently(() => f.Look());
            // Before it is called gone, everything is read once more.
            return f.Tabs(s).FirstOrDefault(t => t.Tab == tab) ?? f.Tabs(await f.Look(true)).FirstOrDefault(t => t.Tab == tab);
        }
        catch (Eyes.Gone) when (!Win.IsThere(f.Window)) { return null; }
        catch (Eyes.Gone) { throw new Busy("the browser isn’t answering right now"); }
    }
    public async Task<bool> Turn(TabId tab)
    {
        if (In(tab) is not { } f || f.Find(await f.Look(), tab) is not { } t) return false;
        if (!t.IsShown) await f.Do(() => { (Reach.Has<IUIAutomationSelectionItemPattern>(t.E, P.UIA_SelectionItemPatternId) ?? throw new Eyes.Gone("no tab")).Select(); return true; });
        return true;
    }
    public async Task<bool> Show(TabId tab)
    {
        if (In(tab) is not { } f || !await Turn(tab)) return false;
        if (!await Win.ComeForward(f.Window)) return false;
        for (var end = Awake.Now + 1.5; Awake.Now < end; await Task.Delay(40)) if (f.Find(await f.Look(), tab) is { IsShown: true }) return true;
        return false;
    }
    public async Task Close(IReadOnlyList<OpenTab> tabs)
    {
        // The one on show last, so that the others don't come up one after the other.
        foreach (var o in tabs.OrderBy(t => t.IsShown))
        {
            if (In(o.Tab) is not { } f) continue;
            try
            {
                var s = await f.Look(true);
                if (f.Find(s, o.Tab) is not { } t) continue;
                if (s.Tabs.Count == 1 || t.Id == Frame.Only) Win.AskToClose(f.Window);
                // A narrow tab has its button only while it is on show, and a pinned one has none.
                else if (!await f.Close(t) && !t.IsShown && await Turn(o.Tab)) { await Task.Delay(120); if (f.Find(await f.Look(true), o.Tab) is { } now) await f.Close(now); }
                for (var end = Awake.Now + 1; Awake.Now < end && await At(o.Tab) != null; await Task.Delay(40)) { }
            }
            catch (Exception e) when (e is Eyes.Gone or Busy) { }
        }
    }

    // MARK: Opening

    private (Maker Maker, string File)? chosen;
    private double asked = double.NegativeInfinity;
    /// <summary>For tests: another one than the user has chosen.</summary>
    internal string? Only { get; init; }
    internal string File => Chosen().File;
    /// <summary>The one that the user has chosen in Windows for the web, if it is one of these. Otherwise Edge, which every Windows 11 has.</summary>
    private (Maker Maker, string File) Chosen()
    {
        if (chosen is { } c && Awake.Now - asked < 5) return c;
        asked = Awake.Now;
        var file = Only is { } only ? Registered(only) : Standard();
        if (makers.FirstOrDefault(m => m.File.Equals(Path.GetFileName(file), StringComparison.OrdinalIgnoreCase)) is { } m) return (chosen = (m, file)).Value;
        var edge = new[] { Environment.SpecialFolder.ProgramFilesX86, Environment.SpecialFolder.ProgramFiles }.Select(f => Path.Combine(Environment.GetFolderPath(f), @"Microsoft\Edge\Application\msedge.exe")).FirstOrDefault(System.IO.File.Exists);
        return (chosen = (makers[0], edge ?? throw new Failure("there is no browser on this PC that can be used: Microsoft Edge, Google Chrome or Firefox"))).Value;
    }
    /// <summary>The name of the browser that the user has chosen in Windows, and whether tasks can use it.</summary>
    public static (string Name, bool IsFine) Theirs()
    {
        var file = Standard();
        if (makers.FirstOrDefault(m => m.File.Equals(Path.GetFileName(file), StringComparison.OrdinalIgnoreCase)) is { } m) return (m.Name, true);
        string name = "";
        try { if (file != "") name = System.Diagnostics.FileVersionInfo.GetVersionInfo(file).FileDescription ?? ""; } catch (IOException) { }
        return (name == "" ? "the browser that is chosen in Windows" : name.Cut(40), false);
    }
    private static string Registered(string file) => Microsoft.Win32.Registry.GetValue($@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{file}", "", null) as string ?? "";
    private static unsafe string Standard()
    {
        Span<char> b = stackalloc char[1024];
        var n = (uint)b.Length;
        fixed (char* p = b, a = "https", o = "open")
            return PInvoke.AssocQueryString((ASSOCF)0x1000, ASSOCSTR.ASSOCSTR_EXECUTABLE, a, o, p, &n).Succeeded && n > 1 ? new(b[..(int)(n - 1)]) : ""; // ASSOCF_IS_PROTOCOL
    }
    public string Name { get { try { return Chosen().Maker.Name; } catch (Failure) { return "your browser"; } } }
    public bool IsSlow(TabId tab) => In(tab)?.Maker.Kind == "MozillaWindowClass";

    public async Task<TabId> Open(Uri url, bool isBehind)
    {
        if (url.Scheme is not ("https" or "http")) throw new Failure("only a web address can be opened in the browser");
        var (maker, file) = Chosen();
        var front = Win.Front;
        var before = Win.All().Select(Win.N).ToHashSet();
        var ran = All().Any(f => f.Maker == maker);
        try { Process.Start(new ProcessStartInfo(file, [.. maker.New, url.AbsoluteUri]) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(file) ?? "" })?.Dispose(); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException) { throw new Failure($"{maker.Name} can’t be opened: {e.Message.TrimEnd('.', ' ')}"); }
        double began = Awake.Now, first = double.PositiveInfinity;
        for (; Awake.Now - began < 30; await Task.Delay(30))
        {
            List<(Frame F, Seen S)> found = [];
            foreach (var f in All().Where(f => f.Maker == maker && !before.Contains(Win.N(f.Window))))
                try { if (await f.Look() is { Tabs.Count: > 0 } s && !s.IsPrivate) found.Add((f, s)); } catch (Exception e) when (e is Busy or Eyes.Gone) { }
            if (found.Count == 0) continue;
            first = Math.Min(first, Awake.Now);
            // A browser that has just started can bring back the windows of last time as well, also with pages of the same site. It is in this one when it is where it was sent, or on its way there.
            var its = found.FirstOrDefault(x => Links.Parse(x.S.Address) == url);
            // While it loads, its address bar says so already. The user can have opened a window of their own in this moment too.
            if (its.F == null) its = found.FirstOrDefault(x => x.S.Bar is { } bar && Eyes.Text(bar, Id.UIA_ValueValuePropertyId).Trim() is { Length: > 0 } t && Links.Parse(t.Contains("://") ? t : "https://" + t) is { } u && Links.Host(u) == Links.Host(url));
            if (its.F == null && (ran || Awake.Now - first > 1.5)) its = found.FirstOrDefault(x => Links.Parse(x.S.Address) is { } u && Links.Host(u) == Links.Host(url));
            // Or it was led on to another site. An empty one is rather theirs.
            if (its.F == null && Awake.Now - first > (found.Count == 1 ? 1.5 : 4)) its = found.FirstOrDefault(x => x.S.Tabs.Count == 1 && Links.Parse(x.S.Address) is { Scheme: "https" or "http" });
            if (its.F == null && Awake.Now - first > 8) its = found.FirstOrDefault(x => x.S.Tabs.Count == 1);
            if (its.F == null) continue;
            if (isBehind && !front.IsNull && Win.IsThere(front))
            {
                Win.PutBehind(its.F.Window, front);
                // It comes to the front by itself, sometimes twice.
                for (var end = Awake.Now + 0.8; Awake.Now < end; await Task.Delay(40)) if (Win.Root(Win.Front) == its.F.Window) { Win.PutBehind(its.F.Window, front); await Win.ComeForward(front, 0.5); }
            }
            return new(Win.N(its.F.Window), (its.S.Tabs.FirstOrDefault(t => t.IsShown) ?? its.S.Tabs[0]).Id);
        }
        throw new Failure($"{maker.Name} was started, but no window of it came");
    }

    // MARK: Going somewhere else

    public async Task<bool> Go(Uri url, TabId tab, Pass pass)
    {
        if (url.Scheme is not ("https" or "http") || !pass.MayTouch || pass.Refusal != null || In(tab) is not { } f || !await Show(tab)) return false;
        var s = await f.Look(true);
        if (s.Bar is not { } bar || s.Asks != null) return false;
        // With a space at the end a browser doesn't add the rest of an address that it knows from before.
        var text = url.AbsoluteUri + " ";
        for (var k = 0; ; k++)
        {
            if (!await f.Do(() =>
            {
                if (Reach.Has<IUIAutomationValuePattern>(bar, P.UIA_ValuePatternId) is not { } p) return false;
                bar.SetFocus();
                using var b = new SysFreeStringSafeHandle(Marshal.StringToBSTR(text), true);
                p.SetValue(b);
                return true;
            })) return false;
            // The keyboard gets there a little later, and before that this key would press something in the page.
            for (var end = Awake.Now + 1.5; !await HasKeyboard(f, bar); await Task.Delay(30)) if (Awake.Now > end) return false;
            await Press(f, "return", pass);
            if (await Left(f, tab, s, 3)) return true;
            // It is on its way there, or that key got lost.
            if (k > 0 || !await HasKeyboard(f, bar)) return await Left(f, tab, s, 5);
        }
    }
    private static async Task<bool> HasKeyboard(Frame f, IUIAutomationElement e) { try { return await f.Do(() => e.CurrentHasKeyboardFocus); } catch (Eyes.Gone) { return false; } }
    private static Task Press(Frame f, string key, Pass pass) => Send.Press(key, 0.03, () => { if (pass.Refusal is { } no) throw new Failure(no); if (Win.Root(Win.Front) != f.Window) throw new Failure("another window came to the front just now, so nothing was pressed"); });
    public async Task<bool> Back(TabId tab, Pass pass)
    {
        if (In(tab) is not { } f) return false;
        var s = await f.Look(true);
        if (f.Find(s, tab) is not { IsShown: true } || s.Asks != null) return false;
        if (pass.Refusal is { } no) throw new Failure(no);
        // In Firefox this button also opens a list, and pressed from here it does neither. Chrome sometimes doesn't show it to screen readers.
        if (s.Back is not { } back || f.Maker.Kind == "MozillaWindowClass" && pass.MayTouch)
        {
            if (!pass.MayTouch || s.Back is { } b && !await f.Do(() => Eyes.Flag(b, Id.UIA_IsEnabledPropertyId)) || !await Show(tab)) return false;
            await Press(f, "alt+left", pass);
            return await Left(f, tab, s, 3);
        }
        if (!await f.Do(() => { if (!Eyes.Flag(back, Id.UIA_IsEnabledPropertyId) || !Reach.Run(back)) return false; return true; })) return false;
        return await Left(f, tab, s, 3);
    }
    /// <summary>Whether another page has come up there, or asks whether it may be left.</summary>
    private static async Task<bool> Left(Frame f, TabId tab, Seen was, double limit)
    {
        for (var end = Awake.Now + limit; Awake.Now < end; await Task.Delay(40))
            if (await f.Look() is var s && f.Find(s, tab) is { IsShown: true } && (s.Asks != null || s.Page != null && (s.PageKey != was.PageKey || s.Address != was.Address))) return true;
        return false;
    }
    public async Task<bool> IsLoading(TabId tab) { try { return In(tab) is { } f && await f.IsLoading(); } catch (Exception e) when (e is Eyes.Gone or Busy) { return false; } }
    internal async Task<string> Signs(TabId tab) => In(tab) is { } f ? await f.Signs() : "no such tab";
    internal async Task<string> Around(TabId tab, string name) => In(tab) is { } f ? await f.Around(name) : "no such tab";
    IReach IBrowser.Page(TabId tab, Pass pass) => In(tab) is { } f ? new PageReach(f, tab, pass) : throw new Failure(BrowserSurface.Gone);
}

/// <summary>A tab as its browser shows it to screen readers.</summary>
internal sealed record Tab(string Id, string Title, bool IsShown, IUIAutomationElement E);
/// <summary>What one window of a browser shows at one moment, without anything of the page but its title and address.</summary>
internal sealed record Seen(List<Tab> Tabs, bool IsPrivate, IUIAutomationElement? Page, string PageKey, string Address, string Title, IUIAutomationElement? Asks)
{
    public IUIAutomationElement? Back { get; init; }
    public IUIAutomationElement? Reload { get; init; }
    public IUIAutomationElement? Bar { get; init; }
    /// <summary>Where to look first the next time.</summary>
    public List<IUIAutomationElement> Strips { get; init; } = [];
    public IUIAutomationElement? Around { get; init; }
    public IUIAutomationElement? Top { get; init; }
    public double At { get; init; }
}

/// <summary>One window of a browser.</summary>
internal sealed class Frame(HWND window, Browsers.Maker maker, Eyes read, Eyes act)
{
    /// <summary>The number of a page in a window that has no tabs, such as a web app or one that a page has opened for itself.</summary>
    public const string Only = "window";
    public HWND Window => window;
    public Browsers.Maker Maker => maker;
    public Eyes Read => read;
    public Eyes Act => act;
    private Seen? last;
    private readonly double began = Awake.Now;
    /// <summary>One that has just been started can take longer than others to answer, also more than once.</summary>
    public async Task<T> Patiently<T>(Func<Task<T>> f)
    {
        for (var from = Awake.Now; ;) try { return await f(); } catch (Busy) when (Awake.Now - began < 30 && Awake.Now - from < 12) { await Task.Delay(100); }
    }
    /// <summary>What was called the only page while nothing but its question could be seen.</summary>
    private string? only;

    public async Task<Seen> Look(bool isWhole = false)
    {
        var was = last;
        var title = Win.Title(window);
        var s = await read.Do(() => (isWhole || was is not { Asks: null } || Awake.Now - was.At > 1 ? null : Again(was)) ?? Whole(was));
        s = s with { IsPrivate = PrivateWindow.IsOne(title) || s.IsPrivate };
        if (only == null && last == null && s.Tabs is [{ Id: Only }]) only = "";
        else if (only == "" && s.Tabs is [{ Id: not Only } one]) only = one.Id;
        return last = s;
    }
    public Tab? Find(Seen s, TabId t) => s.Tabs.FirstOrDefault(x => x.Id == t.Id || t.Id == Only && x.Id == only);
    public List<OpenTab> Tabs(Seen s) => [.. s.Tabs.Select(t => new OpenTab(new(Win.N(window), only is { Length: > 0 } && t.Id == only ? Only : t.Id), t.IsShown ? s.Address : "", t.IsShown && s.Title != "" ? s.Title : t.Title, t.IsShown, s.IsPrivate))];
    public Task<bool> Do(Func<bool> f) => act.Do(f, 3);

    // MARK: Reading what is around the page

    private static bool Holds(int type) => type is Node.Pane or Node.Group or Node.Tabs or Node.Window or Node.ToolBar or Node.Custom or Node.List;
    /// <summary>What the browser puts behind the title for those who listen: "Page - Memory usage - 21 MB".</summary>
    private static string Plain(string tab) => Rx.Replace(tab, @"\s[-–—]\s[^-–—]{3,40}\s?[-–—:]\s?[\d.,]+\s?(KB|MB|GB|Ko|Mo|Go|КБ|МБ|ГБ)$", "");
    /// <summary>For a test: as if the browser showed nobody its buttons to go back and to load the page again.</summary>
    internal static bool HidesButtons { get; set; }
    private static bool IsDialog(IUIAutomationElement e) => Eyes.Flag(e, Id.UIA_IsDialogPropertyId);
    private Seen Whole(Seen? was)
    {
        var top = read.Few(window);
        List<(IUIAutomationElement E, IUIAutomationElement Around)> pages = [], tabs = [];
        IUIAutomationElement? asks = null, back = null, reload = null, bar = null, inner = null;
        void look(IUIAutomationElement at, IUIAutomationElement? dialog, int depth)
        {
            foreach (var e in Eyes.Inside(at))
            {
                var (type, kind, id) = (Eyes.Number(e, Id.UIA_ControlTypePropertyId), Eyes.Text(e, Id.UIA_ClassNamePropertyId), Eyes.Text(e, Id.UIA_AutomationIdPropertyId));
                // A question of the browser itself can be a small page too.
                if (type == Node.Document) { if (dialog == null && Eyes.Rect(e) is { IsEmpty: false }) pages.Add((e, at)); continue; }
                if (type == Node.Tab) { tabs.Add((e, at)); continue; }
                if (type == Node.Button) { if (kind == "BackForwardButton" || id == "back-button") back ??= e; else if (kind == "ReloadButton" || id is "reload-button" or "stop-button") reload ??= e; continue; }
                if (type is Node.Edit or Node.ComboBox) { if (kind == "OmniboxViewViews" || id == "urlbar-input") bar ??= e; continue; }
                if (!Holds(type) || depth > 16) continue;
                // Firefox has the pages of all its tabs there, one behind the other. This says which one is on show.
                if (Rx.Is(kind, @"\bbrowserSidebarContainer\b") && !Rx.Is(kind, @"\bdeck-selected\b|\bsplit-view-panel")) continue;
                var d = IsDialog(e) ? e : dialog;
                if (kind == "BrowserRootView") inner = e;
                if (kind.StartsWith("JavaScript", StringComparison.Ordinal)) asks = d ?? e; else if (id == "commonDialogWindow") { asks = e; continue; }
                try { look(read.Few(e), d, depth + 1); } catch (Eyes.Gone) { } catch (COMException) { }
            }
        }
        look(top, null, 0);
        if (HidesButtons) back = reload = null;
        return Made(was, tabs, pages, asks, inner) with { Back = back, Reload = reload, Bar = bar };
    }
    /// <summary>The same with a few questions, when nothing around the page has moved. Null when that isn't enough.</summary>
    private Seen? Again(Seen was)
    {
        if (was.Around == null || was.Strips.Count == 0 || was.Top == null) return null;
        try
        {
            if (Eyes.Inside(read.Few(was.Top)).Any(IsDialog)) return null;
            List<(IUIAutomationElement, IUIAutomationElement)> tabs = [.. was.Strips.SelectMany(s => Eyes.Inside(read.Few(s)).Where(e => Eyes.Number(e, Id.UIA_ControlTypePropertyId) == Node.Tab).Select(e => (e, s)))],
                pages = [.. Eyes.Inside(read.Few(was.Around)).Where(e => Eyes.Number(e, Id.UIA_ControlTypePropertyId) == Node.Document && !Eyes.Rect(e).IsEmpty).Select(e => (e, was.Around))];
            return tabs.Count == 0 || pages.Count != 1 ? null : Made(was, tabs, pages, null, was.Top) with { Back = was.Back, Reload = was.Reload, Bar = was.Bar, At = was.At };
        }
        catch (Exception e) when (e is COMException or Eyes.Gone) { return null; }
    }
    private static Seen Made(Seen? was, List<(IUIAutomationElement E, IUIAutomationElement Around)> tabs, List<(IUIAutomationElement E, IUIAutomationElement Around)> pages, IUIAutomationElement? asks, IUIAutomationElement? top)
    {
        static string name(IUIAutomationElement e) => Eyes.Text(e, Id.UIA_NamePropertyId);
        // While a page asks something, the browser shows nobody anything else. What was there before is still there.
        if (asks != null && tabs.Count == 0 && was is { Tabs.Count: > 0 }) return was with { Asks = asks, At = Awake.Now };
        // Not even whether the window is private. So it is treated as if it were.
        var isUnknown = asks != null && tabs.Count == 0;
        var chosen = tabs.Where(t => Eyes.Flag(t.E, Id.UIA_SelectionItemIsSelectedPropertyId)).ToList();
        // Two pages side by side, or several tabs that are chosen at once: the right pair has the same title.
        var shown = chosen.Count > 1 ? chosen.FirstOrDefault(t => pages.Any(p => name(p.E) is { Length: > 0 } n && name(t.E).StartsWith(n, StringComparison.Ordinal)), chosen[0]) : chosen.FirstOrDefault();
        var page = pages.Count > 1 && shown.E != null && pages.FirstOrDefault(p => name(p.E) is { Length: > 0 } n && name(shown.E).StartsWith(n, StringComparison.Ordinal)) is { E: not null } same ? same : pages.OrderByDescending(p => Eyes.Rect(p.E) is var r ? r.Width * r.Height : 0).FirstOrDefault();
        string address = page.E == null ? "" : Eyes.Text(page.E, Id.UIA_ValueValuePropertyId), title = page.E == null ? "" : name(page.E);
        List<Tab> all = [.. tabs.Select(t => new Tab(Eyes.Key(t.E), Plain(name(t.E)), shown.E != null && Eyes.Key(t.E) == Eyes.Key(shown.E), t.E))];
        if (all.Count == 0 && (page.E ?? asks) is { } it) all = [new(Frame.Only, title, true, it)];
        return new(all, isUnknown || top != null && PrivateWindow.IsOne(name(top)), page.E, page.E == null ? "" : Eyes.Key(page.E), address, title, asks) { Strips = [.. tabs.DistinctBy(t => Eyes.Key(t.Around)).Select(t => t.Around)], Around = page.Around, Top = top, At = Awake.Now };
    }

    // MARK: Doing something around the page

    public Task<bool> Close(Tab t) => Do(() =>
    {
        var button = Eyes.Inside(act.Few(t.E)).LastOrDefault(e => Eyes.Number(e, Id.UIA_ControlTypePropertyId) == Node.Button);
        return button != null && Reach.Run(button);
    });
    /// <summary>For a test: what a browser says of itself while a page loads.</summary>
    internal async Task<string> Signs()
    {
        var s = await Look(true);
        Id[] all = [Id.UIA_NamePropertyId, Id.UIA_AutomationIdPropertyId, Id.UIA_LegacyIAccessibleStatePropertyId, Id.UIA_LegacyIAccessibleDescriptionPropertyId, Id.UIA_HelpTextPropertyId, Id.UIA_FullDescriptionPropertyId, Id.UIA_ItemStatusPropertyId, Id.UIA_AriaPropertiesPropertyId, Id.UIA_IsEnabledPropertyId];
        string one(string what, IUIAutomationElement? e) => $"{what}: " + (e == null ? "none" : string.Join(" | ", all.Select(p => { try { return $"{e.GetCurrentPropertyValue(p)}"; } catch (Exception x) { return $"0x{x.HResult:X}"; } })));
        return await read.Do(() => string.Join('\n', [one("page", s.Page), one("button", s.Reload), .. s.Tabs.Where(t => t.IsShown).Select(t => one("tab", t.E)), .. s.Reload == null || s.Back == null ? [read.Tree(window)] : Array.Empty<string>()]));
    }
    internal async Task<string> Around(string name) { var s = await Look(true); return s.Page is { } p ? await read.Do(() => read.Way(p, name)) : "no page"; }
    public async Task<bool> IsLoading()
    {
        var s = await Look();
        // Chrome sometimes doesn't show this button to screen readers. Then a tab without a page is one that waits for it.
        if (s.Reload is not { } button) return s.Page == null && s.Asks == null && s.Tabs.Any(t => t.IsShown);
        // Firefox puts another button in the place of the one that loads the page again.
        if (maker.Kind == "MozillaWindowClass") return await read.Do(() => Eyes.Text(button, Id.UIA_AutomationIdPropertyId) == "stop-button");
        // In the others it is one button, always with the same name. Only the words that show under the cursor change, from "Reload this page" to "Stop loading this page", in the language of the browser.
        return await read.Do(() => (button.GetCurrentPropertyValue(Id.UIA_FullDescriptionPropertyId) as string, button.CurrentName.ToString()) is ({ Length: > 0 } says, { Length: > 0 } name) && !says.Contains(name, StringComparison.CurrentCultureIgnoreCase));
    }
}

/// <summary>The page in one tab, and what it asks with a dialog of its own. Nothing else of the browser can be read or pressed with this.</summary>
internal sealed class PageReach(Frame frame, TabId tab, Pass pass) : Reach(frame.Read, frame.Act, pass)
{
    protected override bool IsPage => true;
    protected override HWND Window => frame.Window;
    protected override bool IsHere(HWND h) => Win.Root(h) == frame.Window;
    private string key = "";
    /// <summary>Never past the page itself: around it is the browser.</summary>
    protected override async Task<(IUIAutomationElement? First, string End)> Within(bool isAsked) => await Seen() is { Page: { } p } ? (p, key) : throw new Eyes.Gone("no page");

    private async Task<Seen?> Seen() { var s = await frame.Look(); if (frame.Find(s, tab) is not { IsShown: true }) return null; key = s.PageKey; return s; }
    public override Task<List<Node>> Look() => frame.Patiently(Once);
    private async Task<List<Node>> Once()
    {
        try
        {
            if (await Seen() is not { Page: { } p } s) return [];
            return await Eyes.Do(() =>
            {
                List<Node> all = [Eyes.Node(Eyes.Whole(p), true)];
                if (s.Asks is { } q) all.Add(Eyes.Node(Eyes.Whole(q), false, true));
                return all;
            });
        }
        // Another page has just taken its place.
        catch (Eyes.Gone) { return []; }
    }
    public override async Task<Node?> Focused()
    {
        if (await Seen() is not { Page: not null }) return null;
        return await Eyes.Do(() =>
        {
            if (Eyes.Focused() is not { } f) return null;
            for (var (e, n) = ((IUIAutomationElement?)f, 0); e != null && n < 100; (e, n) = (Eyes.Parent(e), n + 1)) if (Eyes.Key(e) == key) return Eyes.Node(f, true);
            return null;
        });
    }
    /// <summary>In Edge and Chrome a page isn't told when a text with formats in it is set this way, so it would send or keep the old one. There it says no, and the text is typed. Such a text can be read
    /// part by part, and a plain field has no parts.</summary>
    public override async Task<bool> Write(Node n, string text)
    {
        if (frame.Maker.Kind == "MozillaWindowClass") return await base.Write(n, text);
        async Task<bool> hasParts() { try { return await Eyes.Do(() => Eyes.Inside(Eyes.Few(E(n))).Any()); } catch (Eyes.Gone) { return false; } }
        if (await hasParts()) return false;
        if (!await base.Write(n, text)) return false;
        // An empty one looks like a plain field until something is in it.
        for (var end = Awake.Now + 0.4; text != "" && Awake.Now < end; await Task.Delay(30)) if (await hasParts()) return false;
        return true;
    }
    public override async Task<bool> ComeForward() => await Bring(frame.Window) && await Seen() != null;
}
