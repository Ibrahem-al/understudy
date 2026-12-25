using System.Xml.Linq;

namespace Understudy.Tests;

/// <summary>A browser of its own, with pages written as a few tags. It behaves as the real one does through what Windows says about it: only the tab on show in a window tells its address.</summary>
internal sealed class PretendBrowser(Func<Uri, double, string?> pages) : IBrowser
{
    public sealed class Page
    {
        public long Window { get; init; }
        public string Id { get; init; } = "";
        public string Address { get; set; } = "";
        public bool IsPrivate { get; init; }
        public int Load { get; set; }
        public double Since { get; set; } = Awake.Now;
        public List<string> Back { get; } = [];
        public Dictionary<string, string> Values { get; } = [];
        /// <summary>What was pressed, by the word in <c>does</c>.</summary>
        public Dictionary<string, int> Done { get; } = [];
        /// <summary>What it asks with a dialog of its own, and what a yes does.</summary>
        public (string Text, string Does)? Asks { get; set; }
        /// <summary>Another content than its address has.</summary>
        public string? Shows { get; set; }
        public string? Keyboard { get; set; }
        public double Scrolled { get; set; }
        public double Tall { get; set; }
        /// <summary>Everything that was written into it, and by whom.</summary>
        public List<string> Notes { get; } = [];
        public HashSet<string> By => [.. Notes];
    }
    public List<Page> All { get; } = [];
    public Func<Uri, double, string?> Pages { get; set; } = pages;
    public Dictionary<long, string> Shown { get; } = [];
    /// <summary>The windows as they lie on the screen, the front one first.</summary>
    public List<long> Windows { get; } = [];
    public HashSet<long> Minimised { get; } = [];
    public bool IsInFront { get; set; } = true;
    /// <summary>So many times a window doesn't come to the front.</summary>
    public int Misses { get; set; }
    public bool IsStuck { get; set; }
    /// <summary>So many presses on a button of a question do nothing.</summary>
    public int Deaf { get; set; }
    /// <summary>Its questions have a field to write in.</summary>
    public bool HasField { get; set; }
    /// <summary>Whether a page scrolls when it is asked to. Null: it says so, and nothing moves.</summary>
    public bool? Scrolls { get; set; } = true;
    /// <summary>New windows don't come to the front.</summary>
    public bool OpensBehind { get; set; }
    /// <summary>It doesn't say what has the keyboard when that is no field or button.</summary>
    public bool IsSilent { get; set; }
    /// <summary>It says nothing of a form without a name and of boxes that are only there for the looks, as Chrome and Edge do.</summary>
    public bool HidesForms { get; set; }
    public List<string> Log { get; } = [];
    /// <summary>The addresses of pages that were looked into.</summary>
    public List<string> Read { get; } = [];
    public List<string> Typed { get; } = [];
    public string Name => "Microsoft Edge";
    private int count;

    public Page Add(string address, long window = 7, bool isPrivate = false)
    {
        var p = new Page { Window = window, Id = $"{++count}", Address = address, IsPrivate = isPrivate };
        All.Add(p);
        Shown[window] = p.Id;
        if (!Windows.Contains(window)) Windows.Insert(0, window);
        return p;
    }
    public Page Last => All[^1];
    public Page? On(TabId t) => All.FirstOrDefault(p => p.Window == t.Window && p.Id == t.Id);
    private OpenTab Of(Page p) { var isShown = Shown.GetValueOrDefault(p.Window) == p.Id; return new(new(p.Window, p.Id), isShown ? p.Address : "", Title(p), isShown, p.IsPrivate); }
    private XElement Document(Page p)
    {
        var html = p.Shows ?? (Links.Parse(p.Address) is { } u ? Pages(u, Awake.Now - p.Since) : null) ?? "<page title='Not found'><h1>Not found</h1></page>";
        return XElement.Parse(html);
    }
    private string Title(Page p) => (string?)Document(p).Attribute("title") ?? "";
    public void Go(Page p, string address) { if (p.Address != "") p.Back.Add(p.Address); (p.Address, p.Shows, p.Asks, p.Keyboard, p.Since) = (address, null, null, null, Awake.Now); p.Load++; p.Values.Clear(); }
    public void Put(Page p, string address, string html) { Go(p, address); p.Shows = html; }

