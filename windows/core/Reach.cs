namespace Understudy;

/// <summary>The windows of one program, or one page of the user's browser, read and used through what Windows offers to screen readers. The real one works with UI Automation, and tests have some
/// that only pretend. Everything that moves the user's cursor or types asks the task's <see cref="Pass"/> right before, and throws a <see cref="Failure"/> or <see cref="NeedsHands"/> when it may not.</summary>
public interface IReach
{
    /// <summary>What is there now, the window in front first, with its dialogs, menus and panels. Of a page only the page.</summary>
    Task<List<Node>> Look();
    /// <summary>What has the keyboard, or null when Windows doesn't say.</summary>
    Task<Node?> Focused();
    /// <summary>Presses, chooses, opens or closes without the cursor. False when the control has nothing of that kind.</summary>
    Task<bool> Press(Node n);
    Task<bool> Select(Node n);
    Task<bool> Open(Node n, bool isOpen);
    Task<bool> Write(Node n, string text);
    Task<bool> Focus(Node n);
    Task<bool> Raise(Node window);
    /// <summary>Up, down, or all the way. False when nothing there can be scrolled like that.</summary>
    Task<bool> Scroll(Node? n, bool isUp, bool toEnd);
    /// <summary>Scrolls whatever it lies in until it shows. False when it doesn't offer that.</summary>
    Task<bool> BringIntoView(Node n);
    /// <summary>Whether it, or a part of it, is what one sees at its middle.</summary>
    Task<bool> IsSeen(Node n);
    /// <summary>How many letters are selected in what has the keyboard.</summary>
    Task<int> Selected();
    /// <summary>Whether what the user has copied is marked as a secret by the program it came from. The clipboard itself isn't read.</summary>
    bool HasCopiedSecret { get; }

    // With the user's own cursor and keyboard, in pixels of the screen.
    Task Click(double x, double y, int count, bool isRight);
    Task Drag(double x, double y, double toX, double toY, bool isRight, double seconds);
    Task Wheel(double x, double y, bool isUp);
    Task Key(string key, double hold);
    Task Type(string text);
}

/// <summary>A program on the user's screen that a task works in.</summary>
public interface IApp : IReach
{
    string Path { get; }
    /// <summary>What people call it.</summary>
    string Title { get; }
    int Pid { get; }
    bool HasQuit { get; }
    bool IsInFront { get; }
    /// <summary>The names of its other windows.</summary>
    Task<List<Node>> Others();
    Task<bool> ComeForward();
    Task<Picture> Shoot();
    /// <summary>The task is done with it. The program itself stays as it is, and can still come to the front.</summary>
    void Close();
}

/// <summary>An app of the user's own, on their screen. It is never ended or saved from here.</summary>
public sealed class AppSurface(IApp app, Pass pass, IReadOnlyList<string>? files = null) : ISurface, IBefore
{
    private readonly Reading reading = new(false);
    private HashSet<string>? marked = [];
    private bool isGone;
    private double looked = double.NegativeInfinity;
    public IApp App => app;
    public string Path => app.Path;
    public Pass Pass => pass;
    public Task<string> Place() => Task.FromResult(app.Title);
    public bool IsApp => true;
    public bool IsTheirApp => true;
    public bool IsInFront => app.IsInFront;
    public Func<bool> Sight() => () => app.IsInFront;
    public Func<Task<bool>> Again() => app.ComeForward;
    private string? Refusal => isGone ? "it was stopped" : pass.Refusal;

