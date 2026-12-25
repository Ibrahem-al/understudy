namespace Understudy.Tests;

/// <summary>Something in a window of <see cref="PretendApp"/>.</summary>
internal sealed class Thing(string key, int type, string name = "", params Thing[] inside)
{
    public string Key => key;
    public int Type => type;
    public string Name { get; set; } = name;
    public string? Value { get; set; }
    public string Aria { get; init; } = "";
    public Box Rect { get; set; } = new(120, 90, 200, 20);
    public Can Can { get; init; } = type is Node.Button or Node.MenuItem ? Can.Press : type == Node.Edit ? Can.Write : Can.None;
    public bool IsEnabled { get; set; } = true;
    public bool IsSelected { get; init; }
    public bool IsPassword { get; init; }
    public bool IsDialog { get; init; }
    public bool? IsOn { get; set; }
    public bool? IsOpen { get; set; }
    /// <summary>It says that it has the keyboard, whatever really has it.</summary>
    public bool Claims { get; init; }
    /// <summary>Whether it gets the keyboard when it is asked to take it.</summary>
    public bool TakesFocus { get; init; } = type == Node.Edit;
    public int OpenDelayMs { get; init; }
    public bool OptionsReady { get; set; } = true;
    public List<Thing> Inside { get; set; } = [.. inside];
    /// <summary>Entries that only appear in the tree while the control is open, as in WPF and WinUI dropdowns.</summary>
    public List<Thing> Options { get; init; } = [];
    private IEnumerable<Thing> Shown => IsOpen == true && OptionsReady ? Inside.Concat(Options) : Inside;
    public IEnumerable<Thing> All() => Shown.SelectMany(t => t.All()).Prepend(this);
    public Node Of(string? keyboard) => new Node
    {
        Key = Key, Type = Type, Name = Name, Value = Value, Aria = Aria, Rect = Rect, Can = Can, IsEnabled = IsEnabled, IsSelected = IsSelected, IsPassword = IsPassword, IsDialog = IsDialog, IsOn = IsOn, IsOpen = IsOpen, HasKeyboard = Key == keyboard || Claims, Handle = this,
    }.Add([.. Shown.Select(t => t.Of(keyboard))]);
}

/// <summary>A program made of a few named things, which writes down what was done to it. It asks the task's pass right before it is clicked or typed into, as the real one does.</summary>
internal sealed class PretendApp : IApp
{
    public PretendApp(string path, Pass pass) { (Path, Pass) = (path, pass); Pid = ++count; }
    private static int count = 1000;
    public Pass Pass { get; set; }
    public string Path { get; }
    public string Title => Name(Path);
    public static string Name(string path) => Rules.Apps.Find(path)?.Title ?? Rules.Title(path);
    public int Pid { get; }
    public bool HasQuit { get; set; }
    public bool IsClosed { get; private set; }
    public void Close() => IsClosed = true;
    public bool IsInFront { get; set; } = true;
    public List<string> Calls { get; init; } = [];
    public List<Thing> Windows { get; init; } =
    [
        new("window", Node.Window, "Untitled", new Thing("title", Node.Edit, "Title") { Value = "old" }, new("bold", Node.CheckBox, "Bold") { IsOn = false, Rect = new(120, 120, 60, 20) },
            new("ask", Node.Window, "", new Thing("asks", Node.Text, "Delete “Layer 1”?") { Rect = new(300, 90, 200, 20) }, new("ok", Node.Button, "OK") { Rect = new(500, 180, 60, 20) }) { IsDialog = true, Rect = new(300, 80, 300, 150) }) { Rect = new(100, 50, 800, 600) },
    ];
    public List<string> Behind { get; } = [];
    public string? Keyboard { get; set; } = "title";
    /// <summary>What lies at a place, when it isn't what the frames say.</summary>
    public Func<double, double, string?>? Lies { get; set; }
    public string Chosen { get; set; } = "";
    /// <summary>Where a tab leads.</summary>
    public string? TabTo { get; set; }
    /// <summary>What has the keyboard after Return, a moment later.</summary>
    public string? ReturnTo { get; set; }
    public bool HasCopiedSecret { get; set; }
    public Thing this[string key] => Windows.SelectMany(w => w.All()).First(t => t.Key == key);
    private Thing? Find(string? key) => Windows.SelectMany(w => w.All()).FirstOrDefault(t => t.Key == key);