    public Task<TabId> Open(Uri url, bool isBehind)
    {
        Log.Add($"open {url.AbsoluteUri}");
        var before = Windows.ToList();
        var p = Add(url.AbsoluteUri, 100 + count);
        if (isBehind || OpensBehind) { Windows.Remove(p.Window); Windows.Add(p.Window); }
        return Task.FromResult(new TabId(p.Window, p.Id));
    }
    public Task<List<OpenTab>> Tabs() => Task.FromResult(Windows.SelectMany(w => All.Where(p => p.Window == w)).Select(Of).ToList());
    public Task<OpenTab?> At(TabId tab) => Task.FromResult(On(tab) is { } p ? Of(p) : null);
    public Task<bool> Go(Uri url, TabId tab, Pass pass) { if (On(tab) is not { } p) return Task.FromResult(false); Log.Add($"go {url.AbsoluteUri}"); Go(p, url.AbsoluteUri); return Task.FromResult(true); }
    public Task<bool> Back(TabId tab, Pass pass) { if (On(tab) is not { Back.Count: > 0 } p) return Task.FromResult(false); var a = p.Back[^1]; Go(p, a); return Task.FromResult(true); }
    public Task<bool> Turn(TabId tab) { if (On(tab) == null) return Task.FromResult(false); Shown[tab.Window] = tab.Id; return Task.FromResult(true); }
    public Task<bool> Show(TabId tab)
    {
        Log.Add($"show {tab.Id}");
        if (On(tab) == null || Misses-- > 0) return Task.FromResult(false);
        Shown[tab.Window] = tab.Id;
        Windows.Remove(tab.Window);
        Windows.Insert(0, tab.Window);
        Minimised.Remove(tab.Window);
        return Task.FromResult(IsInFront = true);
    }
    public Task Close(IReadOnlyList<OpenTab> some)
    {
        var skip = IsStuck;
        foreach (var t in some) if (On(t.Tab) is { } p) { if (skip) { skip = false; continue; } Remove(p); }
        return Task.CompletedTask;
    }
    public void Remove(Page p) { All.Remove(p); if (Shown.GetValueOrDefault(p.Window) == p.Id) { if (All.LastOrDefault(o => o.Window == p.Window) is { } o) Shown[p.Window] = o.Id; else { Shown.Remove(p.Window); Windows.Remove(p.Window); } } }
    public Task<bool> IsLoading(TabId tab) => Task.FromResult(false);
    public bool IsSeen(long window) => IsInFront && Windows.FirstOrDefault() == window && !Minimised.Contains(window);
    IReach IBrowser.Page(TabId tab, Pass pass) => new Reach(this, tab, pass);