    private async Task Fresh()
    {
        if (app.HasQuit) throw new Quit(app.Title);
        reading.Take(await app.Look());
        looked = Awake.Now;
    }
    public async Task<View> Read() { await Fresh(); return reading.App(reading.Roots, await app.Others()); }
    public async Task Settle()
    {
        var end = Awake.Now + 0.8;
        var last = (await Read()).Text;
        for (var same = 0; Awake.Now < end && same < 2;) { await Task.Delay(30); var now = (await Read()).Text; same = now == last ? same + 1 : 0; last = now; }
    }
    /// <summary>What was just read is as good as reading it again.</summary>
    private async Task Current() { if (Awake.Now - looked > 0.15) await Read(); }
    public async Task<Control?> About(Act a)
    {
        await Current();
        var c = reading.About(a, app.Title, marked);
        judged = (a, c, a.Id == null && a.Kind is ("type" or "key") ? reading.Focused?.Key : null);
        return c;
    }
    /// <summary>The step as it was judged, and for a key without a number what had the keyboard then.</summary>
    private (Act Step, Control? Control, string? Keyboard)? judged;
    public async Task<string> Row(Act a) { await Current(); return agreed = reading.Row(a); }
    /// <summary>What a step is about, as it was when it was judged: what stands around it, and what it is dropped on.</summary>
    private string? agreed, dropped;
    public async Task<View> Mark() { var v = await Read(); marked = reading.Marked(); return v; }
    public async Task<(bool IsDrop, string Text)?> Under(Act a)
    {
        if (a is { Kind: "drag", ToX: { } x, ToY: { } y }) { await Current(); return (true, dropped = reading.Drop(x, y)); }
        return Rules.IsExplorer(app.Title) && Rules.Opens(a) ? (false, await Row(a)) : null;
    }
    public void Halt() { isGone = true; pass.End(); }
    public Task Close() { Halt(); app.Close(); return Task.CompletedTask; }
    /// <summary>The size that the window had in the last picture.</summary>
    private (double Width, double Height)? pictured;
    public async Task<Picture> Shoot() { var p = await app.Shoot(); pictured = (p.Width, p.Height); return p; }
    private (double Width, double Height) Size => reading.Roots.FirstOrDefault() is { } r ? (r.Rect.Width, r.Rect.Height) : default;
    public Act InPixels(Act a)
    {
        var (w, h) = pictured ?? Size;
        var k = Picture.ScaleOf(w, h);
        return a with { X = a.X / k, Y = a.Y / k, ToX = a.ToX / k, ToY = a.ToY / k };
    }
    public async Task<Box?> Spot(Act a) { await Current(); return a.Id is { } i && reading.Of(i) is { } n && await app.IsSeen(n) ? n.Rect with { X = n.Rect.X - reading.Origin.X, Y = n.Rect.Y - reading.Origin.Y } : null; }