    /// <summary>"File" with a few commands, and "Help".</summary>
    public PretendApp WithMenus(int kind = Node.MenuBar)
    {
        Windows[0].Inside.Insert(0, new("bar", kind, "", new Thing("file", Node.MenuItem, "File") { Can = Can.Open }, new("help", Node.MenuItem, "Help") { Can = Can.Open }) { Rect = new(100, 50, 300, 20) });
        menus["file"] = [new("new", Node.MenuItem, "New\tCtrl+N"), new("delete", Node.MenuItem, "Delete"), new("rename", Node.MenuItem, "Rename…") { IsEnabled = false }, new("export", Node.MenuItem, "Export") { Can = Can.Open }, new("cut", Node.MenuItem, "Cut"), new("exit", Node.MenuItem, "Exit")];
        menus["export"] = [new("pdf", Node.MenuItem, "As PDF…")];
        menus["help"] = [new("about", Node.MenuItem, "About")];
        return this;
    }
    public Dictionary<string, List<Thing>> Popups => menus;
    private readonly Dictionary<string, List<Thing>> menus = [];
    /// <summary>What a right click opens.</summary>
    public List<Thing> Context { get; init; } = [];
    private void Popup(string key, List<Thing> items) => Windows.Add(new($"popup {key}", Node.Menu, "", [.. items]) { Rect = new(100, 70, 200, 200) });
    private void Shut() => Windows.RemoveAll(w => w.Key.StartsWith("popup "));