    /// <summary>One page, as a screen reader gets it.</summary>
    private sealed class Reach(PretendBrowser b, TabId tab, Pass pass) : IReach
    {
        private Page P => b.On(tab) ?? throw new Failure(BrowserSurface.Gone);
        public Task<List<Node>> Look()
        {
            if (b.On(tab) is not { } p || b.Shown.GetValueOrDefault(p.Window) != p.Id) return Task.FromResult<List<Node>>([]);
            b.Read.Add(p.Address);
            var y = -p.Scrolled;
            var root = new Node { Key = $"{p.Id}.{p.Load}", Type = Node.Document, Value = p.Address, Name = b.Title(p), Rect = new(0, 0, 1000, 800), HasKeyboard = p.Keyboard == null && !b.IsSilent };
            void walk(XNode x, Node into, string path, bool isInline)
            {
                if (x is XText t) { if (t.Value.Trim() != "") into.Add(new Node { Key = root.Key + path, Type = Node.Text, Name = t.Value.Trim(), Rect = Next(isInline) }); return; }
                if (x is not XElement e) return;
                string? at(string k) => (string?)e.Attribute(k);
                var key = root.Key + path + e.Name.LocalName + at("id");
                var name = at("label") ?? e.Value.Trim();
                Node made(int type, Can can = Can.None, string aria = "", string? value = null, string? url = null, bool secret = false, double height = 18, bool? isOn = null) => new()
                {
                    Key = key, Type = type, Can = can, Aria = aria, Name = name, Value = value, Url = url, IsPassword = secret, IsOn = isOn, Id = at("id") ?? "", Handle = e, HasKeyboard = p.Keyboard == key, IsEnabled = at("disabled") == null, Rect = Next(isInline) with { Height = height, Width = at("size") is { } s ? double.Parse(s) : 120 },
                };
                switch (e.Name.LocalName)
                {
                    case "a": into.Add(made(Node.Link, Can.Press, url: new Uri(new Uri(p.Address), at("href")!).AbsoluteUri)); return;
                    // One with "on" stays down once it is pressed.
                    case "button": into.Add(at("on") == null ? made(Node.Button, Can.Press) : made(Node.Button, Can.Press | Can.Toggle, isOn: p.Values.GetValueOrDefault(key, at("on")!) == "1")); return;
                    case "checkbox": if (at("gone") != null && p.Values.GetValueOrDefault(key) == "1") return; if (at("blink") != null && p.Values.GetValueOrDefault(key) == "blink") { p.Values[key] = "0"; return; } into.Add(made(Node.CheckBox, Can.Toggle | Can.Press, isOn: p.Values.GetValueOrDefault(key, at("on") ?? "0") == "1")); return;
                    case "input": into.Add(made(Node.Edit, Can.Write, value: p.Values.GetValueOrDefault(key, ""), secret: at("type") == "password")); return;
                    // Its list can't be read, as in Firefox, unless it "tells".
                    case "select":
                    {
                        var list = made(Node.ComboBox, Can.Open, value: p.Values.GetValueOrDefault(key, at("options")!.Split(',')[0]));
                        if (at("tells") != null) foreach (var o in at("options")!.Split(',')) list.Add(new Node { Key = $"{key}={o}", Type = Node.ListItem, Name = o, Can = Can.Select, Handle = e });
                        into.Add(list);
                        return;
                    }
                    case "textarea": into.Add(made(Node.Edit, Can.Write, value: p.Values.GetValueOrDefault(key, ""), height: 200)); return;
                    case "h1": { var h = new Node { Key = key, Type = Node.Text, Aria = "heading", Name = name, Rect = Next(false) }; into.Add(new Node { Key = key + "g", Type = Node.Group, Aria = "heading", Rect = h.Rect }.Add(new Node { Key = key, Type = Node.Text, Name = name, Rect = h.Rect })); return; }
                    default:
                    {
                        if (b.HidesForms && name != "" && at("label") == null && e.Name.LocalName is "form" or "div" or "p" or "label") { var k = 0; foreach (var c in e.Nodes()) walk(c, into, $"{path}/{k++}", k > 1); return; }
                        var g = new Node { Key = key, Type = Node.Group, Aria = e.Name.LocalName switch { "form" => "form", "li" => "listitem", "dialog" => "dialog", _ => "paragraph" }, IsDialog = e.Name.LocalName == "dialog", Rect = new(0, y, 1000, 20) };
                        into.Add(g);
                        var i = 0;
                        foreach (var c in e.Nodes()) walk(c, g, $"{path}/{i++}", i > 1);
                        return;
                    }
                }
            }
            Box Next(bool isInline) { if (!isInline) y += 22; return new(10, y, 120, 18); }
            var n = 0;
            foreach (var c in b.Document(p).Nodes()) walk(c, root, $"/{n++}", false);
            p.Tall = y + 22 + p.Scrolled;
            List<Node> all = [root];
            if (p.Asks is { } q)
            {
                all.Add(new Node { Key = root.Key + "?", Type = Node.Window, IsDialog = true, Name = Links.Host(new Uri(p.Address)) + " says", Rect = new(300, 10, 300, 100) }.Add(
                    new Node { Key = root.Key + "?t", Type = Node.Text, Name = q.Text, Rect = new(310, 20, 200, 20) }, new Node { Key = root.Key + "?ok", Type = Node.Button, Name = "OK", Can = Can.Press, Rect = new(310, 50, 40, 20) }, new Node { Key = root.Key + "?no", Type = Node.Button, Name = "Cancel", Can = Can.Press, Rect = new(360, 50, 60, 20) }));
                if (b.HasField) all[^1].Add(new Node { Key = root.Key + "?f", Type = Node.Edit, Name = "Answer", Can = Can.Write, HasKeyboard = p.Keyboard == root.Key + "?f", Rect = new(310, 35, 200, 20) });
            }
            return Task.FromResult(all);
        }
        public async Task<Node?> Focused() => (await Look()) is { Count: > 0 } all ? all.SelectMany(r => r.All()).FirstOrDefault(n => n.Key == P.Keyboard) ?? all[0] : null; // otherwise the page itself has it
        public Task<bool> Press(Node n)
        {
            var p = P;
            if (n.Key.Contains('?') && b.Deaf-- > 0) return Task.FromResult(true);
            if (n.Key.EndsWith("?ok")) { var does = p.Asks!.Value.Does; p.Asks = null; p.Done[does] = p.Done.GetValueOrDefault(does) + 1; return Task.FromResult(true); }
            if (n.Key.EndsWith("?no")) { p.Asks = null; return Task.FromResult(true); }
            if (n.Handle is not XElement e) return Task.FromResult(false);
            if (n.Type == Node.Link) { if ((string?)e.Attribute("target") == "_blank") b.Add(n.Url!, p.Window); else b.Go(p, n.Url!); return Task.FromResult(true); }
            if (n.Type == Node.CheckBox) { p.Values[n.Key] = (string?)e.Attribute("blink") != null ? "blink" : n.IsOn == true ? "0" : "1"; return Task.FromResult(true); }
            if (n.Type != Node.Button) return Task.FromResult(false);
            var what = (string?)e.Attribute("does") ?? n.Name;
            if (n.IsOn is { } on) p.Values[n.Key] = on ? "0" : "1";
            if ((string?)e.Attribute("opens") is { } o) { b.Add(new Uri(new Uri(p.Address), o).AbsoluteUri, p.Window); return Task.FromResult(true); }
            if ((string?)e.Attribute("asks") is { } q) p.Asks = (q, what); else p.Done[what] = p.Done.GetValueOrDefault(what) + 1;
            return Task.FromResult(true);
        }
        public Task<bool> Select(Node n)
        {
            if (n.Type != Node.ListItem) return Task.FromResult(false);
            P.Values[n.Key[..^(n.Name.Length + 1)]] = n.Name;
            P.Done[n.Name] = P.Done.GetValueOrDefault(n.Name) + 1;
            return Task.FromResult(true);
        }
        public Task<bool> Open(Node n, bool isOpen) => Task.FromResult(false);
        public Task<bool> Write(Node n, string text) { if (!n.Can.HasFlag(Can.Write) || (n.Handle as XElement)?.Attribute("keys") != null) return Task.FromResult(false); if ((n.Handle as XElement)?.Attribute("stuck") == null) P.Values[n.Key] = text; P.Notes.Add(text); return Task.FromResult(true); }
        public Task<bool> Focus(Node n) { P.Keyboard = n.Key; return Task.FromResult(true); }
        public Task<bool> Raise(Node window) => Task.FromResult(false);
        private static double Within(Page p, double y) => p.Scrolled = Math.Clamp(y, 0, Math.Max(0, p.Tall - 800));
        /// <summary>Edge and Chrome say that they have done it, and sometimes haven't. Firefox can't be asked.</summary>
        public Task<bool> Scroll(Node? n, bool isUp, bool toEnd)
        {
            var p = P;
            if (b.Scrolls == true) { var was = p.Scrolled; return Task.FromResult(Within(p, toEnd ? isUp ? 0 : p.Tall : was + (isUp ? -700 : 700)) != was); }
            return Task.FromResult(b.Scrolls == null);
        }
        public Task<bool> BringIntoView(Node n)
        {
            var p = P;
            if (n.Rect.Y < 0) Within(p, p.Scrolled + n.Rect.Y); else if (n.Rect.Bottom > 800) Within(p, p.Scrolled + n.Rect.Bottom - 800);
            return Task.FromResult(true);
        }
        public Task<bool> IsSeen(Node n) => Task.FromResult(n.Handle is not XElement e || e.Attribute("covered") == null);
        public Task<int> Selected() => Task.FromResult(0);
        public bool HasCopiedSecret => false;
        /// <summary>As the real one does right before every event.</summary>
        private void Ask() { if (!pass.MayTouch) throw new NeedsHands(); if (pass.Refusal is { } no) throw new Failure(no); }
        public Task Click(double x, double y, int count, bool isRight) { Ask(); b.Typed.Add($"click {x},{y}"); return Task.CompletedTask; }
        public Task Drag(double x, double y, double toX, double toY, bool isRight, double seconds) { Ask(); return Task.CompletedTask; }
        public Task Wheel(double x, double y, bool isUp) { Ask(); return Task.CompletedTask; }
        public async Task Key(string key, double hold) { Ask(); b.Typed.Add(key); if (key is "return" or "tab" or "space") await Hit(key); }
        /// <summary>What these keys do on a real page: Return in a form presses its button, Tab goes on to the next field or button, and both Return and space press a button that has the keyboard.</summary>
        private async Task Hit(string key)
        {
            var all = (await Look()).SelectMany(r => r.All()).ToList();
            if (all.FirstOrDefault(n => n.HasKeyboard) is not { Handle: XElement e } n) return;
            if (key == "tab") { P.Keyboard = all.SkipWhile(x => x != n).Skip(1).FirstOrDefault(x => x.Type is Node.Edit or Node.Button)?.Key; return; }
            if (n.Type == Node.Button) await Press(n);
            else if (key == "return" && e.Ancestors("form").FirstOrDefault()?.Descendants("button").FirstOrDefault() is { } main && all.FirstOrDefault(x => x.Handle == main) is { } button) await Press(button);
        }
        public async Task Type(string text)
        {
            Ask();
            b.Typed.Add($"“{text}”");
            foreach (var (part, key) in System.Text.RegularExpressions.Regex.Split(text, "(?<=[\n\t])").Select(p => (p.TrimEnd('\n', '\t'), p.EndsWith('\n') ? "return" : p.EndsWith('\t') ? "tab" : "")))
            {
                if (part != "") await Letters(part);
                if (key != "") await Hit(key);
            }
        }
        private async Task Letters(string text)
        {
            if (await Focused() is not { } n || P.Keyboard is not { } k) return;
            if (n.Type == Node.Button) { if (text.Contains(' ')) await Hit("space"); return; }
            // It passes the keyboard on when it is full, as fields for a code do.
            if ((string?)(n.Handle as XElement)?.Attribute("most") is { } most && text.Length >= int.Parse(most)) { P.Values[k] = text; await Hit("tab"); return; }
            if (n.Type != Node.ComboBox) P.Values[k] = P.Values.GetValueOrDefault(k, "") + text;
            else if (((string)((XElement)n.Handle!).Attribute("options")!).Split(',').FirstOrDefault(o => o.StartsWith(text, StringComparison.OrdinalIgnoreCase)) is { } o) P.Values[k] = o;
        }
    }
}