    public async Task<string?> Do(Act a)
    {
        if (Refusal is { } no) return no;
        await Fresh();
        reading.App(reading.Roots, await app.Others());
        Node? n = null;
        if (a.Id is { } i)
        {
            n = reading.Of(i);
            if (n == null) return $"[{i}] is no longer in the window";
            if (!n.IsEnabled) return $"[{i}] is disabled";
        }
        if ((a.ToX != null || a.Id == null && a.X != null) && pictured is { } p && (Math.Abs(p.Width - Size.Width) > 1 || Math.Abs(p.Height - Size.Height) > 1)) return "NOT DONE: the window in front has another size than in the picture you have seen, so something else is at that place. Look again";
        // A moment has gone by since then.
        if (a.Guarded && agreed is { } was && reading.Row(a) != was || a is { Kind: "drag", ToX: { } dx, ToY: { } dy } && dropped is { } onto && reading.Drop(dx, dy) != onto) return Session.Changed;
        var judgedRole = (string?)null;
        if (judged is { } j && j.Step with { Guarded = false } == a with { Guarded = false })
        {
            if (j.Keyboard is { } had && reading.Focused is { } has && has.Key != had) return Elsewhere;
            var now = reading.About(a, app.Title, marked);
            if (now?.Name != j.Control?.Name || now?.Role != j.Control?.Role) return "what it says changed, so nothing was pressed. Look again";
            if (Rules.IsReturn(a) && now?.Submits != j.Control?.Submits) return "what Return would press here changed, so nothing was typed. Look again";
            judgedRole = j.Control?.Role;
        }
        var role = n == null ? "" : reading.Role(n) ?? "";
        // A real click goes to whatever lies there, and only this control was judged.
        async Task<string?> covered() => n != null && !await app.IsSeen(n) ? $"NOT DONE: something lies over [{a.Id}], or it is scrolled out of sight. Look again. If it does show there, click its place with x and y" : null;
        (double X, double Y) at() => n != null ? (n.Rect.MidX, n.Rect.MidY) : (reading.Origin.X + a.X ?? 0, reading.Origin.Y + a.Y ?? 0);
        async Task<string?> click(int count = 1, bool right = false)
        {
            if (await covered() is { } no) return no;
            if (Refusal is { } stopped) return stopped;
            var (x, y) = at();
            await app.Click(x, y, count, right);
            return null;
        }
        switch (a.Kind)
        {
            case "click":
                if (n == null) return a.X == null || a.Y == null ? "click needs an id, or x and y" : reading.Roots.FirstOrDefault()?.Rect.Has(at().X, at().Y) == false && reading.At(a.X.Value, a.Y.Value) == null ? "nothing of this app is at that point" : await click();
                if (role == "window") return await app.Raise(n) ? null : $"[{a.Id}] can't be brought to the front";
                if (role == "row") return await app.Select(n) || await app.Press(n) ? null : await click();
                if (role == "field") return await app.Focus(n) ? null : await click();
                return await app.Press(n) ? null : await click();
            case "double_click": return n == null ? "double_click needs an id" : await click(2);
            case "right_click": return n == null && (a.X == null || a.Y == null) ? "right_click needs an id, or x and y" : await Pick(a, n, click);
            case "drag":
                if (a.ToX is not { } tx || a.ToY is not { } ty || n == null && (a.X == null || a.Y == null)) return "drag needs an id, or x and y, and to_x and to_y";
                if (await covered() is { } hidden) return hidden;
                if (Refusal is { } r) return r;
                await app.Drag(at().X, at().Y, reading.Origin.X + tx, reading.Origin.Y + ty, a.Right, Math.Clamp(a.Seconds ?? 0.4, 0.1, 5));
                return null;
            case "set": return n == null || a.Text == null ? "set needs an id and text" : await Set(n, role, a.Text, a.Id!.Value, click, judgedRole == "select");
            case "type" or "key": return a.Text == null ? $"{a.Kind} needs text" : await Press(a, n);
            case "scroll":
                var isUp = Rx.Has(a.Text, "up");
                if (await app.Scroll(n, isUp, Rx.Has(a.Text, "end|bottom"))) return null;
                if (Refusal is { } over) return over;
                var front = n?.Rect ?? reading.Roots.FirstOrDefault()?.Rect ?? default;
                if (front.IsEmpty) return "no window";
                await app.Wheel(front.MidX, front.MidY, isUp);
                return null;
            case "menu": return await Menu(a.Text ?? "");
            case "goto": return "this is an app, not a web page";
            default: return $"unknown action \"{a.Kind}\"";
        }
    }

