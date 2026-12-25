namespace Understudy.Tests;

/// <summary>Apps of the user's own, in front of them. A stand-in takes the place of the app everywhere here.</summary>
[Collection(OnTime.Name)]
public sealed class AppTests : Checks
{
    private const string Notepad = "app:Microsoft.WindowsNotepad_8wekyb3d8bbwe!App", Calculator = "app:Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", Explorer = @"C:\Windows\explorer.exe";
    /// <summary>One task, and the app that it opened last.</summary>
    private sealed class Stand
    {
        public PretendDesktop Desktop { get; } = new();
        public List<string> Opened { get; } = [];
        public PretendApp App { get; private set; } = null!;
        public Func<string, PretendApp>? Makes { get; init; }
        public Front Front { get; }
        /// <summary>The number of the program in front of the user, if they are somewhere else.</summary>
        public int? Elsewhere { get => Desktop.IsElsewhere; set => Desktop.IsElsewhere = value; }
        public Stand(string? inFront = null, Scene? scene = null, int id = 0)
        {
            if (inFront != null) Desktop.Open.Add(new(inFront, Rules.Title(inFront), 5));
            Desktop.Works = (p, pass) => { Opened.Add(p); App = Makes?.Invoke(p) ?? new(p, pass); App.Pass = pass; return App; };
            Desktop.Front = () => App?.Pid;
            Front = new(new PretendBrowser((_, _) => null), Desktop, _ => Task.FromResult(""), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false), scene: scene, id: id) { Redraw = 0.02 };
        }
        public Session Session(string wish, Session.Ask? ask = null, Session.Login? login = null) =>
            new(true, async (t, _) => await Front.Surface(t) ?? throw new Failure("only their own apps here"), ask ?? ((_, _) => Task.FromResult(false)), Front, login: login ?? ((_, _, _) => Task.FromResult(true))) { Wish = wish };
    }
    private static Act Do(string kind, int? id = null, string? text = null, bool harmless = false) => new(kind, text, id) { Harmless = harmless };
    private int Find(string v, string what) { if (Rx.Make(@"\[(\d+) " + what).Match(v) is { Success: true } m) return int.Parse(m.Groups[1].Value); Fail($"no {what} in {v}"); return -1; }

    [Fact] public void WorksInAnAppOfTheirs() => Loop.Run(async () =>
    {
        List<string> questions = [];
        var says = false;
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()).WithMenus(); a.Behind.Add("Taxes"); return a; } };
        var s = t.Session("write new into Notepad", (_, d) => { questions.Add(d); return Task.FromResult(says); });
        var v = (await s.Open("Notepad")).Text;
        Expect(t.Opened.SequenceEqual([Notepad]) && v.Contains("field \"Title\" = \"old\"]") && v.Contains("use the action menu"), v);
        int title = Find(v, "field \"Title"), taxes = Find(v, "window \"Taxes");
        Expect(!(await s.Do([Do("set", title, "new"), Do("click", taxes)])).Failed);
        Expect(t.App["title"].Value == "new" && t.App.Calls[^1] == "raise Taxes");
        // Menus: what there is, picking, and what isn't there.
        Task<Result> menu(string way) => s.Do([Do("menu", text: way)]);
        Expect((await menu("")).Text.Contains("The menus: File, Help"));
        var r = await menu("File");
        Expect(Rx.Is(r.Text, @"New.*, Delete, Rename… \(greyed out\), Export"), r.Text);
        r = await menu("File > New");
        Expect(!r.Failed && t.App.Calls[^1] == "press new", r.Text);
        r = await menu("file → export → as pdf...");
        Expect(!r.Failed && t.App.Calls[^1] == "press pdf", r.Text);
        r = await menu("File > Rename");
        Expect(r.Text.Contains("greyed out") && t.App.Calls[^1] is "press pdf" or "key escape", r.Text);
        r = await menu("File > Print");
        Expect(r.Text.Contains("there is no “Print” in “File”"), r.Text);
        r = await menu("File > Exit");
        Expect(r.Failed && !t.App.Calls.Contains("press exit"), r.Text);
        Expect((await s.Do([Do("key", text: "alt+f4")])).Text.Contains("tool app"));
        // A risky command asks, and a yes is for one time.
        r = await menu("File > Delete");
        Expect(r.Text.Contains("this in menu") && !t.App.Calls.Contains("press delete"), r.Text);
        var ask = Do("menu", text: "File > Delete");
        Expect((await s.AskUser("Delete it?", null, ask)).Yes == false && questions.SequenceEqual(["picks “File > Delete” from the menus of Notepad"]), string.Join('|', questions));
        says = true;
        Expect((await s.AskUser("Delete it?", null, ask)).Yes == true);
        r = await menu("File > Delete");
        Expect(!r.Failed && t.App.Calls[^1] == "press delete", r.Text);
        Expect((await menu("File > Delete")).Text.Contains("NOT DONE") && t.App.Calls.Count(c => c == "press delete") == 1);
        // Opened a second time it is the same one, and at the end it stays open.
        Expect(!(await s.Open("Notepad")).Failed && t.Opened.Count == 1);
        Expect(!t.App.IsClosed);
        await s.Close();
        Expect(t.App.IsClosed && !t.App.HasQuit && !t.Desktop.Log.Any(l => l.StartsWith("quit")));
    });
    [Fact] public void RiskyKeysWaitForAYes() => Loop.Run(async () =>
    {
        var t = new Stand();
        var s = t.Session("write in Notepad");
        Expect((await s.Open("Terminal")).Failed && t.Opened.Count == 0, "off limits, so it isn't even opened");
        Expect(!(await s.Open("Notepad")).Failed);
        // In a field it would be harmless, and right after it was judged something else gets the keyboard.
        t.App.Keyboard = "ok";
        var r = await s.Do([Do("key", text: "delete")]);
        Expect(r.Text.Contains("something else has got the keyboard") && t.App.Calls.Count == 0, r.Text);
        await Task.Delay(200);
        r = await s.Do([Do("key", text: "delete")]);
        Expect(r.Failed && r.Text.Contains("deletes something") && t.App.Calls.Count == 0, r.Text);
        Expect((await s.Do([Do("key", text: "delete", harmless: true)])).Failed, "the model can't wave that through");
        Expect((await s.Do([Do("key", text: "ctrl+k")])).Failed);
        r = await s.Do([Do("key", text: "ctrl+k", harmless: true), Do("key", text: "ctrl+c")]);
        Expect(t.App.Calls.SequenceEqual(["key ctrl+k", "key ctrl+c"]), r.Text);
        await s.Close();
    });
    [Fact] public void NothingIsTypedWhereItWasNotMeant() => Loop.Run(async () =>
    {
        var a = new PretendApp(Notepad, new());
        a.Pass.Begin();
        a.Pass.Hands(true);
        var w = a.Windows[0];
        Thing title = w.Inside[0], bold = w.Inside[1], secret = new("secret", Node.Edit, "Password") { IsPassword = true, Rect = new(120, 200, 200, 20) };
        w.Inside = [title, bold, secret];
        var s = new AppSurface(a, a.Pass);
        var v = (await s.Read()).Text;
        int field = Find(v, "field \"Title"), box = Find(v, "checkbox");
        async Task<string> act(Act x) => await s.Do(x) ?? "done";
        a.Keyboard = "secret";
        foreach (var x in new[] { Do("type", box, "x"), Do("key", box, "ctrl+v"), Do("key", text: "ctrl+v"), Do("type", text: "x") }) Expect((await act(x)).Contains("off limits"), $"{x}");
        Expect(await act(Do("key", text: "tab")) == "done");
        a.Keyboard = "title";
        Expect((await act(Do("type", box, "x"))).Contains("doesn't take the keyboard"), "a field has it, and what was named is a checkbox");
        Expect(a.Calls.SequenceEqual(["key tab"]), string.Join('|', a.Calls));
        a.Keyboard = "bold";
        await act(Do("type", field, "x"));
        Expect(a.Keyboard == "title" && a.Calls.Contains("type x"), "one that does take it");
        // A row with a field for messages in it: the row was judged, and the field would send.
        w.Inside = [title, bold, secret, new("row", Node.DataItem, "Ada", new Thing("message", Node.Edit, "Message") { Value = "", Rect = new(120, 300, 200, 20) }) { Rect = new(120, 300, 200, 40) }, new("text", Node.Edit, "Text") { Value = "old", Rect = new(120, 350, 200, 20) }];
        v = (await s.Read()).Text;
        var row = Find(v, "row");
        a.Keyboard = "message";
        foreach (var x in new[] { Do("type", row, "hi\n"), Do("key", row, "return"), Do("key", row, "ctrl+return"), Do("type", row, " ") }) Expect((await act(x)).Contains("something inside of"), $"{x} {await act(x)}");
        a.Keyboard = "window"; // the window around a control that doesn't take the keyboard
        Expect((await act(Do("key", box, "delete"))).Contains("doesn't take the keyboard"));
        a.Keyboard = "window";
        Expect((await act(Do("key", row, "delete"))).Contains("isn't selected"));
        a.Keyboard = null;
        var noFocus = await act(Do("type", row, "y"));
        Expect(noFocus.Contains("doesn't say what has the keyboard") && noFocus.Contains("try again, or use set") && !noFocus.Contains("use its id") && !a.Calls.Any(c => c.Contains("hi") || c == "type y" || c.Contains("return")), $"{noFocus} | {string.Join('|', a.Calls)}");
        // Without knowing what has the keyboard, Return, ctrl+x and typing are refused even when called harmless.
        foreach (var x in new[] { Do("key", text: "return", harmless: true), Do("key", text: "ctrl+return", harmless: true), Do("key", text: "ctrl+x", harmless: true), Do("key", text: "space", harmless: true), Do("type", text: "hi\n", harmless: true), Do("type", text: "hi", harmless: true) })
            Expect((await act(x)).Contains("doesn't say what has the keyboard"), $"{x}: {await act(x)}");
        Expect(!a.Calls.Any(c => c.Contains("return") || c.Contains("ctrl+x") || c.Contains("space") || c.Contains("hi")), string.Join('|', a.Calls));
        Expect(await act(Do("key", text: "escape")) == "done" && await act(Do("key", text: "ctrl+s")) == "done");
        // Controls that open immediately and populate their entries 0.4 s later still choose their entries.
        var slowSelect = new Thing("slow-colour", Node.ComboBox, "Slow colour")
        {
            Value = "Red", Can = Can.Open, IsOpen = false, OpenDelayMs = 400, Rect = new(120, 410, 150, 20),
            Options = [new("sc-blue", Node.ListItem, "Blue") { Can = Can.Select | Can.Press }],
        };
        var slowMenu = new Thing("slow-menu", Node.Button, "More") { Can = Can.Open, IsOpen = false, OpenDelayMs = 400, Rect = new(120, 440, 100, 20) };
        a.Popups["slow-menu"] = [new("sm-export", Node.MenuItem, "Export") { Can = Can.Press }];
        w.Inside = [title, secret, slowSelect, slowMenu];
        v = (await s.Read()).Text;
        int slowSelectBox = Find(v, "select \"Slow colour"), slowMenuBtn = Find(v, "menu button \"More");
        a.Calls.Clear();
        Expect(await act(Do("set", slowSelectBox, "Blue")) == "done" && a.Calls.Contains("press sc-blue"), string.Join('|', a.Calls));
        a.Calls.Clear();
        Expect(await act(Do("set", slowMenuBtn, "Export")) == "done" && a.Calls.Contains("press sm-export"), string.Join('|', a.Calls));
        // Live focus becoming a password or card field since the last look is still off limits, and so is one known from the last look.
        a.Calls.Clear();
        a.LiveFocused = () => new Node { Key = "title", Type = Node.Edit, Name = "Title", Can = Can.Write, IsPassword = true };
        Expect((await act(Do("type", field, "x"))).Contains("off limits") && (await act(Do("key", text: "ctrl+v"))).Contains("off limits") && a.Calls.Count == 0, string.Join('|', a.Calls));
        a.LiveFocused = () => new Node { Key = "title", Type = Node.Edit, Name = "Card number", Can = Can.Write };
        Expect((await act(Do("type", field, "4"))).Contains("off limits") && a.Calls.Count == 0, string.Join('|', a.Calls));
        a.LiveFocused = () => new Node { Key = "secret", Type = Node.Edit, Name = "", Can = Can.Write, IsPassword = false };
        Expect((await act(Do("type", text: "x"))).Contains("off limits") && a.Calls.Count == 0, string.Join('|', a.Calls));
        a.LiveFocused = null;
        // A password that they have copied goes nowhere.
        (a.Keyboard, a.HasCopiedSecret) = ("title", true);
        Expect((await act(Do("key", text: "ctrl+v"))).Contains("is a password"));
        await s.Close();
        Expect(await act(Do("type", text: "z")) == "it was stopped" && !a.Calls.Contains("type z"));
        // While a newer task holds the cursor and keyboard, an older task's keyless typing waits for its turn instead of failing as unknown focus; truly unknown focus is still refused when it is its turn.
        var desk = new Desk(null, async (_, _, stop) => { try { await Task.Delay(-1, stop); } catch (OperationCanceledException) { } return new(JobState.Stopped, ""); }) { IsFront = _ => true };
        var olderId = desk.Add("write in Notepad", "You", true).Id;
        var newerId = desk.Add("other task", "You", true, with: olderId).Id;
        var scene = new Scene(desk);
        var waitStand = new Stand(scene: scene, id: olderId);
        var olderSess = waitStand.Session("write in Notepad");
        Expect(!(await olderSess.Open("Notepad")).Failed);
        await desk.TakeHands(newerId);
        waitStand.App.IsInFront = false;
        var waiting = olderSess.Do([Do("type", text: "hi")]);
        await Task.Delay(120);
        Expect(!waiting.IsCompleted, "older task should wait for hands instead of failing on unknown focus");
        desk.GiveHands(newerId);
        var waited = await waiting;
        Expect(!waited.Failed && waitStand.App.Calls.Contains("type hi") && waitStand.App["title"].Value!.Contains("hi"), $"{waited.Text} | {string.Join('|', waitStand.App.Calls)}");
        // Truly unknown focus is still refused once the task has its turn.
        waitStand.App.Keyboard = null;
        await Task.Delay(200);
        waitStand.App.IsInFront = false;
        var trulyUnknown = await olderSess.Do([Do("type", text: "hi")]);
        Expect(trulyUnknown.Failed && trulyUnknown.Text.Contains("doesn't say what has the keyboard"), trulyUnknown.Text);
        await olderSess.Close();
        desk.Stop(olderId);
        desk.Stop(newerId);
    });
    [Fact] public void WhatAYesGoesByInApps() => Loop.Run(async () =>
    {
        static Thing part(string k, string file) => new($"part {k}", Node.Group, "", new Thing($"file {k}", Node.Text, file), new($"buttons {k}", Node.Group, "", new Thing($"edit {k}", Node.Button, "Edit"), new($"delete {k}", Node.Button, "Delete")));
        var a = new PretendApp(Notepad, new()) { Windows = [new("window", Node.Window, "Files", new Thing("list", Node.List, "", part("a", "a.txt"), part("b", "b.txt"))) { Rect = new(0, 0, 800, 600) }] };
        a.Pass.Begin();
        var s = new AppSurface(a, a.Pass);
        var v = (await s.Read()).Text;
        var all = Rx.Make(@"\[(\d+) button ""Delete").Matches(v).Select(m => int.Parse(m.Groups[1].Value)).ToList();
        var first = Do("click", all[0]);
        Expect(await s.Row(first) == "a.txt Edit Delete" && await s.Row(Do("click", all[1])) == "b.txt Edit Delete", await s.Row(first));
        a.Keyboard = "delete a";
        await s.Read();
        Expect(await s.Row(Do("key", text: "return")) == "a.txt Edit Delete", "what has the keyboard");
        a["file a"].Name = "c.txt";
        await s.Read();
        Expect(await s.Row(first) == "c.txt Edit Delete");
        Expect((await s.Mark()).Text.Contains("b.txt"));
        Expect((await s.About(first))?.IsOld == true);
        a["list"].Inside.Add(new("really", Node.Button, "Really delete"));
        v = (await s.Read()).Text;
        Expect((await s.About(Do("click", Find(v, "button \"Really"))))?.IsOld == false);
        // A dialog, with its buttons and a remark in a box of their own.
        a.Windows.Insert(0, new("dialog", Node.Window, "", new Thing("what", Node.Text, "Delete prod.rbxl?"), new("box", Node.Group, "", new Thing("remark", Node.Text, "This can't be undone."), new("go", Node.Button, "Go on"))) { IsDialog = true });
        a.Keyboard = "go";
        await s.Read();
        Expect(await s.Row(Do("key", text: "return")) == "Delete prod.rbxl? This can't be undone. Go on", await s.Row(Do("key", text: "return")));
        await s.Close();
    });
    [Fact] public void OnlyAppsTheyMean() => Loop.Run(async () =>
    {
        List<string> asked = [], logins = [];
        var says = false;
        // A task that begins with this app in front of them.
        (Stand, Session) begin(string? app)
        {
            var t = new Stand(app);
            return (t, t.Session("read this page and tell me what to do", (q, _) => { asked.Add(q); return Task.FromResult(says); }, (site, _, place) => { logins.Add(site + place); return Task.FromResult(true); }));
        }
        // Nothing was read yet, so it was their words that led there.
        var (t, s) = begin(null);
        Expect(!(await s.Open("Notepad")).Failed && asked.Count == 0 && t.Opened.Count == 1 && logins.Count == 0, "nobody is signed in there");
        // From one app into another that they haven't spoken of.
        Expect((await s.Open("Calculator")).Failed && asked.SequenceEqual(["May I go on to Calculator, after reading Notepad?"]) && t.Opened.Count == 1, string.Join('|', asked));
        says = true;
        Expect(!(await s.Open("Calculator")).Failed && asked.Count == 2 && t.Opened.Count == 2);
        // What comes to the front later isn't what they meant with "this".
        t.Desktop.Open.Insert(0, new(@"C:\Users\Émile\AppData\Local\slack\slack.exe", "Slack", 9));
        Expect(!s.IsAppInFront);
        await s.Close();
        // What they have in front of them needs no name.
        (t, s) = begin(@"C:\Users\Émile\AppData\Local\slack\slack.exe");
        t.Desktop.Open.Insert(0, new(Calculator, "Calculator", 9));
        Expect(s.IsAppInFront);
        Expect(!(await s.Open("", tab: "")).Failed && asked.Count == 2 && logins.SequenceEqual(["Slack"]) && t.Opened[^1].EndsWith("slack.exe"), $"{string.Join('|', asked)} {string.Join('|', logins)}");
        Expect((await s.Open(@"C:\Tools\Nothing.exe")).Text.Contains("there is no app"));
        var count = t.Opened.Count;
        foreach (var a in new[] { "Settings", "Registry Editor", "Terminal", "Command Prompt", "PowerShell 7", "Task Manager", @"C:\Users\Émile\Desktop\Notes.exe" }) Expect((await s.Open(a)).Failed && t.Opened.Count == count, a);
        Expect((await s.Open("Microsoft Edge")).Text.Contains("by their address") && t.Opened.Count == count);
        await s.Close();
        (t, s) = begin("app:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App");
        var before = s.Log.Count;
        var r = await s.Open("", tab: "");
        Expect(r.Failed && r.Text.Contains("off limits") && !(r.Text + string.Concat(s.Log.Skip(before))).Contains("Terminal") && t.Opened.Count == 0, r.Text);
        await s.Close();
        (_, s) = begin(@"C:\Program Files\Mozilla Firefox\firefox.exe");
        Expect(!s.IsAppInFront);
        await s.Close();
    });
    /// <summary>What is cut off in what the agent sees must not get lost.</summary>
    [Fact] public void LongTextsStayWhole() => Loop.Run(async () =>
    {
        var text = string.Concat(Enumerable.Repeat("a line of theirs\n", 300));
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()).WithMenus(); a["title"].Value = text; return a; } };
        var s = t.Session("add a line in Notepad");
        var v = (await s.Open("Notepad")).Text;
        Expect(v.Contains($"cut here: the first 3000 of {text.Length} characters"), v.Cut(300));
        var title = Find(v, "field \"Title");
        var r = await s.Do([Do("set", title, "one line")]);
        Expect(r.Failed && r.Text.Contains("would delete the rest") && t.App["title"].Value == text, r.Text);
        // Everything selected and typed over comes to the same.
        t.App.Chosen = text;
        foreach (var x in new[] { Do("type", text: "one", harmless: true), Do("key", text: "delete", harmless: true), Do("key", text: "ctrl+x", harmless: true), Do("key", text: "ctrl+z", harmless: true), Do("menu", text: "File > Cut", harmless: true) })
        {
            r = await s.Do([x]);
            Expect(r.Failed && r.Text.Contains("could delete the rest") && t.App.Calls.Count == 0, $"{x}: {r.Text}");
        }
        foreach (var k in new[] { "ctrl+c", "right" }) Expect(!(await s.Do([Do("key", text: k)])).Failed, k);
        t.App.Chosen = "a word";
        Expect(!(await s.Do([Do("key", text: "ctrl+x", harmless: true)])).Failed);
        t.App["title"].Value = "short";
        Expect(!(await s.Do([Do("set", title, "one line")])).Failed && t.App["title"].Value == "one line");
        await s.Close();
    });
    /// <summary>Newer programs call their menu bar a menu.</summary>
    [Fact] public void AMenuBarByAnotherName() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => new PretendApp(p, new()).WithMenus(Node.Menu) };
        var s = t.Session("make a new file in Notepad");
        await s.Open("Notepad");
        Expect((await s.Do([Do("menu")])).Text.Contains("The menus: File, Help"));
        Expect(!(await s.Do([Do("menu", text: "File > New")])).Failed && t.App.Calls[^1] == "press new");
        Expect((await s.Do([Do("menu", text: "File > Rename…")])).Text.Contains("greyed out"));
        await s.Close();
    });
    /// <summary>They have clicked or typed in between: what was in front may not be there any more.</summary>
    [Fact] public void LooksAgainAfterTheUsersHand() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => new PretendApp(p, new()).WithMenus() };
        var s = t.Session("copy the text in Notepad", (_, _) => Task.FromResult(true));
        Task<Result> menu(string way) => s.Do([Do("menu", text: way)]);
        var title = Find((await s.Open("Notepad")).Text, "field \"Title");
        Expect(!(await menu("File > New")).Failed && t.App.Calls[^1] == "press new");
        t.Front.Pressed();
        Expect((await menu("File > Export > As PDF…")).Text.Contains("the user has used the mouse or the keyboard") && t.App.Calls[^1] == "press new");
        Expect(!(await menu("File > Export > As PDF…")).Failed && t.App.Calls[^1] == "press pdf", "it has seen what is there now");
        // What names its control goes on as long as the window shows the same.
        t.Front.Pressed();
        Expect(!(await s.Do([Do("set", title, "new")])).Failed && t.App["title"].Value == "new");
        // They have opened another note, which the same field shows now.
        foreach (var x in new[] { Do("set", title, "mine"), Do("type", title, "mine"), Do("click", title) })
        {
            t.Front.Pressed();
            string note = $"Shopping {x.Kind}";
            t.App["title"].Value = note;
            var n = t.App.Calls.Count;
            var r = await s.Do([x]);
            Expect(r.Text.Contains("the user has used the mouse or the keyboard") && r.Text.Contains(note) && t.App["title"].Value == note && t.App.Calls.Count == n, r.Text);
        }
        // A shortcut is for whatever is in front, also when it names a control. Moving the mouse changes nothing.
        t.Front.Touched();
        Expect(!(await menu("File > New")).Failed);
        t.Front.Pressed();
        Expect((await s.Do([Do("key", title, "ctrl+c")])).Text.Contains("the user has used the mouse or the keyboard"));
        Expect(!(await s.Do([Do("key", title, "ctrl+c")])).Failed);
        // Pressing Allow is no reason to look again, and what they do after it is.
        var ask = Do("menu", text: "File > Delete");
        Expect((await s.AskUser("Delete it?", null, ask)).Yes == true);
        Expect(!(await menu("File > Delete")).Failed && t.App.Calls[^1] == "press delete");
        Expect((await s.AskUser("Delete it?", null, ask)).Yes == true);
        t.Front.Pressed();
        Expect((await menu("File > Delete")).Failed && t.App.Calls.Count(c => c == "press delete") == 1);
        await s.Close();
    });
    /// <summary>The user opens another note while a yes is asked for or after it. "Delete" would delete that one.</summary>
    [Fact] public void AYesIsForWhatWasOpenThen() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()); a["ok"].Name = "Delete"; return a; } };
        Action meanwhile = () => { };
        var s = t.Session("delete the old note in Notepad", (_, _) => { meanwhile(); return Task.FromResult(true); });
        void note(string x) => t.App["title"].Value = x;
        void at(bool isHere) => t.Elsewhere = isHere ? null : 1;
        // They press something in the app that was in front until then, and another one comes to the front by it.
        void goes(bool isHere) { t.Front.Pressed(); at(isHere); t.Front.Arrived(); }
        var button = Find((await s.Open("Notepad")).Text, "button \"Delete");
        Task<Result> press() => s.Do([Do("click", button)]);
        Task<Result> ask() => s.AskUser("Delete “Old”?", button);
        async Task fresh() { meanwhile = () => { }; at(true); note("Old"); await s.Look(); }
        bool isDone() => t.App.Calls.Contains("press ok");
        // After Allow, whatever it does before it tries, and tries again.
        foreach (var first in new Func<Task>[] { () => Task.CompletedTask, () => s.Look(), () => s.Do([new("scroll") { Text = "down" }]), () => s.Do([new("wait", "0.05")]) })
            foreach (var isFromElsewhere in new[] { false, true })
            {
                await fresh();
                if (isFromElsewhere) goes(false);
                Expect((await ask()).Yes == true);
                if (isFromElsewhere) goes(true); else t.Front.Pressed();
                note("Shopping");
                await first();
                for (var k = 0; k < 3; k++) Expect((await press()).Failed && !isDone());
                Expect((await press()).Text.Contains("has to agree first"));
            }
        // While the question is open. Another app can also come to the front by itself.
        void leaves() { at(false); t.Front.Arrived(); }
        foreach (var (isHere, way) in new (bool, Action)[] { (true, () => { t.Front.Pressed(); note("Shopping"); }), (true, () => { t.Front.Pressed(); note("Shopping"); leaves(); }), (true, () => { goes(false); goes(true); note("Shopping"); }),
            (false, () => { goes(true); note("Shopping"); }), (false, () => { goes(true); note("Shopping"); leaves(); }), (false, () => { goes(true); note("Shopping"); goes(false); }) })
        {
            await fresh();
            at(isHere);
            meanwhile = way;
            var r = await ask();
            Expect(r.Yes == null && r.Failed && r.Text.Contains("counts for nothing"), r.Text);
            for (var k = 0; k < 2; k++) Expect((await press()).Failed && !isDone());
        }
        // Before the question: it isn't asked.
        await fresh();
        t.Front.Pressed();
        note("Shopping");
        Expect((await ask()).Text.Contains("Not asked") && !isDone());
        await s.Close();
    });
    /// <summary>They click another note, and the app shows it a moment later than the click: what is read in between isn't what is open.</summary>
    [Fact] public void AnAppNeedsAMomentToShowWhatTheyOpened() => Loop.Run(async () =>
    {
        // Between other buttons, so that the text beside it doesn't tell.
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()); a.Windows[0].Inside = [a["title"], a["bold"], new("bar", Node.ToolBar, "", new Thing("new", Node.Button, "New"), new("delete", Node.Button, "Delete"), new("share", Node.Button, "Share"))]; return a; } };
        Action meanwhile = () => { };
        var s = t.Session("delete the old note in Notepad", (_, _) => { meanwhile(); return Task.FromResult(true); });
        // A slow app has 0.8 seconds here.
        t.Front.Redraw = 0.08;
        void note(string x) => t.App["title"].Value = x;
        void slowly(double after) { t.Front.Pressed(); async Task later() { await Task.Delay(TimeSpan.FromSeconds(after)); note("Shopping"); } later().Go(); }
        void clicks() => slowly(0.04);
        var button = Find((await s.Open("Notepad")).Text, "button \"Delete");
        Task<Result> press() => s.Do([Do("click", button)]);
        Task<Result> ask() => s.AskUser("Delete “Old”?", button);
        async Task fresh() { meanwhile = () => { }; note("Old"); await Task.Delay(820); await s.Look(); }
        // Right before the question.
        await fresh();
        clicks();
        Expect((await ask()).Text.Contains("Not asked") && (await press()).Failed);
        // Right before a look: it shows the one that is open now, so the question is about that one.
        await fresh();
        clicks();
        await s.Look();
        var r = await s.Do([new("wait", "0.02")]);
        Expect(r.Text.Contains("Nothing changed"), $"that look has read Shopping: {r.Text}");
        Expect((await ask()).Yes == true, "and a question after it is about Shopping, which the model has read");
        // A slow app: the look after the click still shows the old one, and the question sees the difference.
        await fresh();
        t.Front.Pressed();
        await s.Look();
        note("Shopping");
        Expect((await ask()).Text.Contains("Not asked"));
        // Slower still. The question only comes up once such an app has had its time, and that is what it is about then.
        await fresh();
        slowly(0.45);
        await s.Look();
        Expect((await ask()).Text.Contains("Not asked"));
        // Nothing was pressed before the look, and then something was before the question.
        await fresh();
        slowly(0.45);
        Expect((await ask()).Text.Contains("Not asked"));
        // Clicked while the question is open, and Allow right after it.
        await fresh();
        meanwhile = () => slowly(0.45);
        Expect((await ask()).Yes == null && (await press()).Failed);
        // Right after Allow.
        await fresh();
        Expect((await ask()).Yes == true);
        slowly(0.45);
        Expect((await press()).Failed);
        // While the question is open, and right after the yes.
        await fresh();
        meanwhile = clicks;
        Expect((await ask()).Yes == null && (await press()).Failed);
        await fresh();
        Expect((await ask()).Yes == true);
        clicks();
        Expect((await press()).Failed && t.App.Calls.Count == 0);
        // And without any of that one Allow is enough.
        await fresh();
        Expect((await ask()).Yes == true && !(await press()).Failed && t.App.Calls.Contains("press delete"));
        await s.Close();
    });
    /// <summary>The user closes the app in the middle. The task is told so, and can open it again.</summary>
    [Fact] public void AnAppThatWasClosedIsOpenedAnew() => Loop.Run(async () =>
    {
        var t = new Stand();
        var s = t.Session("write something in Notepad");
        Expect((await s.Open("Notepad")).Text.Contains("Delete “Layer 1”?"));
        var old = t.App;
        old.HasQuit = true;
        var r = await s.Look();
        Expect(r.Failed && r.Text.Contains("isn't open any more") && r.Text.Contains("open it again"), r.Text);
        Expect((await s.Open("Notepad")).Text.Contains("Delete “Layer 1”?") && t.App != old);
        await s.Close();
    });
    /// <summary>The model has sent two steps at once, and the app they are for is gone after the first. The second isn't for the other app that is still open, where the same number is something else.</summary>
    [Fact] public void NoStepLandsInTheAppThatIsLeft() => Loop.Run(async () =>
    {
        var asked = 0;
        List<string> calls = [];
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()) { Calls = calls }; a["ok"].Name = "Delete"; return a; } };
        var s = t.Session("write 5 in Calculator and Notepad", (_, _) => { asked++; return Task.FromResult(true); });
        await s.Open("Calculator");
        var button = Find((await s.Open("Notepad", keep: true)).Text, "button \"Delete");
        t.App.HasQuit = true;
        var press = Do("click", button);
        Expect((await s.Do([press])).Text.Contains("isn't open any more"));
        var r = await s.Do([press]);
        Expect(r.Text.Contains("NOT DONE: the window this was for has closed. Open now: window 1 (Calculator)"), r.Text);
        Expect((await s.AskUser("Delete “Old” in Notepad?", button)).Failed && asked == 0);
        Expect((await s.Look()).Failed && calls.Count == 0);
        // It says which one it means, and from then on that is the one.
        Act wait = new("wait", "0.02");
        Expect(!(await s.Look(1)).Text.Contains("NOT DONE"));
        Expect(!(await s.Do([wait], 1)).Failed && !(await s.Do([wait])).Failed);
        Expect((await s.Open("Notepad", keep: true)).Text.Contains("Delete") && !(await s.Do([wait])).Failed);
        await s.Close();
    });
    /// <summary>And one that is right counts, at once and after one Allow.</summary>
    [Fact] public void ARightYesIsEnough() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()).WithMenus(); a["ok"].Name = "Delete"; return a; } };
        var asked = 0;
        Action meanwhile = () => { };
        var s = t.Session("delete the old note in Notepad", (_, _) => { asked++; meanwhile(); return Task.FromResult(true); });
        void at(bool isHere) => t.Elsewhere = isHere ? null : 1;
        void note(string x) => t.App["title"].Value = x;
        var v = (await s.Open("Notepad")).Text;
        int button = Find(v, "button \"Delete"), title = Find(v, "field \"Title");
        int done() => t.App.Calls.Count(c => c == "press ok");
        // Allow pressed while the app is in front, while another one is, in a window where the time runs, after typing elsewhere, and after "Show it first".
        var i = 0;
        foreach (var way in new Action[] { () => { }, () => at(false), () => note("10:01"), () => { note("10:02"); at(false); for (var k = 0; k < 5; k++) t.Front.Pressed(); },
            () => { at(false); t.Front.Pressed(); t.Front.Now(() => { at(true); t.Front.Arrived(); return Task.CompletedTask; }).Go(); } })
        {
            at(true);
            meanwhile = way;
            // Some time after they last did something there: ten times as long as an app usually takes.
            t.Front.Arrived();
            await Task.Delay(220);
            await s.Look();
            Expect((await s.AskUser("Delete “Old”?", button)).Yes == true, $"{i}");
            var r = await s.Do([Do("click", button)]);
            i++;
            Expect(!r.Failed && done() == i && asked == i, $"{i} {r.Text}");
        }
        // They press something in the app after it, and it shows the same as before.
        at(true);
        meanwhile = () => { };
        await s.Look();
        Expect((await s.AskUser("Delete “Old”?", button)).Yes == true);
        t.Front.Pressed();
        Expect(!(await s.Do([Do("click", button)])).Failed && done() == 6);
        // The time runs, and they have pressed something right before the look: one more look, and no question more than there has to be.
        at(true);
        t.Front.Pressed();
        await s.Look();
        note("11:01");
        var n = asked;
        Expect((await s.AskUser("Delete “Old”?", button)).Text.Contains("Not asked") && asked == n);
        meanwhile = () => note("11:02");
        for (i = 7; i <= 8; i++)
        {
            await s.Look();
            Expect((await s.AskUser("Delete “Old”?", button)).Yes == true, $"{i}");
            note($"11:0{i}");
            Expect(!(await s.Do([Do("click", button)])).Failed && done() == i && asked == n + i - 6, $"{i}");
        }
        meanwhile = () => { };
        // The yes was asked for with the menu's name alone, and the step says it in another way: Allow itself is no reason to look again.
        Expect((await s.AskUser("Delete it?", null, Do("menu", text: "File > Delete"))).Yes == true);
        Expect(!(await s.Do([Do("menu", text: "File > Delete")])).Failed && t.App.Calls[^1] == "press delete");
        Expect((await s.AskUser("Send it?", title)).Yes == true);
        Expect(!(await s.Do([Do("key", title, "Return")])).Text.Contains("the user has used the mouse"));
        await s.Close();
    });
    /// <summary>A window in which the time runs, while the user types in another app.</summary>
    [Fact] public void TypingElsewhereHoldsUpNothing() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => new PretendApp(p, new()).WithMenus() };
        var s = t.Session("make new files in Notepad");
        await s.Open("Notepad");
        t.Elsewhere = 1;
        Task<Result> make() => s.Do([Do("menu", text: "File > New")]);
        for (var i = 0; i < 6; i++) { t.Front.Pressed(); t.App["title"].Value = $"0:0{i}"; Expect(!(await make()).Failed, $"{i}"); }
        // The click that brings them here may have opened something.
        t.Front.Pressed();
        t.Elsewhere = null;
        t.App["title"].Value = "Shopping";
        Expect((await make()).Text.Contains("the user has used the mouse or the keyboard") && !(await make()).Failed);
        await s.Close();
    });
    /// <summary>They click a note while another app is in front, and a step comes before this one is there. The click counts all the same.</summary>
    [Fact] public void AStepForgetsNoClickThatBringsThemHere() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => new PretendApp(p, new()).WithMenus() };
        var s = t.Session("make new files in Notepad");
        await s.Open("Notepad");
        void at(bool isHere) => t.Elsewhere = isHere ? null : 1;
        at(false);
        t.Front.Pressed();
        var before = t.Front.Touches;
        Expect(!(await s.Do([Do("menu", text: "File > New")])).Failed && t.Front.Touches == before);
        at(true);
        t.Front.Arrived();
        Expect(t.Front.Touches == before + 1, "the step has taken the click away");
        // They type in another app, and a step that needs the keyboard brings this one to the front. That is us, and not they.
        at(false);
        t.Front.Pressed();
        t.App.Pass.Brings();
        at(true);
        t.Front.Arrived();
        Expect(t.Front.Touches == before + 1, "that was the step");
        // Once they have pressed something there again, it is they.
        at(false);
        t.Front.Pressed();
        at(true);
        t.Front.Arrived();
        Expect(t.Front.Touches == before + 2);
        await s.Close();
    });
    /// <summary>A window with thousands of parts: what is on show is read, what has the keyboard first, and it says that this isn't all.</summary>
    [Fact] public void AHugeWindowIsReadTheWayTheySeeIt() => Loop.Run(async () =>
    {
        Thing line(int i, double y, double height = 20) => new($"line {i}", Node.Text, $"line {i}") { Rect = new(0, y, height > 0 ? 400 : 0, height) };
        var list = new Thing("list", Node.List) { Rect = new(0, 0, 400, 600) };
        var t = new Stand { Makes = p => new PretendApp(p, new()) { Keyboard = "search", Windows = { [0] = new("window", Node.Window, "Big", list, new("side", Node.Group, "", new Thing("search", Node.Edit, "Search") { Value = "", Rect = new(410, 10, 200, 20) }) { Rect = new(400, 0, 400, 600) }) { Rect = new(0, 0, 800, 600) } } } };
        var s = t.Session("look for line 510 in Notepad");
        async Task<string> read(IEnumerable<Thing> some) { list.Inside = [.. some]; return (await s.Open("Notepad")).Text; }
        bool has(string v, int i) => v.Split('\n').Any(l => l.TrimEnd().EndsWith($"line {i}"));
        var all = Enumerable.Range(100, 1000);
        var v = await read(all.Select(i => line(i, (i - 500) * 20)));
        Expect(has(v, 510) && has(v, 529) && !has(v, 499) && !has(v, 531) && v.Contains("more than can be read at once"), v.Cut(1500));
        Expect(v.IndexOf("Search") is >= 0 and var field && field < v.IndexOf("line 510"));
        // A long chat that is scrolled to its end, or grows upwards.
        foreach (var isUp in new[] { false, true })
        {
            v = await read(all.Select(i => line(i, (isUp ? 1090 - i : i - 1080) * 20)));
            Expect((isUp ? new[] { 1062, 1090 } : [1080, 1099]).All(i => has(v, i)) && !has(v, 500), $"{isUp} {v.Cut(900)}");
        }
        // Rows without a size among them: a day between two messages, or what isn't loaded yet.
        v = await read(all.Select(i => i % 7 == 0 || i is >= 500 and < 508 ? line(i, 0, 0) : line(i, (i - 510) * 20)));
        Expect(has(v, 510) && has(v, 529) && !has(v, 480) && !has(v, 545), v.Cut(900));
        // None has a size, and each is made of several pieces: the newest is there.
        Thing row(int i, int pieces, string what) => new($"row {i}", Node.Group, "", [.. Enumerable.Range(0, pieces).Select(k => new Thing($"row {i} {k}", Node.Text, $"row {i} {what} {k}") { Rect = new(0, 0, 400, 20) })]) { Rect = new(0, 0, 0, 0) };
        v = await read(all.Select(i => row(i, 3, "part")));
        Expect(v.Contains("row 1099 part 0"), v[^Math.Min(v.Length, 900)..]);
        // The first, the middle and the last are small, and all the others large.
        v = await read(all.Select(i => i is 100 or 600 or 1099 ? row(i, 3, "part") : row(i, 12, "piece")));
        Expect(v.Contains("row 1099 part 0") && v.Contains("row 1098 piece 11"), v[^Math.Min(v.Length, 900)..]);
        // Only what is in sight is loaded, somewhere in the middle.
        v = await read(all.Select(i => i is >= 700 and < 730 ? line(i, (i - 700) * 20) : new Thing($"row {i}", Node.Group) { Rect = new(0, 0, 0, 0) }));
        Expect(has(v, 700) && has(v, 729), v.Cut(900));
        await s.Close();
    });

    // MARK: Several tasks

    /// <summary>The desk and the scene, put together as the app does it, with apps that write into one list.</summary>
    private sealed class Several
    {
        public Desk Desk { get; }
        public Scene Scene { get; }
        public Dictionary<string, Func<Session, Task>> Does { get; } = [];
        public Dictionary<string, bool> Behind { get; } = [];
        public PretendApp Notepad { get; } = new(AppTests.Notepad, new());
        public List<string> Calls { get; } = [];
        public Several()
        {
            Notepad = new PretendApp(AppTests.Notepad, new()) { Calls = Calls }.WithMenus();
            Notepad["ok"].Name = "Delete";
            Scene scene = null!;
            Desk = new Desk(null, async (j, ask, stop) =>
            {
                var d = new PretendDesktop();
                d.Works = (p, pass) => { Behind[j.Goal] = d.IsBehind; if (p != AppTests.Notepad) return new PretendApp(p, pass) { Calls = Calls }; Notepad.Pass = pass; return Notepad; };
                var f = new Front(new PretendBrowser((_, _) => null), d, _ => Task.FromResult(""), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false), () => false, scene: scene, id: j.Id, stop: stop) { Redraw = 0.02 };
                Desk!.CameBack[j.Id] = () => { f.CameBack(); return Task.CompletedTask; };
                var s = new Session(true, async (t, _) => await f.Surface(t) ?? throw new Failure("only apps here"), (q, x) => ask(Asks.Approve, q, x), f, () => Desk.Gate(j.Id, stop), login: (_, _, _) => Task.FromResult(true), stop: stop) { Wish = j.Wish };
                try { await Does[j.Goal](s); await s.Close(); await scene.Ended(j.Id); return new(JobState.Done, ""); }
                catch (Exception e) { await s.Close(); return new(JobState.Stopped, e.ToString()); }
                finally { scene.Left(j.Id); }
            }) { IsFront = _ => true };
            Scene = scene = new(Desk);
        }
        public int Add(string goal, int? with = null) => Desk.Add(goal, "You", true, with: with).Id;
    }
    /// <summary>Two tasks in two apps: what goes without the keyboard goes on at the same time, and keys wait until the newer task is over. Two in one app go one after the other.</summary>
    [Fact] public void TwoAppsAndOneKeyboard() => Loop.Run(async () =>
    {
        var t = new Several();
        bool isOpen = false, isOver = false, may = false;
        t.Does["Notepad"] = async s =>
        {
            var title = Find((await s.Open("Notepad")).Text, "field \"Title");
            isOpen = true;
            while (!may) await Task.Delay(10);
            // Pressing a control directly takes nobody's keyboard.
            Expect(!(await s.Do([Do("set", title, "beside it")])).Failed);
            Expect(!(await s.Do([Do("key", text: "ctrl+b", harmless: true)])).Failed && isOver, "the newer one was done with the keyboard");
        };
        t.Does["Calculator"] = async s =>
        {
            Expect(!(await s.Open("Calculator")).Failed && !(await s.Do([Do("key", text: "ctrl+i", harmless: true)])).Failed);
            may = true;
            while (t.Notepad["title"].Value != "beside it") await Task.Delay(10);
            await Eventually("the older one waits", () => !string.IsNullOrEmpty(t.Desk.Job(1)?.Why));
            await Task.Delay(300);
            Expect(!t.Calls.Contains("key ctrl+b") && t.Desk.Job(1)?.Why == "it goes on after “Calculator”", t.Desk.Job(1)?.Why);
            Expect(!(await s.Do([Do("key", text: "ctrl+u", harmless: true)])).Failed);
            isOver = true;
        };
        var a = t.Add("Notepad");
        await Eventually("open", () => isOpen);
        var c = t.Add("Calculator");
        foreach (var i in new[] { a, c }) { var j = await t.Desk.Wait(i, 10); Expect(j?.State == JobState.Done, j?.Answer); }
        Expect(t.Calls.Where(x => x.StartsWith("key")).SequenceEqual(["key ctrl+i", "key ctrl+u", "key ctrl+b"]) && !t.Behind["Notepad"] && !t.Behind["Calculator"], string.Join('|', t.Calls));
        // The second of one breath in the same app: it waits for the first.
        List<string> log = [];
        foreach (var n in new[] { "first", "second" }) t.Does[$"{n} in Notepad"] = async s => { await s.Open("Notepad"); log.Add($"{n} begins"); await Task.Delay(200); log.Add($"{n} ends"); };
        int x = t.Add("first in Notepad"), y = t.Add("second in Notepad", x);
        foreach (var i in new[] { x, y }) Expect((await t.Desk.Wait(i, 10))?.State == JobState.Done);
        Expect(log.SequenceEqual(["first begins", "first ends", "second begins", "second ends"]), string.Join('|', log));
    });
    /// <summary>One field that shows whichever note is open. A task that has its app back works in nothing that it hasn't looked at again, and a yes from before is gone.</summary>
    [Fact] public void WhatAnotherTaskHasOpenedIsLookedAtFirst() => Loop.Run(async () =>
    {
        var t = new Several();
        string? note() => t.Notepad["title"].Value;
        async Task meanwhile() => await t.Desk.Wait(t.Add("other in Notepad"), 10);
        t.Does["other in Notepad"] = async s => { await s.Open("Notepad"); t.Notepad["title"].Value = "Shopping"; };
        t.Does["first in Notepad"] = async s =>
        {
            var v = (await s.Open("Notepad")).Text;
            int button = Find(v, "button \"Delete"), title = Find(v, "field \"Title");
            foreach (var x in new[] { Do("set", title, "mine"), Do("type", title, "mine"), Do("click", button), Do("key", text: "ctrl+b"), Do("menu", text: "File > New") })
            {
                await meanwhile();
                var n = t.Calls.Count;
                var r = await s.Do([x]);
                Expect(r.Failed && r.Text.Contains("another task of the user's") && r.Text.Contains("Shopping") && note() == "Shopping" && t.Calls.Count == n, $"{x}: {r.Text}");
            }
            // It has seen what is there now, so it goes on.
            Expect(!(await s.Do([Do("set", title, "mine")])).Failed && note() == "mine");
            // The yes was for the note that was open then. Also when it has done something else first, or only looked.
            foreach (var first in new Func<Task>[] { () => Task.CompletedTask, () => s.Do([new("scroll") { Text = "down" }]), () => s.Do([new("wait", "0.1")]), () => s.Look() })
            {
                t.Notepad["title"].Value = "mine";
                await s.Look();
                var yes = s.AskUser("Delete “mine”?", button);
                await Eventually("asked", () => t.Desk.Question != null);
                await meanwhile();
                t.Desk.Answer(t.Desk.Question!.Id, true);
                Expect((await yes).Yes == true);
                await first();
                for (var k = 0; k < 2; k++) { var r = await s.Do([Do("click", button)]); Expect(r.Text.Contains("NOT DONE") && !t.Calls.Contains("press ok"), r.Text); }
                Expect(note() == "Shopping");
            }
        };
        var j = await t.Desk.Wait(t.Add("first in Notepad"), 20);
        Expect(j?.State == JobState.Done, j?.Answer);
    });

    // MARK: Files

    private static Thing Row(string key, string file, params string[] more) => new(key, Node.DataItem, "", [new($"{key} name", Node.Text, file) { Rect = new(0, 0, 200, 20) }, .. more.Select((m, i) => new Thing($"{key} {i}", Node.Text, m) { Rect = new(200, 0, 200, 20) })]) { Rect = new(0, 0, 800, 20), IsSelected = true, TakesFocus = true };
    /// <summary>Return in a window that isn't a dialog. Windows doesn't say which button it presses, so what stands beside the field counts.</summary>
    [Fact] public void ReturnInAWindow() => Loop.Run(async () =>
    {
        static Box at(double x, double y, double w = 200, double h = 24) => new(x, y, w, h);
        var t = new Stand { Makes = p => new(p, new()) { Windows = [new("window", Node.Window, "Shop",
            new Thing("bar", Node.ToolBar, "", new Thing("trash", Node.Button, "Delete") { Rect = at(110, 60, 60) }) { Rect = at(100, 55, 800, 30) },
            new Thing("top", Node.Pane, "", new Thing("query", Node.Edit, "Search all orders") { Rect = at(110, 100) }, new("go", Node.Button, "Find") { Rect = at(320, 100, 60) }) { Rect = at(100, 95, 800, 30) },
            new Thing("fields", Node.Group, "Your order", new Thing("coupon", Node.Edit, "Coupon") { Rect = at(110, 200) }, new("more", Node.Button, "Details") { Rect = at(320, 200, 60) }, new("notes", Node.Edit, "Remarks") { Rect = at(110, 240, 400, 160) }) { Rect = at(100, 180, 800, 240) },
            new Thing("order", Node.Button, "Place order") { Rect = at(700, 500, 100) }) { Rect = new(100, 50, 800, 600) }], Keyboard = "coupon" } };
        List<string> questions = [];
        var s = t.Session("fill in what I say in Notepad", (_, d) => { questions.Add(d); return Task.FromResult(false); });
        var v = (await s.Open("Notepad")).Text;
        int id(string what) => Find(v, what);
        async Task never(Act a, string why) { var r = await s.Do([a]); Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains(why) && t.App.Calls.Count == 0, $"{a.Described}: {r.Text} {string.Join('|', t.App.Calls)}"); }
        int coupon = id("field \"Coupon"), notes = id("field \"Remarks"), query = id("field \"Search"), order = id("button \"Place order");
        foreach (var end in new[] { "\n", "\r", "\u0003", "\u0085", "\u2028", "\f" }) { await never(Do("type", coupon, "x" + end, true), "Place order"); await never(Do("type", order, end, true), "Place order"); }
        foreach (var k in new[] { "return", "ctrl+return", "shift+return" }) await never(Do("key", coupon, k, true), "Return may press \"Place order\", and that ");
        await never(Do("key", text: "return", harmless: true), "Return may press \"Place order\", and that ");
        // The user is told that nobody knows it for sure.
        foreach (var (a, words) in new[] { (Do("key", coupon, "return"), "presses “return” in Notepad, and that may press “Place order”"), (Do("type", coupon, "SAVE10\n"), "into “Coupon” in Notepad, where Return may press “Place order”") })
        {
            Expect((await s.AskUser("Use the coupon?", null, a)).Yes == false && questions[^1].Contains(words), string.Join(" / ", questions));
        }
        await never(Do("key", order, "return", true), "Place order");
        await never(Do("type", coupon, "x\ty", true), "a tab");
        await never(Do("key", coupon, "\u0003", true), "no shortcut");
        // A search is for what belongs to it, and a text of several lines keeps its new lines. Nobody is asked about these.
        var r = await s.Do([Do("type", query, "pens\n"), Do("key", query, "return"), Do("type", notes, "Dear all,\n\nhello")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["type pens", "key return", "key return", "type Dear all,", "key return", "key return", "type hello"]), $"{r.Text} {string.Join('|', t.App.Calls)}");
        // A tab that is only written is a part of the text.
        r = await s.Do([Do("set", coupon, "a\tb")]);
        Expect(!r.Failed && t.App["coupon"].Value == "a\tb" && t.App.Calls[^1] == "write coupon", r.Text);
        // The same in other languages, and for one that only says that it sends something.
        foreach (var name in new[] { "Supprimer", "Senden", "Submit" })
        {
            t.App["order"].Name = name;
            t.App.Calls.Clear();
            await Task.Delay(200);
            await s.Look();
            foreach (var a in new[] { Do("type", coupon, "x\n", true), Do("key", coupon, "return", true) }) await never(a, $"Return may press \"{name}\", and that ");
        }
        // A button that only works once something is in the field: what is typed before the Return puts it there.
        t.App["order"].IsEnabled = false;
        await Task.Delay(200);
        await never(Do("type", coupon, "x\n", true), "Return may press \"Submit\", and that ");
        r = await s.Do([Do("key", coupon, "return")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["key return"]), r.Text);
        // With nothing beside it that needs a yes, Return is only Return, whatever the toolbar has.
        t.App.Windows[0].Inside.RemoveAll(x => x.Key == "order");
        await Task.Delay(200);
        t.App.Calls.Clear();
        r = await s.Do([Do("type", coupon, "x\n")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["type x", "key return"]), $"{r.Text} {string.Join('|', t.App.Calls)}");
        // It leads into another field, and the rest wasn't for that one.
        t.App.Windows[0].Inside.Add(new("secret", Node.Edit, "Password") { IsPassword = true, Rect = at(110, 450) });
        t.App.ReturnTo = "secret";
        t.App.Calls.Clear();
        r = await s.Do([Do("type", coupon, "one\ntwo")]);
        Expect(r.Text.Contains("after line 1 of 2") && t.App.Calls.SequenceEqual(["type one", "key return"]) && string.IsNullOrEmpty(t.App["secret"].Value), $"{r.Text} {string.Join('|', t.App.Calls)}");
    });
    /// <summary>The names of these fields look like a message. What Return may press there is said every time, to the model and to the user.</summary>
    [Fact] public void TheButtonReturnMayPressIsAlwaysNamed() => Loop.Run(async () =>
    {
        List<string> said = [];
        var page = new Fake(new Dictionary<int, Control>
        {
            [1] = C("field", "Reply", message: true, submits: "Delete") with { IsGuess = true },
            [2] = C("field", "Postal code", message: true, submits: "Place order") with { IsGuess = true },
            [3] = C("field", "Coupon", submits: "Place order"),
            [4] = C("field", "Coupon", submits: "") with { IsGuess = true },
            [5] = C("field", "Email", submits: "Invite") with { IsMay = true },
            [6] = C("button", "Delete", submits: "Cancel"),
            [7] = C("button", "Delete", submits: "Cancel") with { IsInDialog = true },
            [8] = C("link", "Delete", submits: "Cancel"),
            [9] = C("link", "Delete", submits: "Cancel") with { IsInDialog = true },
            [10] = C("menuitem", "Delete", submits: "Cancel"),
            [11] = C("menu item", "Delete", submits: "Cancel") with { IsInDialog = true },
        });
        var s = new Session(false, (_, _) => throw new Failure("no"), (_, d) => { said.Add(d); return Task.FromResult(false); });
        s.Add(page);
        // Message field on a page: Return sends the message AND may press Delete.
        var r = await s.Do([new("type", "Yes\n", 1, harmless: true)]);
        Expect(r.Failed && r.Text.Contains("\"Reply\" sends or publishes something, and Return may press \"Delete\", so") && r.Text.Contains("the user has to agree first"), r.Text);
        said.Clear();
        await s.AskUser("Send it?", null, new("type", "Yes\n", 1));
        Expect(said.Single().Contains("into “Reply” in shop.example, where Return may press “Delete”"), said.Single());
        // Postal code with Place order (guess).
        r = await s.Do([new("type", "10115\n", 2, harmless: true)]);
        Expect(r.Failed && r.Text.Contains("Return may press \"Place order\""), r.Text);
        said.Clear();
        await s.AskUser("Use it?", null, new("key", "return", 2));
        Expect(said.Single().Contains("that may press “Place order”"), said.Single());
        // Known form submit button on key return is named in the question only when a field has the keyboard, not for a button, link or menu item (on a page or in a dialog).
        said.Clear();
        await s.AskUser("Order?", null, new("key", "return", 3));
        Expect(said.Single().Contains("which presses “Place order”"), said.Single());
        foreach (var id in new[] { 6, 7, 8, 9, 10, 11 })
        {
            said.Clear();
            await s.AskUser("Delete it?", null, new("key", "return", id));
            Expect(!said.Single().Contains("Cancel") && !said.Single().Contains("which presses"), $"id={id}: {said.Single()}");
        }
        // Unknown button name (empty submits with IsGuess).
        r = await s.Do([new("key", "return", 4, harmless: true)]);
        Expect(r.Failed && r.Text.Contains("Return may press a button that isn't known here"), r.Text);
        said.Clear();
        await s.AskUser("Submit?", null, new("key", "return", 4));
        Expect(said.Single().Contains("a button that isn't known"), said.Single());
        // A maybe-risky button beside a field without a form says "may press" to both model and user, stays Unsure on bare Return, and asks once text is entered.
        r = await s.Do([new("key", "return", 5)]);
        Expect(r.Failed && r.Text.Contains("Return may press \"Invite\", and that possibly sends or publishes something"), r.Text);
        r = await s.Do([new("type", "a@b.example\n", 5, harmless: true)]);
        Expect(r.Failed && r.Text.Contains("Return may press \"Invite\", and that sends or publishes something, so the user has to agree first"), r.Text);
        said.Clear();
        await s.AskUser("Invite Ada?", null, new("type", "a@b.example\n", 5));
        Expect(said.Single().Contains("into “Email” in shop.example, where Return may press “Invite”"), said.Single());
        said.Clear();
        await s.AskUser("Invite Ada?", null, new("key", "return", 5));
        Expect(said.Single().Contains("and that may press “Invite”"), said.Single());
    });
    /// <summary>A button that stays down is pressed by setting it, and every step is only for what was judged.</summary>
    [Fact] public void SettingAndChangingInAnApp() => Loop.Run(async () =>
    {
        static Box at(double y) => new(110, y, 200, 24);
        static Thing stays(string key, string name, double y) => new(key, Node.Button, name) { Can = Can.Press | Can.Toggle, IsOn = false, Rect = at(y) };
        PretendApp shop(string p) => new(p, new()) { Windows = [new("window", Node.Window, "Shop", stays("sub", "Subscribe", 100), stays("bold", "Bold", 140), new("query", Node.Edit, "Search") { Rect = at(180) }, new("go", Node.Button, "Find") { Rect = at(220) }) { Rect = new(100, 50, 800, 600) }], Keyboard = "query" };
        var t = new Stand { Makes = shop };
        var s = t.Session("fill in what I say in Notepad", (_, _) => Task.FromResult(true));
        var v = (await s.Open("Notepad")).Text;
        int sub = Find(v, "button \"Subscribe"), bold = Find(v, "button \"Bold");
        foreach (var text in new[] { "on", "off", "yes" }) { var no = await s.Do([Do("set", sub, text, true)]); Expect(no.Failed && no.Text.Contains("\"Subscribe\" spends money") && t.App.Calls.Count == 0, no.Text); }
        var r = await s.Do([Do("set", bold, "on"), Do("set", bold, "on")]);
        Expect(!r.Failed && t.App["bold"].IsOn == true && t.App.Calls.SequenceEqual(["press bold"]), r.Text);
        Expect((await s.AskUser("Subscribe?", sub)).Yes == true && !(await s.Do([Do("click", sub)])).Failed && t.App["sub"].IsOn == true);
        // What it says when it is pressed is what was judged.
        await s.Close();
        var its = shop(Notepad);
        its.Pass.Begin();
        its.Pass.Hands(true);
        its["sub"].Name = "Newest first";
        var app = new AppSurface(its, its.Pass);
        v = (await app.Read()).Text;
        int find = Find(v, "button \"Find"), query = Find(v, "field \"Search");
        async Task<string?> after(Act a, Action what) { its.Calls.Clear(); await app.About(a); what(); await Task.Delay(200); return await app.Do(a); }
        Expect(await after(Do("click", find), () => its["go"].Name = "Delete") is { } name && name.Contains("what it says changed") && its.Calls.Count == 0, string.Join('|', its.Calls));
        its["go"].Name = "Find";
        await Task.Delay(200);
        foreach (var a in new[] { Do("key", query, "return"), Do("type", query, "x\n"), Do("key", text: "return") })
        {
            Expect(await after(a, () => its["go"].Name = "Delete") is { } changed && changed.Contains("what Return would press here changed") && its.Calls.Count == 0, $"{a.Described}: {string.Join('|', its.Calls)}");
            its["go"].Name = "Find";
            await Task.Delay(200);
        }
        Expect(await after(Do("key", query, "return"), () => { }) is null && its.Calls.SequenceEqual(["key return"]), string.Join('|', its.Calls));
    });
    /// <summary>In Notepad the empty panes around the text say that they have the keyboard, too.</summary>
    [Fact] public void TypesWhereTheKeyboardIs() => Loop.Run(async () =>
    {
        static Thing island(string key, params Thing[] inside) => new(key + "s", Node.Pane, "", new Thing(key, Node.Pane, "", inside) { Claims = true });
        PretendApp notes(string p) => new(p, new()) { Windows = [new("window", Node.Window, "Untitled - Notepad", new Thing("text", Node.Document, "Text editor") { Value = "", Can = Can.Write | Can.Scroll, TakesFocus = true, Rect = new(110, 150, 700, 400) }, island("tabs", new Thing("tab", Node.Tab, "Untitled")), island("tools", new Thing("bold", Node.Button, "Bold")))], Keyboard = "text" };
        var t = new Stand { Makes = notes };
        var s = t.Session("write hello into Notepad");
        await s.Open("Notepad");
        var r = await s.Do([Do("type", text: "hello there\nand on"), Do("key", text: "ctrl+s"), Do("key", text: "return"), Do("key", text: "backspace")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["type hello there", "key return", "type and on", "key ctrl+s", "key return", "key backspace"]), $"{r.Text} {string.Join('|', t.App.Calls)}");
        // It goes on to something else, and what was judged doesn't have it any more.
        await s.Close();
        var its = notes(Notepad);
        its.Pass.Begin();
        its.Pass.Hands(true);
        var app = new AppSurface(its, its.Pass);
        await app.Read();
        foreach (var a in new[] { Do("key", text: "return"), Do("type", text: "x"), Do("key", text: "delete") })
        {
            its.Keyboard = "text";
            await Task.Delay(200);
            await app.About(a);
            its.Keyboard = "bold";
            await Task.Delay(200);
            Expect(await app.Do(a) is { } no && no.Contains("something else has got the keyboard") && its.Calls.Count == 0, string.Join('|', its.Calls));
        }
    });
    /// <summary>The model sees a big window made smaller. Where it points to in there is one place for the rules, for the question and for the click.</summary>
    [Fact] public void APlaceInAPictureIsThePlaceInTheWindow() => Loop.Run(async () =>
    {
        foreach (var (width, height, scale) in new[] { (2560.0, 1400.0, 0.5), (1920, 1080, 1280 / 1920.0), (1200, 800, 1) })
        {
            List<string> asked = [];
            const double left = 100, top = 50;
            Box at(double x, double y) => new(left + x * width - 40, top + y * height - 12, 80, 24);
            var t = new Stand { Makes = p =>
            {
                var a = new PretendApp(p, new()) { Context = [new("copy", Node.MenuItem, "Copy")], Picture = new([1], (int)width, (int)height) };
                a.Windows.Clear();
                // What lies at the same numbers, taken for the window's own, is something else.
                a.Windows.Add(new("window", Node.Window, "Drawing", new Thing("delete", Node.Button, "Delete") { Rect = at(0.8, 0.8) }, new("next", Node.Button, "Next") { Rect = at(0.4, 0.4) }, new("bare", Node.Button) { Rect = at(0.6, 0.2) },
                    new("bin", Node.ListItem, "Recycle Bin") { Rect = at(0.9, 0.5) }) { Rect = new(left, top, width, height) });
                return a;
            } };
            var s = t.Session("tidy up in Notepad", (_, d) => { asked.Add(d); return Task.FromResult(true); });
            await s.Open("Notepad");
            var text = (await s.Look()).Text;
            Act on(string kind, double x, double y, string? to = null) => new Act(kind, to, harmless: true) { X = (int)(x * width * scale), Y = (int)(y * height * scale) };
            bool near(string call, string kind, double x, double y) => Rx.Make(@"^(\w+) (-?[\d.]+),(-?[\d.]+)$").Match(call) is { Success: true } m && m.Groups[1].Value == kind && Math.Abs(double.Parse(m.Groups[2].Value) - left - x * width) < 3 && Math.Abs(double.Parse(m.Groups[3].Value) - top - y * height) < 3;
            string last() => t.App.Calls.LastOrDefault() ?? "";
            var spot = Rx.Make(@"no label, at (\d+),(\d+)").Match((await s.Open("Notepad")).Text + text);
            Expect(spot.Success && Math.Abs(int.Parse(spot.Groups[1].Value) - 0.6 * width * scale) < 2 && Math.Abs(int.Parse(spot.Groups[2].Value) - 0.2 * height * scale) < 2, $"{spot.Value} {width}");
            var r = await s.Do([on("click", 0.4, 0.4)]);
            Expect(!r.Failed && near(last(), "click", 0.4, 0.4), $"{width}: {r.Text} {last()}");
            r = await s.Do([on("right_click", 0.4, 0.4, "Copy")]);
            Expect(!r.Failed && t.App.Calls[^1] == "press copy" && near(t.App.Calls[^2], "right", 0.4, 0.4), $"{width}: {r.Text} {string.Join('|', t.App.Calls)}");
            var before = t.App.Calls.Count;
            var delete = on("click", 0.8, 0.8);
            r = await s.Do([delete]);
            Expect(r.Failed && r.Text.Contains("deletes something") && r.Text.Contains(delete.Described) && t.App.Calls.Count == before, $"{width}: {r.Text}");
            Expect((await s.AskUser("Delete it?", null, delete)).Yes == true && asked[^1].Contains("“Delete”"), string.Join('|', asked));
            r = await s.Do([delete]);
            Expect(!r.Failed && near(last(), "click", 0.8, 0.8), $"{width}: {r.Text} {last()}");
            var drag = on("drag", 0.6, 0.2) with { ToX = 0.9 * width * scale, ToY = 0.5 * height * scale };
            before = t.App.Calls.Count;
            Expect((await s.Do([drag])).Text.Contains("NOT DONE") && t.App.Calls.Count == before);
            Expect((await s.AskUser("Throw it away?", null, drag)).Yes == true && asked[^1].Contains("Recycle Bin"), string.Join('|', asked));
            r = await s.Do([drag]);
            Expect(!r.Failed && near(last(), "drag", 0.9, 0.5), $"{width}: {r.Text} {last()}");
            // The user makes the window smaller, and the picture is of the old one.
            before = t.App.Calls.Count;
            t.App.Windows[0].Rect = new(left, top, width - 300, height);
            r = await s.Do([on("click", 0.4, 0.4)]);
            Expect(r.Failed && r.Text.Contains("another size") && t.App.Calls.Count == before, $"{width}: {r.Text}");
        }
        // Neither wider than this nor bigger than the model takes.
        foreach (var (w, h) in new[] { (3840, 2160), (1000, 3000), (1280, 1280), (700, 500) }) { var k = Picture.ScaleOf(w, h); Expect(w * k < 1281 && h * k < 1569 && w * k * h * k < 1_151_000 && (k == 1 || w * h > 1_150_000), $"{w} {h} {k}"); }
    });
    /// <summary>Where a drag ends, and what is opened in File Explorer.</summary>
    [Fact] public void WhatIsUnderneath() => Loop.Run(async () =>
    {
        AppSurface surface(string path) => new(new PretendApp(path, new()) { Windows = [new("window", Node.Window, "Downloads", Row("row", "Setup.exe", "12 MB"), new("bin", Node.ListItem, "Recycle Bin") { Rect = new(700, 500, 50, 50) }) { Rect = new(0, 0, 800, 600) }] }, new());
        var e = surface(Explorer);
        var row = Find((await e.Read()).Text, "row");
        var on = await e.Under(new("drag") { X = 10, Y = 10, ToX = 725, ToY = 525 });
        Expect(on is { IsDrop: true } o && o.Text.Contains("Recycle Bin") && Rules.Drop(o.Text) == Verdict.Ask(Kind.Delete), $"{on}");
        var what = await e.Under(Do("double_click", row));
        Expect(what is { IsDrop: false } w && w.Text.Contains("Setup.exe") && Rules.Start(w.Text) == Verdict.Ask(Kind.Install), $"{what}");
        Expect(await e.Under(Do("click", row)) == null);
        Expect(await surface(Notepad).Under(Do("double_click", row)) == null);
    });
    /// <summary>A picture named "Delete" in a row, and a field with something over it.</summary>
    [Fact] public void AClickGoesWhereItWasMeant() => Loop.Run(async () =>
    {
        var t = new Stand { Makes = p => { var a = new PretendApp(p, new()); a.Windows[0].Inside = [a["title"], a["bold"], new("row", Node.DataItem, "", new Thing("bin", Node.Image, "Delete") { Rect = new(480, 200, 20, 20) }) { Rect = new(100, 200, 400, 20) }]; return a; } };
        var s = t.Session("tidy up in Notepad");
        var v = (await s.Open("Notepad")).Text;
        t.App.Lies = (_, _) => "bin";
        var title = Find(v, "field \"Title");
        var r = await s.Do([new("click") { X = 385, Y = 155, Harmless = true }]);
        Expect(r.Text.Contains("deletes something"), r.Text);
        // What lies in the field's place is something else.
        foreach (var x in new[] { Do("double_click", title, harmless: true), Do("right_click", title, harmless: true), new Act("drag", id: title) { ToX = 5, ToY = 5, Harmless = true } })
        {
            r = await s.Do([x]);
            Expect(r.Failed && r.Text.Contains($"something lies over [{title}]") && t.App.Calls.Count == 0, $"{x.Kind}: {r.Text}");
        }
        t.App.Lies = (_, _) => "title";
        r = await s.Do([Do("double_click", title, harmless: true)]);
        Expect(!r.Text.Contains("something lies over") && t.App.Calls.SequenceEqual(["double 220,100"]), $"{r.Text} {string.Join('|', t.App.Calls)}");
        await s.Close();
    });
    /// <summary>The question and the step have to mean the same, or the yes counts for nothing and they are asked again and again.</summary>
    [Fact] public void AYesOpensAnInstaller() => Loop.Run(async () =>
    {
        var asked = 0;
        var t = new Stand(Explorer) { Makes = p => new(p, new()) { Windows = [new("window", Node.Window, "Downloads", Row("row", "Setup.exe")) { Rect = new(0, 0, 800, 600) }], Keyboard = "row" } };
        var s = t.Session("open this", (_, _) => { asked++; return Task.FromResult(true); });
        var row = Find((await s.Open("", tab: "")).Text, "row");
        var open = Do("key", text: "return");
        var r = await s.Do([Do("double_click", row)]);
        Expect(r.Failed && t.App.Calls.Count == 0, r.Text);
        r = await s.Do([open]);
        Expect(r.Text.Contains("the user has to agree first") && t.App.Calls.Count == 0, r.Text);
        Expect((await s.AskUser("Open Setup.exe?", null, open)).Yes == true && asked == 1);
        r = await s.Do([open]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["key return"]), r.Text);
        await s.Close();
    });
    /// <summary>A file goes into the Recycle Bin in two ways that aren't a click or a shortcut.</summary>
    [Fact] public void WhatElseAYesCanBeFor() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var t = new Stand(Explorer) { Makes = p => new(p, new()) { Windows = [new("window", Node.Window, "Downloads", Row("row", "report.txt"), new("bin", Node.ListItem, "Recycle Bin") { Rect = new(700, 500, 50, 50) }) { Rect = new(0, 0, 800, 600) }], Keyboard = "row", Context = [new("open", Node.MenuItem, "Open"), new("remove", Node.MenuItem, "Delete")] } };
        var s = t.Session("put the report in the recycle bin", (_, d) => { asked.Add(d); return Task.FromResult(true); });
        var row = Find((await s.Open("", tab: "")).Text, "row");
        JsonObject drag = O("do", "drag", "id", row, "to_x", 725, "to_y", 525), pick = O("do", "right_click", "id", row, "text", "Delete");
        foreach (var (d, say) in new[] { (drag, "onto “Recycle Bin”"), (pick, "picks “Delete” in the menu of") })
        {
            var r = await s.Do([Agent.From(d)]);
            Expect(r.Text.Contains("exactly this in action") && t.App.Calls.Count == 0, r.Text);
            var a = Agent.Planned(O("question", "Delete report.txt?", "action", d))!;
            Expect((await s.AskUser("Delete report.txt?", null, a)).Yes == true);
            Expect(asked[^1].Contains(say) && asked[^1].Contains("report.txt"), asked[^1]);
        }
        var done = await s.Do([Agent.From(pick)]);
        Expect(!done.Failed && t.App.Calls[^1] == "press remove", $"{done.Text} {string.Join('|', t.App.Calls)}");
        // The yes was for the bin, and by now something else is there.
        Expect((await s.AskUser("Delete report.txt?", null, Agent.From(drag))).Yes == true);
        t.App["bin"].Name = "Projects";
        done = await s.Do([Agent.From(drag)]);
        Expect(done.Text.Contains("NOT DONE") && !t.App.Calls.Any(c => c.StartsWith("drag")), $"{done.Text} {string.Join('|', t.App.Calls)}");
        t.App["bin"].Name = "Recycle Bin";
        await Task.Delay(200);
        Expect((await s.AskUser("Delete report.txt?", null, Agent.From(drag))).Yes == true);
        done = await s.Do([Agent.From(drag)]);
        Expect(!done.Failed && t.App.Calls[^1] == "drag 725,525", done.Text);
        Expect(Agent.Planned(O("key", "return"))?.Kind == "key" && Agent.Planned(O("menu", "File > Delete", "action", drag))?.Kind == "menu" && Agent.Planned(O("id", 3)) == null && Agent.Planned(O("key", "", "action", new { })) == null);
        await s.Close();
    });
    [Fact] public void OnlyWhatMayBeUsedIsListed() => Loop.Run(async () =>
    {
        var d = new PretendDesktop("app:Microsoft.WindowsNotepad_8wekyb3d8bbwe!App", @"C:\Program Files\Mozilla Firefox\firefox.exe", @"C:\Program Files\1Password\1Password.exe", @"C:\Windows\System32\cmd.exe", @"C:\Program Files\PayPal\PayPal.exe", @"C:\Program Files\KeePassXC\KeePassXC.exe");
        var f = new Front(new PretendBrowser((_, _) => null), d, _ => Task.FromResult(""), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false));
        var r = (await f.App("list", "", "which apps are open")).Text;
        Expect(r == "Open apps, the front one first: Notepad, Firefox.", r);
    });
    /// <summary>"do it in Notepad": no question. Mail once in a task, unless they have asked for it.</summary>
    [Fact] public void OnlyMailTheyHaventNamed() => Loop.Run(async () =>
    {
        List<Asks> asked = [];
        Session.Login login(string wish)
        {
            var s = new Stand().Session(wish);
            return Front.Login(new(), s.IsMeant, (k, _, _) => { asked.Add(k); return Task.FromResult(true); });
        }
        var one = login("make a note of it");
        Expect(await one("Notepad", "to write", "") && asked.Count == 0);
        for (var k = 0; k < 2; k++) Expect(await one("Outlook", "to read", "") && asked.SequenceEqual([Asks.AppOnce]));
        Expect(await login("find my newest email")("Outlook", "to read", "") && asked.Count == 1);
    });
    /// <summary>An app behind another window doesn't report what has its keyboard until it comes to the front. Judging keyless input brings it forward first (when allowed), and Press also catches focus that appears afterwards.</summary>
    [Fact] public void BehindAppJudgesRealFocus() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var t = new Stand
        {
            Makes = p => new(p, new())
            {
                Windows =
                [
                    new("window", Node.Window, "Untitled",
                        new Thing("title", Node.Edit, "Title") { Value = "old", Rect = new(120, 90, 200, 20) },
                        new Thing("secret", Node.Edit, "Password") { IsPassword = true, Rect = new(120, 130, 200, 20) },
                        new Thing("ask", Node.Window, "",
                            new Thing("asks", Node.Text, "Delete “Layer 1”?") { Rect = new(300, 90, 200, 20) },
                            new Thing("ok", Node.Button, "Delete") { Rect = new(500, 180, 60, 20) }) { IsDialog = true, Rect = new(300, 80, 300, 150) }) { Rect = new(100, 50, 800, 600) },
                ],
                Keyboard = "ok",
            },
        };
        var s = t.Session("work in Notepad", (_, d) => { asked.Add(d); return Task.FromResult(true); });
        Expect(!(await s.Open("Notepad")).Failed);
        // App behind, "Delete" focused: key return with and without harmless must ask, and press nothing.
        t.App.IsInFront = false;
        t.App.Keyboard = "ok";
        var r = await s.Do([Do("key", text: "return")]);
        Expect(r.Failed && r.Text.Contains("the user has to agree first") && t.App.Calls.Count == 0, r.Text);
        t.App.IsInFront = false;
        r = await s.Do([Do("key", text: "return", harmless: true)]);
        Expect(r.Failed && r.Text.Contains("the user has to agree first") && t.App.Calls.Count == 0, r.Text);
        // App behind, ordinary field focused: type goes through once.
        t.App.IsInFront = false;
        t.App.Keyboard = "title";
        r = await s.Do([Do("type", text: "hello")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["type hello"]) && t.App["title"].Value == "oldhello", $"{r.Text} {string.Join('|', t.App.Calls)}");
        // App behind, fails to come forward: refused without typing, and no loop.
        t.App.Calls.Clear();
        t.App.IsInFront = false;
        t.App.CanComeForward = false;
        var beforeCalls = t.App.ComeForwardCalls;
        r = await s.Do([Do("type", text: "nope")]);
        Expect(r.Failed && r.Text.Contains("come to the front") && t.App.Calls.Count == 0 && t.App.ComeForwardCalls - beforeCalls <= 2, $"{r.Text} calls={t.App.ComeForwardCalls - beforeCalls}");
        t.App.Keyboard = "ok";
        beforeCalls = t.App.ComeForwardCalls;
        r = await s.Do([Do("key", text: "return", harmless: true)]);
        Expect(r.Failed && r.Text.Contains("come to the front") && t.App.Calls.Count == 0 && t.App.ComeForwardCalls - beforeCalls <= 2, $"{r.Text} calls={t.App.ComeForwardCalls - beforeCalls}");
        t.App.CanComeForward = true;
        // Whole-window shortcuts and moves still work when the app is behind (both with focus and without).
        foreach (var kb in new[] { "title", null })
        {
            t.App.Keyboard = kb;
            foreach (var key in new[] { "ctrl+s", "escape", "tab", "down" })
            {
                t.App.Calls.Clear();
                t.App.IsInFront = false;
                r = await s.Do([Do("key", text: key)]);
                Expect(!r.Failed && t.App.Calls.SequenceEqual([$"key {key}"]), $"kb={kb} key={key}: {r.Text}");
            }
        }
        // Second line of defence: nothing focused when judged, then "Delete" gets focus before Press.
        t.App.IsInFront = true;
        t.App.Keyboard = null;
        t.App.LiveFocused = () => t.App["ok"].Of("ok");
        t.App.Calls.Clear();
        r = await s.Do([Do("key", text: "return", harmless: true)]);
        Expect(r.Failed && r.Text.Contains("something else has got the keyboard") && t.App.Calls.Count == 0, r.Text);
        r = await s.Do([Do("type", text: "hi")]);
        Expect(r.Failed && r.Text.Contains("something else has got the keyboard") && t.App.Calls.Count == 0, r.Text);
        foreach (var key in new[] { "escape", "tab", "down", "ctrl+s" })
        {
            t.App.Calls.Clear();
            r = await s.Do([Do("key", text: key)]);
            Expect(!r.Failed && t.App.Calls.SequenceEqual([$"key {key}"]), $"live {key}: {r.Text}");
        }
        t.App.LiveFocused = null;
        // In AskUser while the app is behind, the question is about the control that really has the keyboard, and the yes covers it.
        t.App.Calls.Clear();
        t.App.IsInFront = false;
        t.App.Keyboard = "ok";
        Expect((await s.AskUser("Delete Layer 1?", null, Do("key", text: "return"))).Yes == true);
        r = await s.Do([Do("key", text: "return")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["key return"]), r.Text);
        // Same for a field whose Return submits a button: AskUser names that button.
        t.App.Windows[0].Inside.RemoveAll(x => x.Key == "ask");
        t.App.Windows[0].Inside.Add(new("send", Node.Button, "Send") { Rect = new(120, 160, 60, 20) });
        await s.Look();
        t.App.Calls.Clear();
        t.App.IsInFront = false;
        t.App.Keyboard = "title";
        asked.Clear();
        Expect((await s.AskUser("Send it?", null, Do("key", text: "return"))).Yes == true);
        Expect(asked.Count == 1 && asked[0].Contains("“Send”"), string.Join('|', asked));
        r = await s.Do([Do("key", text: "return")]);
        Expect(!r.Failed && t.App.Calls.SequenceEqual(["key return"]), r.Text);
        // App behind, password field focused: type is refused as off limits, nothing typed.
        t.App.Calls.Clear();
        t.App.IsInFront = false;
        t.App.Keyboard = "secret";
        r = await s.Do([Do("type", text: "hunter2")]);
        Expect(r.Failed && r.Text.Contains("off limits") && s.Refused && t.App.Calls.Count == 0, r.Text);
        await s.Close();
    });
    /// <summary>When another task has the hands, a behind app waits before coming forward to judge keyless input, then judges by the real focus.</summary>
    [Fact] public void BehindAppWaitsForHandsBeforeJudging() => Loop.Run(async () =>
    {
        var t = new Several();
        t.Notepad.Windows[0].Inside.RemoveAll(x => x.Key == "ask");
        t.Notepad.Windows[0].Inside.Add(new("cancel", Node.Button, "Cancel") { Rect = new(420, 180, 60, 20) });
        t.Notepad.Windows[0].Inside.Add(new("ok", Node.Button, "Delete") { Rect = new(500, 180, 60, 20) });
        bool isOpen = false, may1 = false, calc1Done = false, sawBehind1 = false, may2 = false, calc2Done = false, sawBehind2 = false;
        Result? deleteResult = null, typeResult = null;
        t.Does["Notepad"] = async s =>
        {
            Expect(!(await s.Open("Notepad")).Failed);
            isOpen = true;
            while (!may1) await Task.Delay(10);
            t.Notepad.IsInFront = false;
            t.Notepad.Keyboard = "ok";
            await s.Look();
            deleteResult = await s.Do([Do("key", text: "return", harmless: true)]);
            Expect(calc1Done, "waited for first Calculator before judging return");
            while (!may2) await Task.Delay(10);
            t.Notepad.IsInFront = false;
            t.Notepad.Keyboard = "title";
            await s.Look();
            typeResult = await s.Do([Do("type", text: "after")]);
            Expect(calc2Done, "waited for second Calculator before typing");
        };
        t.Does["Calculator"] = async s =>
        {
            Expect(!(await s.Open("Calculator")).Failed && !(await s.Do([Do("key", text: "ctrl+i", harmless: true)])).Failed);
            may1 = true;
            await Eventually("Notepad waits for return", () => !string.IsNullOrEmpty(t.Desk.Job(1)?.Why));
            await Task.Delay(200);
            sawBehind1 = !t.Notepad.IsInFront;
            Expect(!t.Calls.Contains("key return") && !t.Notepad.IsInFront, "didn't steal focus while Calculator held hands");
            Expect(!(await s.Do([Do("key", text: "ctrl+u", harmless: true)])).Failed);
            calc1Done = true;
        };
        t.Does["Calculator 2"] = async s =>
        {
            Expect(!(await s.Open("Calculator")).Failed && !(await s.Do([Do("key", text: "ctrl+b", harmless: true)])).Failed);
            may2 = true;
            await Eventually("Notepad waits for type", () => !string.IsNullOrEmpty(t.Desk.Job(1)?.Why));
            await Task.Delay(200);
            sawBehind2 = !t.Notepad.IsInFront;
            Expect(!t.Calls.Contains("type after") && !t.Notepad.IsInFront, "didn't steal focus while Calculator 2 held hands");
            Expect(!(await s.Do([Do("key", text: "ctrl+u", harmless: true)])).Failed);
            calc2Done = true;
        };
        var a = t.Add("Notepad");
        await Eventually("open", () => isOpen);
        var c1 = t.Add("Calculator");
        Expect((await t.Desk.Wait(c1, 10))?.State == JobState.Done);
        await Eventually("delete judged", () => deleteResult != null);
        var c2 = t.Add("Calculator 2");
        foreach (var i in new[] { c2, a }) { var j = await t.Desk.Wait(i, 10); Expect(j?.State == JobState.Done, j?.Answer); }
        Expect(sawBehind1 && sawBehind2, "Notepad stayed behind while both Calculator tasks worked");
        Expect(deleteResult is { Failed: true } && deleteResult.Text.Contains("the user has to agree first") && !t.Calls.Contains("key return"), deleteResult?.Text);
        Expect(typeResult is { Failed: false } && t.Calls.Count(x => x == "type after") == 1 && t.Notepad["title"].Value == "oldafter", $"{typeResult?.Text} {string.Join('|', t.Calls)}");
    });
}