/// <summary>A desktop with programs that only have a name.</summary>
internal sealed class PretendDesktop : IDesktop
{
    public List<OpenApp> Open { get; } = [];
    public Func<string, Pass, IApp>? Works { get; set; }
    public bool IsBehind { get; private set; }
    /// <summary>The number of the program in front, when it is another one than the list says.</summary>
    public Func<int?>? Front { get; set; }
    public int? IsElsewhere { get; set; }
    public List<string> Log { get; } = [];
    private int count = 500;
    public PretendDesktop(params string[] running) { foreach (var p in running) Open.Add(new(p, PretendApp.Name(p), ++count)); }
    public List<OpenApp> Running() => [.. Open.Select((a, i) => a with { IsInFront = i == 0 })];
    Task IDesktop.Open(string path) { Log.Add($"open {path}"); var a = Open.FirstOrDefault(o => o.Path == path) ?? new(path, PretendApp.Name(path), ++count); Open.Remove(a); Open.Insert(0, a); return Task.CompletedTask; }
    public bool Settings(SettingsPage p) { Log.Add($"settings {p.Name}"); return true; }
    public string? InFront() => Open.FirstOrDefault()?.Path;
    public int? Who() => IsElsewhere ?? (Front is { } f ? f() : Open.FirstOrDefault()?.Pid);
    public Task<IApp> Work(string path, IReadOnlyList<string> files, Pass pass, bool isBehind, CancellationToken stop) { Log.Add($"work {path}{(isBehind ? " behind" : "")}"); IsBehind = isBehind; return Task.FromResult(Works?.Invoke(path, pass) ?? throw new Failure("no app here")); }
    public Task<bool> Quit(OpenApp a) { Log.Add($"quit {a.Title}"); return Task.FromResult(Open.RemoveAll(o => o.Pid == a.Pid) > 0); }
}