    private const string Elsewhere = "NOT DONE: something else has got the keyboard just now. Look again";
    private static readonly HashSet<string> yes = Words.Set("on true yes 1 checked");
    private async Task<string?> Set(Node n, string role, string text, int i, Func<int, bool, Task<string?>> click, bool choose)
    {
        if (role is "checkbox" || n.IsOn != null && role is not ("field" or "select" or "menu button" or "slider" or "stepper"))
        {
            var on = yes.Contains(text.ToLowerInvariant());
            if ((n.IsOn ?? false) == on) return null;
            if (!await app.Press(n) && await click(1, false) is { } no) return no;
            await Fresh();
            return reading.Same(n)?.IsOn is { } now && now != on ? $"[{i}] did not change" : null;
        }
        if (role is "select" or "menu button") return await Choose(n, role, text, i);
        // An editable dropdown chooses its entry only when that was judged, and otherwise writes text.
        if (n.Type == Node.ComboBox)
        {
            var found = reading.Option(n, text);
            if (choose != (found != null)) return "what it says changed, so nothing was pressed. Look again";
            if (found is { } one)
            {
                if (Refusal is { } stop) return stop;
                if (await app.Select(one) || await app.Press(one))
                {
                    if (n.IsOpen == true) await app.Open(n, false);
                    for (var k = 0; k < 10; k++) { await Fresh(); if (reading.Same(n) is not { } now || string.IsNullOrEmpty(now.Value) || Menus.Bare(now.Value) == Menus.Bare(text)) return null; await Task.Delay(30); }
                    return $"[{i}] still shows \"{reading.Same(n)?.Value}\"";
                }
            }
        }
        // What isn't shown would be gone.
        if (n.Value is { Length: > Reading.Shown } was && was != text) return $"NOT DONE: the text in there has {was.Length} characters, and only the first {Reading.Shown} are shown to you, so setting it anew would delete the rest. Click where the change belongs and use type and delete";
        if (Refusal is { } stopped) return stopped;
        if (!await app.Write(n, text)) return $"[{i}] can't be set; click it and use type";
        await Fresh();
        static string plain(string? s) => (s ?? "").Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd('\n');
        return reading.Same(n) is not { } after || plain(after.Value) == plain(text) ? null : $"[{i}] now shows \"{(after.Value ?? "").Cut(200)}\"";
    }
    private static IEnumerable<Node> Items(IEnumerable<Node> roots) => roots.SelectMany(r => r.All()).Where(x => x.Type is Node.ListItem or Node.MenuItem);
    private string Said(Node n) => Menus.Bare(reading.Label(n));
    private async Task<string?> Choose(Node n, string role, string text, int i)
    {
        var before = reading.Marked();
        List<Node> options() => [.. Items(reading.Same(n) is { } x ? [x] : []).Concat(Items(reading.Roots).Where(x => !before.Contains(x.Key))).DistinctBy(x => x.Key)];
        var all = options();
        var isOpened = false;
        if (!all.Any(o => Said(o) == Menus.Bare(text)))
        {
            isOpened = await app.Open(n, true) || await app.Press(n);
            if (!isOpened) return $"[{i}] doesn't open; click it";
            for (var k = 0; k < 20 && !all.Any(o => Said(o) == Menus.Bare(text)); k++) { await Task.Delay(40); await Fresh(); all = options(); }
        }
        if (all.FirstOrDefault(o => Said(o) == Menus.Bare(text)) is not { } m)
        {
            if (isOpened) await app.Open(n, false);
            return $"[{i}] has no option \"{text}\". Options: {string.Join(", ", all.Select(reading.Label).Where(s => s != "").Take(80))}";
        }
        if (Refusal is { } no) return no;
        var isChosen = role == "select" && await app.Select(m) || await app.Press(m) || await app.Select(m);
        if (isOpened && role == "select") await app.Open(n, false);
        if (!isChosen) return $"\"{text}\" can't be chosen in [{i}]";
        if (role != "select") return null;
        for (var k = 0; k < 10; k++) { await Fresh(); if (reading.Same(n) is not { } now || string.IsNullOrEmpty(now.Value) || Menus.Bare(now.Value) == Menus.Bare(text)) return null; await Task.Delay(30); }
        return $"[{i}] still shows \"{reading.Same(n)?.Value}\"";
    }