    public bool CanComeForward { get; set; } = true;
    public int ComeForwardCalls { get; private set; }
    public Func<Node?>? LiveFocused { get; set; }
    public Task<List<Node>> Look() { var k = IsInFront ? Keyboard : ""; var all = Windows.Select(w => w.Of(k)).ToList(); Reading.GiveKeyboard(all, k); return Task.FromResult(all); }
    public async Task<Node?> Focused()
    {
        if (!IsInFront) { if (!Pass.MayTouch) return null; if (!await ComeForward()) throw new Failure("its window doesn’t come to the front, so nothing was pressed"); }
        return LiveFocused != null ? LiveFocused() : (await Look()).SelectMany(w => w.All()).FirstOrDefault(n => n.Key == Keyboard);
    }
    public Task<List<Node>> Others() => Task.FromResult(Behind.Select(b => new Node { Key = $"behind {b}", Type = Node.Window, Name = b }).ToList());
    public Task<bool> ComeForward() { ComeForwardCalls++; if (!CanComeForward) return Task.FromResult(false); if (!IsInFront) Pass.Brings(); return Task.FromResult(IsInFront = true); }
    public Picture? Picture { get; set; }
    public Task<Picture> Shoot() => Task.FromResult(Picture ?? throw new Failure("no picture here"));
    public Task<bool> Press(Node n)
    {
        if (n.Handle is not Thing t || !t.Can.HasFlag(Can.Press)) return Task.FromResult(false);
        if (t.IsOn is { } on) t.IsOn = !on;
        if (t.Type == Node.MenuItem) Shut();
        if (t.Type == Node.ListItem && Windows.SelectMany(w => w.All()).FirstOrDefault(p => p.Type == Node.ComboBox && (p.Inside.Contains(t) || p.Options.Contains(t) || menus.TryGetValue(p.Key, out var m) && m.Contains(t))) is { } box) box.Value = t.Name;
        Calls.Add($"press {t.Key}");
        return Task.FromResult(true);
    }
    public Task<bool> Select(Node n) => Task.FromResult(false);
    public Task<bool> Open(Node n, bool isOpen)
    {
        if (n.Handle is Thing { Type: Node.ComboBox } box && box.Can.HasFlag(Can.Open))
        {
            box.IsOpen = isOpen;
            if (isOpen && box.OpenDelayMs > 0)
            {
                box.OptionsReady = false;
                if (menus.TryGetValue(n.Key, out var delayed)) { Popup(n.Key, []); _ = FillPopupLater(box, n.Key, delayed); }
                else _ = FillLater(box);
            }
            else
            {
                box.OptionsReady = true;
                if (menus.TryGetValue(n.Key, out var list)) { if (isOpen) Popup(n.Key, list); else Shut(); }
            }
            return Task.FromResult(true);
        }
        if (!menus.TryGetValue(n.Key, out var items)) return Task.FromResult(false);
        if (n.Handle is Thing btn && isOpen && btn.OpenDelayMs > 0) { btn.IsOpen = true; Popup(n.Key, []); _ = FillPopupLater(btn, n.Key, items); return Task.FromResult(true); }
        if (n.Handle is Thing t) t.IsOpen = isOpen;
        if (isOpen) Popup(n.Key, items); else Shut();
        return Task.FromResult(true);
    }
    private static async Task FillLater(Thing box) { await Task.Delay(box.OpenDelayMs); if (box.IsOpen == true) box.OptionsReady = true; }
    private async Task FillPopupLater(Thing owner, string key, List<Thing> items) { await Task.Delay(owner.OpenDelayMs); if (owner.IsOpen == true) { Shut(); Popup(key, items); } }
    public Task<bool> Write(Node n, string text) { if (n.Handle is not Thing t || !t.Can.HasFlag(Can.Write)) return Task.FromResult(false); t.Value = text; Calls.Add($"write {t.Key}"); return Task.FromResult(true); }
    public Task<bool> Focus(Node n) { if (n.Handle is not Thing { TakesFocus: true } t) return Task.FromResult(false); Keyboard = t.Key; return Task.FromResult(true); }
    public Task<bool> Raise(Node window) { Calls.Add($"raise {window.Name}"); return Task.FromResult(true); }
    public Task<bool> Scroll(Node? n, bool isUp, bool toEnd) => Task.FromResult(true);
    public Task<bool> BringIntoView(Node n) => Task.FromResult(false);
    public Task<bool> IsSeen(Node n) => Task.FromResult(Lies is not { } f || f(n.Rect.MidX, n.Rect.MidY) is { } k && Find(k) != null && ((Thing)n.Handle!).All().Any(t => t.Key == k));
    public Task<int> Selected() => Task.FromResult(Chosen.Length);
    private void Ask() { if (!Pass.MayTouch) throw new NeedsHands(); if (Pass.Refusal is { } no) throw new Failure(no); }
    private async Task Front() { Ask(); if (!IsInFront && !await ComeForward()) throw new Failure("its window doesn’t come to the front, so nothing was pressed"); }
    public Task Click(double x, double y, int times, bool isRight) { Ask(); Calls.Add($"{(isRight ? "right" : times == 2 ? "double" : "click")} {x},{y}"); if (isRight && Context.Count > 0) Popup("context", Context); return Task.CompletedTask; }
    public Task Drag(double x, double y, double toX, double toY, bool isRight, double seconds) { Ask(); Calls.Add($"drag {toX},{toY}"); return Task.CompletedTask; }
    public Task Wheel(double x, double y, bool isUp) { Ask(); return Task.CompletedTask; }
    public async Task Key(string key, double hold) { await Front(); if (key == "escape") Shut(); Calls.Add($"key {key}"); if (key == "tab" && TabTo != null) Keyboard = TabTo; if (key == "return" && ReturnTo is { } to) _ = Later(to); }
    private async Task Later(string to) { await Task.Delay(50); Keyboard = to; }
    public async Task Type(string text) { await Front(); Calls.Add($"type {text}"); if (Find(Keyboard) is { Type: Node.Edit } t) t.Value += text; }
}