    /// <summary>A right click, and what to pick from the menu it opens. The menu is never left open, because the user's typing would go to it.</summary>
    private async Task<string?> Pick(Act a, Node? n, Func<int, bool, Task<string?>> click)
    {
        if (await Clipboard(a.Text) is { } no) return no;
        var before = reading.Marked();
        if (await click(1, true) is { } wrong) return wrong;
        List<Node> menu = [];
        for (var k = 0; k < 40 && menu.Count == 0; k++) { await Task.Delay(30); await Fresh(); menu = [.. reading.Roots.SelectMany(r => r.All()).Where(x => x.Type == Node.MenuItem && !before.Contains(x.Key) && Said(x) != "")]; }
        async Task close() { if (menu.Count > 0) await Quietly(() => app.Key("escape", 0.03)); }
        if (menu.Count == 0) return "no menu could be read there";
        var names = string.Join(", ", menu.Select(reading.Label));
        if (a.Text is not { } text) { await close(); return $"nothing picked yet. The menu has: {names}. Repeat right_click with one of them in text"; }
        if (menu.FirstOrDefault(m => Said(m) == Menus.Bare(text)) is not { } item) { await close(); return $"the menu there has no \"{text}\". It has: {names}"; }
        if (!item.IsEnabled) { await close(); return $"\"{text}\" is greyed out right now"; }
        if (Refusal is { } stopped) return stopped;
        if (await app.Press(item)) return null;
        await close();
        return $"\"{text}\" can't be picked";
    }
    private static async Task Quietly(Func<Task> f) { try { await f(); } catch (Exception e) when (e is Failure or NeedsHands) { } }
    private async Task<string?> Clipboard(string? command)
    {
        var c = Menus.Bare(command ?? "");
        if (c.StartsWith("paste") && app.HasCopiedSecret) return "NOT DONE: what the user has copied is a password, and those are off limits";
        return c.StartsWith("paste") || c.StartsWith("cut") ? await LongSelected() : null;
    }
    /// <summary>Typed over, what isn't shown would be gone.</summary>
    private async Task<string?> LongSelected() => await app.Selected() is > Reading.Shown and var n ? $"NOT DONE: {n} characters are selected there, and only the first {Reading.Shown} of them are shown to you, so this could delete the rest. Click where the change belongs first" : null;

    /// <summary>A command from the app's own menus, by the way there: "File > Export as PDF…".</summary>
    private async Task<string?> Menu(string way)
    {
        // Some programs call the bar a menu, as it is the first one in the window and always there.
        var bars = reading.Roots.FirstOrDefault()?.All().Where(n => n.Type is Node.MenuBar or Node.Menu && n.Id != "SystemMenuBar" && n.Children.Any(c => c.Type == Node.MenuItem) && !n.Up().Any(p => p.Type is Node.TitleBar or Node.Menu or Node.MenuItem)).ToList() ?? [];
        if ((bars.FirstOrDefault(n => n.Type == Node.MenuBar) ?? bars.FirstOrDefault()) is not { } bar) return "this app has no menu bar that can be read. Use its buttons, a shortcut, or right_click";
        List<Node> here = [.. bar.All().Where(n => n.Type == Node.MenuItem)];
        var left = Menus.Parts(way);
        List<string> done = [];
        string names(IEnumerable<Node> some) => string.Join(", ", some.Take(60).Select(n => reading.Label(n) + (n.IsEnabled ? "" : " (greyed out)")));
        if (left.Count == 0) return "nothing picked yet. The menus: " + names(here);
        if (await Clipboard(left[^1]) is { } no) return no;
        Node? open = null;
        async Task close() { if (open != null && !await app.Open(open, false)) await Quietly(() => app.Key("escape", 0.03)); }
        foreach (var (part, isLast) in left.Select((p, k) => (p, k == left.Count - 1)))
        {
            string there = done.Count == 0 ? "the menus" : Words.Quote(string.Join(" > ", done));
            if (here.FirstOrDefault(n => Said(n) == Menus.Bare(part)) is not { } item) { await close(); return $"there is no {Words.Quote(part)} in {there}. There is: {names(here)}"; }
            done.Add(reading.Label(item));
            var way2 = Words.Quote(string.Join(" > ", done));
            if (!item.IsEnabled) { await close(); return $"{way2} is greyed out right now"; }
            if (Refusal is { } stopped) { await close(); return stopped; }
            var isMenu = item.Can.HasFlag(Can.Open) || done.Count == 1;
            if (isLast && !isMenu)
            {
                if (IsQuit(item)) { await close(); return "NOT DONE: use the tool app with quit for that, and only when the user has asked for it"; }
                if (await app.Press(item)) return null;
                await close();
                return $"{way2} can't be picked";
            }
            if (!isMenu) { await close(); return $"{way2} has nothing further in it"; }
            var before = reading.Marked();
            if (!await app.Open(item, true) && !await app.Press(item)) { await close(); return $"{way2} doesn't open"; }
            open ??= item;
            List<Node> more = [];
            for (var k = 0; k < 40 && more.Count == 0; k++) { await Task.Delay(25); await Fresh(); more = [.. Items(reading.Roots).Where(n => n.Type == Node.MenuItem && n.Key != item.Key && (!before.Contains(n.Key) || reading.Same(item) is { } now && n.IsIn(now)) && Said(n) != "")]; }
            if (more.Count == 0) { await close(); return $"{way2} is empty right now"; }
            if (isLast) { await close(); return $"nothing picked yet. In {way2} there is: {names(more)}"; }
            here = more;
        }
        return null;
    }
    private bool IsQuit(Node n) => Rx.Is(Said(n), "^(exit|quit|beenden|quitter|salir|esci|sair|afsluiten|avsluta|zamknij|выход|退出|終了)$");

    // MARK: Keys

    /// <summary>Why keys must not be sent now, or null. What takes no keyboard leaves it where it was, such as in a password field. <paramref name="e"/> is where they should go.</summary>
    private async Task<string?> Astray(Node? e, int? i, string? key)
    {
        bool isInside(Node? x) => x != null && e != null && reading.Role(e) == "field" && reading.Same(x)?.IsIn(e) == true;
        var f = await app.Focused();
        for (var k = 0; k < 10 && e != null && f?.Key != e.Key && !isInside(f); k++) { await Task.Delay(20); f = await app.Focused(); }
        if (f == null)
        {
            if (e == null && key != null && (Keys.OnlyMoves(key) || Keys.Read(key) is var k1 && k1.Mods.Contains("ctrl") && k1.Key is not ("return" or "delete" or "v" or "x"))) return null;
            return e == null ? "NOT DONE: the app doesn't say what has the keyboard, so nothing was pressed. Click the field or the button first, or use its id"
                : "the app doesn't say what has the keyboard, so nothing was typed. Click the field first, look, and try again, or use set";
        }
        var known = reading.Same(f) ?? f;
        bool isSecret(Node x) => x.IsPassword || reading.Role(x) == "field" && Rules.IsCard(string.Join(' ', x.Name, x.Id, x.Help));
        if ((isSecret(f) || isSecret(known)) && !(key != null && Keys.OnlyMoves(key))) return "NOT DONE: a field for a password or for card details has the keyboard, and those are off limits";
        if (e == null || f.Key == e.Key) return null;
        // A shortcut is for the whole window, but Return and delete are for what has the keyboard or is selected.
        if (key != null && Keys.Read(key) is var k2 && k2.Mods.Contains("ctrl") && k2.Key is not ("return" or "delete")) return null;
        var named = i is { } n ? $"[{n}]" : "it";
        // What was judged is the control that was named, and a field or button inside of it may be one that sends or deletes.
        if (known.IsIn(e)) return reading.Role(e) == "field" ? null : $"something inside of {named} has the keyboard, and not {named} itself, so nothing was typed. Do it without an id, so that it is about what has the keyboard";
        // A list gets the keys for whatever is selected in it.
        if (reading.Role(e) == "row" && e.IsIn(known)) return e.IsSelected ? null : $"{named} isn't selected, so nothing was typed. Click it first";
        return $"{named} doesn't take the keyboard, so nothing was typed. Click the field first, and use its id";
    }
    private async Task<string?> Press(Act a, Node? n)
    {
        var text = a.Text!;
        // Not when it has the keyboard already, because that would drop what is selected in it.
        var at = n != null ? await app.Focused() : null;
        if (n != null && at?.Key != n.Key && !(at != null && reading.Role(n) == "field" && reading.Same(at)?.IsIn(n) == true)) await app.Focus(n);
        if ((await Astray(n, a.Id, a.Kind == "key" ? text : null) ?? Refusal) is { } no) return no;
        if (n == null && judged?.Keyboard is { } j && await app.Focused() is { } has && has.Key != j) return Elsewhere;
        var k = Keys.Read(text);
        if (a.Kind == "key" && k.Key == "v" && k.Mods.Contains("ctrl") && app.HasCopiedSecret) return "NOT DONE: what the user has copied is a password, and those are off limits";
        // Copying and saving leave it as it is.
        if ((a.Kind == "type" || !(Keys.OnlyMoves(text) || k.Key is "c" or "s" && k.Mods.SetEquals(["ctrl"]))) && await LongSelected() is { } most) return most;
        if (a.Kind == "key")
        {
            var isSave = k.Key == "s" && k.Mods.SetEquals(["ctrl"]);
            var file = isSave ? files?.FirstOrDefault() : null;
            var before = Stamp(file);
            await app.Key(text, Math.Clamp(a.Seconds ?? 0.03, 0.03, 10));
            if (file == null) return null;
            for (var t = 0; t < 40; t++) { if (Stamp(file) != before) return null; await Task.Delay(25); }
            return "sent, but the file on disk didn't change. That is normal when nothing was left to save, and then it counts as done";
        }
        var wanted = text.Trim('\n', '\r');
        var field = await app.Focused();
        var was = field?.Value;
        if (await Lines(app, text) is { } part) return part;
        if (wanted == "" || field == null || was == null) return null;
        string? now = null;
        for (var t = 0; t < 20; t++) { now = (await app.Focused()) is { } f && f.Key == field.Key ? f.Value : null; if (now == null || now.Replace("\r\n", "\n").Replace('\r', '\n').Contains(wanted.Replace("\r\n", "\n"))) return null; await Task.Delay(25); }
        // Some apps correct what is typed.
        if (now == was) return null;
        var same = 0;
        while (same < Math.Min(now!.Length, was.Length) && now[same] == was[same]) same++;
        return $"typed, but the app changed the text. From there on it shows \"{now[same..].Cut(200)}\"";
    }
    /// <summary>Types it line by line. A new line is Return, and only what has the keyboard now was judged for that. After it something else may have the keyboard, such as the next field, and the rest isn't for that.</summary>
    internal static async Task<string?> Lines(IReach r, string text)
    {
        var lines = text.ReplaceLineEndings("\n").Split('\n');
        if (lines.Length == 1) { await r.Type(text); return null; }
        var at = await r.Focused();
        async Task<bool> moved() => at == null || (await r.Focused())?.Key != at.Key;
        for (var i = 0; i < lines.Length; i++)
        {
            var isMore = lines.Skip(i).Any(l => l != "");
            if (i > 0)
            {
                if (at != null && await moved()) return "NOT DONE: something else has the keyboard now, so Return was not pressed, and only a part is typed. Look again";
                await r.Key("return", 0.03);
                if (!isMore) continue;
                // What Return does comes a moment later. In a text of several lines it is only a new line.
                if (at == null || !Reading.IsTall(at)) await Task.Delay(120);
                if (await moved()) return $"NOT DONE: Return was pressed after line {i} of {lines.Length}, and the rest was not typed, because something else has the keyboard now. Look again";
            }
            if (lines[i] != "") await r.Type(lines[i]);
        }
        return null;
    }
    private static string Stamp(string? file) { try { return file != null && new FileInfo(file) is { Exists: true } f ? $"{f.Length} {f.LastWriteTimeUtc.Ticks}" : ""; } catch (IOException) { return ""; } }

    public string Hint => $"This is the user's own {app.Title}, in front of them, and they watch. When it has a menu bar, use the action menu with the way there, such as \"File > New\"; with only \"File\" you get what is in it, and with nothing the names of the menus. What you don't find in the text may be behind a button such as More, or call look for a picture. Don't close or quit anything they haven't asked you to, and leave it as it is when you are done.";
}
