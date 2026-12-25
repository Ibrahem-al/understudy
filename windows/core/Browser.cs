namespace Understudy;

/// <summary>A tab of the user's browser: its window, and the number Windows gives the tab for as long as it is there.</summary>
public readonly record struct TabId(long Window, string Id);
/// <summary>One of the user's tabs. What is in here stays on this PC, unless <see cref="Front"/> lets a part of it out.</summary>
/// <param name="Address">Empty for a tab that isn't on show in its window: a browser only says of that one where it is.</param>
/// <param name="IsShown">On show in its window. The windows come as they lie on the screen, so the first of these is the one in front of the user.</param>
/// <param name="IsPrivate">In a private window, as far as that window tells.</param>
public sealed record OpenTab(TabId Tab, string Address, string Title, bool IsShown, bool IsPrivate = false);

/// <summary>Reaches tabs in the user's own browsers. The real one works through what they offer to screen readers; tests have one that only pretends.</summary>
public interface IBrowser
{
    /// <summary>Opens a page in a new window of the browser that the user has chosen for the web, never in a private one. It may lie behind everything else until <see cref="Show"/>.</summary>
    Task<TabId> Open(Uri url, bool isBehind);
    /// <summary>All of them, the front window first.</summary>
    Task<List<OpenTab>> Tabs();
    /// <summary>What this tab is now. Null when it is gone.</summary>
    Task<OpenTab?> At(TabId tab);
    /// <summary>Another page in the same tab. False when the browser doesn't let us from here: some of it needs the task's turn at the keyboard.</summary>
    Task<bool> Go(Uri url, TabId tab, Pass pass);
    Task<bool> Back(TabId tab, Pass pass);
    /// <summary>Makes it the one on show in its window, and leaves that window where it lies.</summary>
    Task<bool> Turn(TabId tab);
    /// <summary>Puts it before the user, and looks whether it came.</summary>
    Task<bool> Show(TabId tab);
    /// <summary>Asks for each to be closed, as its own button does.</summary>
    Task Close(IReadOnlyList<OpenTab> tabs);
    /// <summary>The page of this tab. It reads nothing of the browser itself but what a page asks with a dialog of its own.</summary>
    IReach Page(TabId tab, Pass pass);
    Task<bool> IsLoading(TabId tab);
    bool IsInFront { get; }
    bool IsSeen(long window);
    /// <summary>The name of the browser that will be used, such as "Microsoft Edge".</summary>
    string Name { get; }
    /// <summary>Firefox shows screen readers what has changed more slowly than Edge and Chrome.</summary>
    bool IsSlow(TabId tab) => Name.Contains("Firefox", StringComparison.OrdinalIgnoreCase);
}

/// <summary>What our own eyes see on a page before it is let in: yes or no to a few questions, and nothing else of it.</summary>
public static class PageLook
{
    private const string signIn = @"^(log ?[io]n|sign ?in|anmelden|einloggen|se connecter|connexion|s.identifier|iniciar sesi[oó]n|acceder|entrar|accedi|aanmelden|inloggen|logga in|log ind|logg inn|zaloguj( si[eę])?|войти|giri[sş]( yap)?|تسجيل الدخول|登录|登入|ログイン|로그인)$",
        signOut = @"^(log ?(out|off)|sign ?(out|off)|abmelden|ausloggen|se d[eé]connecter|d[eé]connexion|cerrar sesi[oó]n|salir|sair|esci|uitloggen|afmelden|logga ut|log ud|logg ut|wyloguj( si[eę])?|выйти|[cç]ıkı[sş]( yap)?|تسجيل الخروج|退出(登录)?|登出|ログアウト|로그아웃)(?!\w)",
        account = @"\b(account|user|profile) (menu|switcher|navigation)|user navigation|google account|signed in as|^(my|your) (courses|files|drive|documents|projects|dashboard|library|workspace|feed)$|^(notifications|inbox|dashboard|(account|user|profile|workspace) (settings|preferences))$|^welcome back\b",
        human = @"^(just a moment|attention required|verify(ing)? (that )?you are (a )?human|are you a (robot|human)|(robot|human) (check|verification)|security (check|verification))",
        name = @"\b(user ?name|login|loginfmt|identifier|e-?mail)\b|^(e-?mail|username|benutzername|nom d.utilisateur|usuario|utente|gebruikersnaam)",
        code = @"otp|passcode|verification.?code|one.?time.?code|\bmfa|totp|(security|verification|6-digit|one-time) code|^code$|bestätigungscode|code de vérification|código de verificación";
    public static PageKind Kind(Uri u, string title, Node page)
    {
        int letters = 0, passwords = 0;
        bool isNew = false, hasName = false, canLeave = false, canSignIn = false, hasMenu = false, wantsCode = false, isCaptcha = false;
        var reading = new Reading(true);
        foreach (var n in page.All().Take(8000))
        {
            var words = $"{n.Id} {n.Name}";
            if (n.Children.Count == 0) letters += n.Name.Length;
            var isBig = n.Rect.Width > 8 && n.Rect.Height > 8;
            if (n.IsPassword && isBig) { passwords++; isNew |= Rx.Has(words, @"\b(new|create|choose|repeat|confirm|neues|nouveau|nueva)\b"); }
            else if (reading.Role(n) == "field" && isBig) { hasName |= Rx.Has(words, name) && !Rx.Has(words, "newsletter|subscribe"); wantsCode |= Rx.Has(words, code); }
            else if (n.Type is Node.Link or Node.Button or Node.MenuItem or Node.SplitButton)
            {
                var t = reading.Label(n);
                if (t.Length is 0 or > 100) continue;
                if (!hasMenu && Rx.Has(t, account)) hasMenu = true;
                if (t.Length > 40) continue;
                if (Rx.Has(t, signOut)) canLeave = true; else if (isBig && Rx.Has(t, signIn)) canSignIn = true;
            }
            if (n.Rect is { Width: > 200, Height: > 200 } && Rx.Has(n.Name, "recaptcha challenge|hcaptcha.{0,40}challenge|captcha challenge|widget containing a cloudflare security challenge")) isCaptcha = true;
        }
        var isShort = letters < 2500;
        var kind = SignedOut.Kind(u, passwords == 1 && !isNew, hasName, isShort, canLeave, canSignIn, hasMenu, wantsCode);
        var check = isShort && (Rx.Has(title, human) || Links.PlainPath(u).StartsWith("/sorry/") && Rx.Has(Links.Host(u), @"(^|\.)google\.")) || isCaptcha;
        // Where they sign in, that is a part of it.
        return kind != PageKind.SignIn && check ? PageKind.Check : kind;
    }
}

/// <summary>A tab in the user's own browser, in front of them, for a task of their own. They are signed in there, so it starts closed: nothing of a page is read or done before <see cref="Accept"/>
/// has let that site in, and a page that leads to another site closes it again.
///
/// Every look at a page brings its address along, from the same moment, so nothing is ever taken from another page than the one that was let in.</summary>
public sealed class BrowserSurface : ISurface, IBefore
{
    private readonly IBrowser browser;
    private readonly IReach page;
    /// <summary>Where the pages of the user's other tasks are known, and whose this one is.</summary>
    private readonly Scene? scene;
    private readonly int task;
    private readonly Reading reading = new(true);
    private HashSet<string>? marked = [];
    /// <summary>Waits while the user is using the mouse or the keyboard.</summary>
    private readonly Func<Task> free;
    /// <summary>It was open before, so it isn't ours to send anywhere else.</summary>
    public bool IsTheirs { get; }
    public TabId Tab { get; private set; }
    private string address;
    private string title = "";
    private bool isOver, isGone;
    private int shown;
    private string current = "";
    private double looked = double.NegativeInfinity;
    /// <summary>The site that may be read, and whether the user has agreed to their login there. Otherwise nobody was signed in when it was let in.
    /// <c>Messages</c>: also where the site has their mail or messages.</summary>
    public string? Site { get; private set; }
    public bool IsAllowed { get; private set; }
    public bool Messages { get; private set; }
    /// <summary>What was judged last: the step is for this and for nothing else that may be there by the time it is done.</summary>
    private (Act Step, Control? Control, string? Row)? judged;
    private HashSet<string> tabs = [];
    public Pass Pass { get; }

    private BrowserSurface(IBrowser b, TabId tab, string address, bool isTheirs, Scene? scene, int task, Pass pass, Func<Task> free)
    {
        (browser, Tab, this.address, IsTheirs, this.scene, this.task, Pass, this.free) = (b, tab, address, isTheirs, scene, task, pass, free);
        page = new Moving(this);
        scene?.Add(this, task);
    }
    /// <summary><paramref name="isBehind"/>: something else is before the user, so it doesn't come to the front yet.</summary>
    public static async Task<BrowserSurface> Open(Uri url, IBrowser b, bool isBehind = false, Scene? scene = null, int task = 0, Pass? pass = null, Func<Task>? free = null)
    {
        var tab = await b.Open(url, isBehind);
        var s = new BrowserSurface(b, tab, url.AbsoluteUri, false, scene, task, pass ?? Begun(), free ?? (() => Task.CompletedTask));
        if (!isBehind) await s.ComeForward();
        return s;
    }
    /// <summary>A tab that is open already.</summary>
    public static BrowserSurface Of(OpenTab t, IBrowser b, Scene? scene = null, int task = 0, Pass? pass = null, Func<Task>? free = null) => new(b, t.Tab, t.Address, true, scene, task, pass ?? Begun(), free ?? (() => Task.CompletedTask));
    private static Pass Begun() { var p = new Pass(); p.Begin(); return p; }
    /// <summary>Goes along when a link has opened a tab of its own.</summary>
    private sealed class Moving(BrowserSurface s) : IReach
    {
        private IReach On => s.browser.Page(s.Tab, s.Pass);
        public Task<List<Node>> Look() => On.Look();
        public Task<Node?> Focused() => On.Focused();
        public Task<bool> Press(Node n) => On.Press(n);
        public Task<bool> Select(Node n) => On.Select(n);
        public Task<bool> Open(Node n, bool o) => On.Open(n, o);
        public Task<bool> Write(Node n, string t) => On.Write(n, t);
        public Task<bool> Focus(Node n) => On.Focus(n);
        public Task<bool> Raise(Node n) => On.Raise(n);
        public Task<bool> Scroll(Node? n, bool up, bool end) => On.Scroll(n, up, end);
        public Task<bool> BringIntoView(Node n) => On.BringIntoView(n);
        public Task<bool> IsSeen(Node n) => On.IsSeen(n);
        public Task<int> Selected() => On.Selected();
        public bool HasCopiedSecret => On.HasCopiedSecret;
        public Task Click(double x, double y, int count, bool right) => On.Click(x, y, count, right);
        public Task Drag(double x, double y, double tx, double ty, bool right, double seconds) => On.Drag(x, y, tx, ty, right, seconds);
        public Task Wheel(double x, double y, bool up) => On.Wheel(x, y, up);
        public Task Key(string key, double hold) => On.Key(key, hold);
        public Task Type(string text) => On.Type(text);
    }

    /// <summary>Only one task at a time works in a tab.</summary>
    public string Key => $"tab {Tab.Window} {Tab.Id}";
    public bool IsLive => !isOver && !isGone;
    /// <summary>Another task has worked in this tab. What this one saw there may be gone, also what has the keyboard.</summary>
    private bool wasLent;
    public void Lend() => wasLent = true;
    /// <summary>The user is signing in, or proves that they are human. They may look something up in another tab of that window meanwhile, so nothing is turned back there.</summary>
    public bool IsTheirTurn { get; set; }

    /// <summary>Never the name of a place that is off limits: this is shown and said out loud.</summary>
    public Task<string> Place() => Task.FromResult(Links.Parse(address) is { } u && IsOpen(u) ? Links.Host(u) : "your browser");
    public Task<string?> Link() => Task.FromResult(Links.Parse(address) is { } u && IsLetIn(u) ? address : null);
    private static bool IsOpen(Uri u) => u.Scheme == "https" && Links.Host(u) != "" && Rules.Site(u, true, true) == null;
    /// <summary>Whether this page may be read. A site that was let in still asks before its messages.</summary>
    public bool IsLetIn(Uri u) => Site != null && Logins.Site(u) == Site && IsOpen(u) && (Messages || !Meant.HoldsMessages(u));

    // MARK: Which tab

    public const string Gone = "the user has closed the tab";
    /// <summary>The address our tab is at, or null when it is gone. When the user has another tab of that window before them, ours comes back on show there first: a browser says nothing about the others.</summary>
    public async Task<Uri?> Here()
    {
        if (isOver) throw new Stopped();
        if (isGone) return null;
        for (var k = 0; k < 3; k++)
        {
            if (await browser.At(Tab) is not { } now) { isGone = true; return null; }
            if (now.IsShown) return Take(now);
            if (IsTheirTurn) return Links.Parse(address);
            await free();
            if (isOver) throw new Stopped();
            await browser.Turn(Tab);
            for (var i = 0; i < 20 && await browser.At(Tab) is { IsShown: false }; i++) await Task.Delay(40);
        }
        throw new Failure("the page’s tab doesn’t come up in its window");
    }
    private Uri? Take(OpenTab t)
    {
        (address, title) = (t.Address, t.Title);
        return Links.Parse(address) ?? new Uri("about:blank");
    }
    /// <summary>The page with all that is on it, only from where it may be read. Null while that isn't so, or while nothing has come yet.</summary>
    private async Task<Node?> Look()
    {
        if (await Here() is not { } u) throw new Failure(Gone);
        if (!IsLetIn(u)) return null;
        var all = await page.Look();
        // The page says itself where it is. It can have gone on by itself in this very moment, to what the user hasn't let in.
        if (all.FirstOrDefault(n => !n.IsDialog) is not { } root || Links.Parse(root.Value) is not { } at || !IsLetIn(at)) return null;
        address = at.AbsoluteUri;
        if (root.Key != current) { (current, judged) = (root.Key, null); shown++; }
        reading.Take([root, .. all.Where(n => n.IsDialog)]);
        looked = Awake.Now;
        return root;
    }
    private Node? Root => reading.Roots.FirstOrDefault();
    /// <summary>What the page asks with a dialog of its own, and waits for.</summary>
    private Node? Asked => reading.Roots.Skip(1).FirstOrDefault();
    private async Task<Node?> Current() => Awake.Now - looked < 0.15 && Root != null ? Root : await Look();

    // MARK: Before it is let in

    private PageKind kind = PageKind.Unclear;
    /// <summary>What kind of page this is. Nothing else of it comes out.</summary>
    public async Task<PageKind> Kind()
    {
        if (await Here() is not { } u || !IsOpen(u)) return PageKind.SignedIn;
        if (IsTheirTurn && await browser.At(Tab) is { IsShown: false }) return kind;
        var all = await page.Look();
        if (all.FirstOrDefault(n => !n.IsDialog) is not { } root || Links.Parse(root.Value) is not { } at || Links.Host(at) != Links.Host(u)) return PageKind.Unclear;
        return kind = PageLook.Kind(at, title, root);
    }
    /// <summary>From here on pages of this site are read. <paramref name="allowed"/>: the user has agreed to their login there.</summary>
    public void Accept(string site, bool allowed, bool messages = false) => (IsAllowed, Messages, Site) = (allowed || IsAllowed && site == Site, messages || Messages && site == Site, site);

    // MARK: Reading and acting

    public async Task<View> Read()
    {
        var page = await Look();
        if (page == null) return new View(["(the page is still loading)"], []);
        wasLent = false;
        var v = reading.Page(page, page.Rect);
        v.Lines.Insert(0, $"Page in the user's own browser, in front of them ({address})");
        if (Asked is { } q) { v.Lines.Add("-- the page asks something, and waits for an answer --"); var d = reading.App([q], []); v.Lines.AddRange(d.Lines.Skip(1)); v.Items.AddRange(d.Items); }
        return v;
    }
    /// <summary>Where this page leads to on other sites. Only for the rules: a click on one of these tells nobody more than opening it does.</summary>
    public async Task<List<string>> Leads() => await Current() is not { } p || Links.Parse(address) is not { } here ? [] : [.. p.All().Select(n => n.Url).OfType<string>().Where(a => a.Length < 2000 && Links.Parse(a) is { Scheme: "https" } u && Links.Host(u) != Links.Host(here)).Distinct().Take(600)];
    public async Task<int> Loads() { await Current(); return shown; }

    public async Task Settle()
    {
        double began = Awake.Now, end = began + 8, soft = began + 1.2;
        string? last = null;
        for (var isFirst = true; Awake.Now < end; isFirst = false)
        {
            // It may be there already, so it looks first and waits then.
            if (!isFirst) await Task.Delay(50);
            await Follow();
            if (await Here() is not { } u) return;
            if (await browser.IsLoading(Tab) && Awake.Now < began + 6) { last = null; continue; }
            if (!IsLetIn(u)) { if (Links.Host(u) != "" || Awake.Now > soft) return; continue; }
            if (await Look() is not { } p) continue;
            if (Asked != null) return;
            var now = $"{p.All().Count()} {reading.Page(p, p.Rect).Text}";
            if (now == last || Awake.Now > soft && last != null) return;
            last = now;
        }
    }
    /// <summary>A step that opens a tab of its own: the page goes on there, so the task does too. A browser doesn't say who has opened a tab. So it has to come right after the step, and either lead where the
    /// link leads or come while the user has pressed nothing themselves. Every other one is theirs.</summary>
    private async Task Follow()
    {
        if (tabs.Count == 0) return;
        if (Awake.Now - stepped > 10) { tabs = []; return; }
        if ((await browser.Tabs()).FirstOrDefault(t => t.Tab.Window == Tab.Window && t.IsShown) is not { } now || now.Tab == Tab || tabs.Contains(now.Tab.Id)) return;
        var isOurs = Pass.Pressed < stepped - 1;
        if (!isOurs && leads != null)
        {
            var at = Links.Parse(now.Address);
            if ((at == null || Links.Host(at) == "") && Awake.Now - stepped < 3) return; // it takes a moment to say where it goes
            isOurs = at != null && Links.Host(at) != "" && Logins.Site(at) == Logins.Site(leads);
        }
        if (!isOurs) { tabs.Add(now.Tab.Id); return; }
        (Tab, tabs, current) = (now.Tab, [], "");
        Take(now);
    }
    /// <summary>When the last step was done, and where the link leads that it pressed.</summary>
    private double stepped = double.NegativeInfinity;
    private Uri? leads;
    /// <summary>Whether this address is a search of which we know what its results look like.</summary>
    internal static bool IsSearch(string address) => Links.Parse(address) is { } u && (Links.Host(u) == "duckduckgo.com" && Rx.Is(u.Query, "[?&]q=[^&]") || IsVideoSearch(u));
    private static bool IsVideoSearch(Uri u) => Links.Host(u) == "www.youtube.com" && Links.PlainPath(u) == "/results" && Rx.Is(u.Query, "[?&]search_query=[^&]");
    /// <summary>The search and document whose results were waited for already. Some have none of the usual kind, such as one for pictures.</summary>
    private (string, string)? waitedFor;
    /// <summary>A search has its frame at once and its results a moment later. Without them nobody could go on.</summary>
    internal async Task WaitForResults()
    {
        bool isThere() => Links.Parse(address) is { } here && Root?.All().Any(n => Links.Parse(n.Url) is { } u && (IsVideoSearch(here) ? Links.PlainPath(u) == "/watch" : Links.Host(u) != "" && Logins.Site(u) != Logins.Site(here))) == true;
        if (!IsSearch(address)) { waitedFor = null; return; }
        if (await Look() == null || waitedFor == (address, current)) return;
        for (var end = Awake.Now + 2; Awake.Now < end && !isThere() && Asked == null; await Look()) await Task.Delay(50);
        waitedFor = (address, current);
    }
    /// <summary>Where a goto leads that is the same as opening a page: to another site, or away from a tab of theirs, which stays on its page.</summary>
    internal Uri? Leaves(Act a) => a.Kind == "goto" && a.Text is { } t && !t.Equals("back", StringComparison.OrdinalIgnoreCase) && Site != null && Session.TargetOf(t) is Target.Page { At: var u } && Links.Host(u) != "" && (IsTheirs || Logins.Site(u) != Site) ? u : null;
    /// <summary>Whether there is something on it to play or pause.</summary>
    internal bool HasPlayer => Root?.All().Any(n => n.Type == Node.Button && Rx.Has(reading.Label(n), @"^(play|pause)\b")) == true;
    /// <summary>Whether the page is only a frame so far, and its text is still to come: many build themselves after they have loaded.</summary>
    public async Task<bool> IsFilling(int letters) => letters < 200 && Asked == null && (await browser.IsLoading(Tab) || letters < 40);

    public async Task<Control?> About(Act a)
    {
        await Current();
        var c = Judged(a);
        judged = (a, c, judged is { } j && j.Step == a ? j.Row : null);
        return c;
    }
    private Control? Judged(Act a)
    {
        if (Asked is { } q && reading.Target(a) is { } n && Reading.DialogOf(n) == q)
        {
            // One button alone only closes it. Of several the one that says no is as harmless. In its field Return is a yes.
            var isYes = reading.Role(n) != "button" && (a.Kind == "key" && Keys.Read(a.Text ?? "").Key == "return" || a.Kind == "type" && Rules.IsLines(a.Text));
            if (reading.Role(n) == "field" && a.Kind is "type" or "set" && !isYes) return new Control("field", reading.Label(n), secret: n.IsPassword, isInDialog: true);
            if (reading.Role(n) != "button" && !isYes || q.All().Count(x => x.Type == Node.Button) < 2 || Rx.Has(reading.Label(n), "^(cancel|no|stay|close|abbrechen|nein|bleiben|annuler|non|rester|cancelar|quedarse|annulla|annuleren|nee|avbryt|anuluj|отмена|取消|キャンセル|취소)$")) return null;
            return new Control("dialog", Reading.TextOf(q, 1500), isInDialog: true);
        }
        return reading.About(a, "", marked);
    }
    public async Task<string> Row(Act a)
    {
        await Current();
        var r = reading.Row(a);
        if (judged is { } j && j.Step == a) judged = j with { Row = r };
        return r;
    }
    public async Task<View> Mark()
    {
        var v = await Read();
        marked = reading.Marked();
        if (Root is { } p) v.Lines.AddRange(reading.Page(p, p.Rect, true).Lines);
        return v;
    }
    public async Task<string?> Find(string text)
    {
        if (await Look() is not { } p || Asked != null) return null;
        var (n, lines) = reading.Find(p, p.Rect, text);
        return n == 0 ? $"\"{text}\" is nowhere in what the page has loaded, also not out of view." : $"\"{text}\" is there {n} {(n == 1 ? "time" : "times")}:\n{string.Join('\n', lines)}";
    }

    /// <summary>What may be pressed on a page: keys that move, write or send there. Everything else with Ctrl or Alt is the browser's own.</summary>
    private static bool IsForThePage(Keys k) => k.IsKnown && (k.Mods.IsSubsetOf(["shift"]) && (k.Key.Length == 1 || k.Key is "return" or "tab" or "space" or "escape" or "esc" or "delete" or "left" or "right" or "up" or "down" or "home" or "end" or "pageup" or "pagedown")
        || k.Mods.Contains("ctrl") && k.Mods.IsSubsetOf(["ctrl", "shift"]) && k.Key is "a" or "c" or "x" or "v" or "z" or "return" or "left" or "right" or "up" or "down" or "home" or "end" or "delete" && !(k.Mods.Contains("shift") && k.Key is "a" or "c" or "x" or "delete"));

    public async Task<string?> Do(Act a)
    {
        if (await Here() is not { } u) return Gone;
        if (!IsLetIn(u)) return "another page has come up in the tab, which the user hasn't let you see yet, so nothing was done. Look first";
        if (a.Kind == "goto")
        {
            if (a.Text?.ToLowerInvariant() == "back") return await browser.Back(Tab, Pass) ? null : "there is no page before this one, or the browser isn't in front, or something of the browser's own lies over the page, which the user has to close";
            if (Links.Parse(a.Text) is not { Scheme: "https" } to) return "goto needs a full https address, or back";
            if (Rules.Site(to, true, true) is { } off) return off;
            if (Logins.Site(to) != Site) return "use open for another site";
            return await Go(to) ? null : IsTheirs ? "this tab was open before, so it stays on its page; use open" : "the tab didn't go there; use open";
        }
        if (wasLent) return "another task of the user's has worked in this tab since you last looked, so nothing was done. Look first";
        var page0 = current;
        if (await Look() is not { } root) return "the page is just loading. Look again in a moment";
        if (page0 != current && (a.Id != null || a.X != null)) return "the page was loaded anew just now, so nothing was done";
        if (a.Kind == "scroll") return await Scroll(a);
        if (Asked is { } q && !(reading.Target(a) is { } t && t.IsIn(q))) return "the page waits for an answer first: click one of the buttons of its question";
        var n = reading.Target(a);
        if (a.Id is { } i && n == null) return $"[{i}] is no longer on the page";
        if (n is { IsEnabled: false }) return $"[{a.Id}] is disabled";
        // The step was judged by what was there then.
        if (judged is { } j && j.Step with { Guarded = false } == a with { Guarded = false })
        {
            var now = Judged(a);
            if (now?.Name != j.Control?.Name || now?.Role != j.Control?.Role) return "what it says changed, so nothing was pressed. Look again";
            if (Rules.IsReturn(a) && now?.Submits != j.Control?.Submits) return "what Return would press here changed, so nothing was typed. Look again";
            if (a.Guarded && j.Row != null && reading.Row(a) != j.Row) return "what stands around it changed, so nothing was pressed. Look again, and ask again if it is still the right one";
        }
        else if (a.Kind is not "find" and not "wait") return "this step has not been looked at. Try it once more";
        judged = null;
        if (Pass.IsOver) return "it was stopped";
        tabs = [.. (await browser.Tabs()).Where(x => x.Tab.Window == Tab.Window).Select(x => x.Tab.Id)];
        (stepped, leads) = (Awake.Now, n?.Url is { } link ? Links.Parse(link) : null);
        var role = n == null ? "" : reading.Role(n) ?? "";
        switch (a.Kind)
        {
            case "click" or "double_click":
                if (n == null) return a.X != null ? "nothing is at that point" : "click needs an id";
                if (a.Kind == "click" && role is "select") return $"use set with [{a.Id}] and one of its options";
                if (a.Kind == "click" && Asked is { } question && n.IsIn(question)) return await Answer(question, n, a.Id ?? 0);
                if (a.Kind == "click" && (role == "field" ? await page.Focus(n) : await page.Press(n) || role is "option" or "tab" && await page.Select(n))) return null;
                // Only where one sees it, because whatever lies there gets a real click.
                if (!await page.IsSeen(n)) return $"[{a.Id}] is covered by something else, or out of sight. Scroll to it, or close what lies over it";
                await page.Click(n.Rect.MidX, n.Rect.MidY, a.Kind == "click" ? 1 : 2, false);
                return null;
            case "set": return n == null || a.Text == null ? "set needs an id and text" : await Set(n, role, a.Text, a.Id ?? 0, a.Harmless);
            case "type" or "key": return a.Text == null ? $"{a.Kind} needs text" : await Press(a, n, role);
            default: return $"unknown action \"{a.Kind}\" on a page";
        }
    }
    /// <summary>Presses a button in a question of the page. A question that has only just come up takes no presses yet, so that nobody hits a button by accident, and it doesn't say so. When it is still there, it is pressed once more.</summary>
    private async Task<string?> Answer(Node question, Node button, int i)
    {
        var (words, says) = (Reading.TextOf(question, 1500), reading.Label(button));
        for (var k = 0; k < 2; k++)
        {
            if (!await page.Press(button)) return $"[{i}] can't be pressed";
            for (var end = Awake.Now + 0.8; Awake.Now < end; await Task.Delay(40))
                if (await Look() == null || Asked is not { } q || q.Key != question.Key || Reading.TextOf(q, 1500) != words || reading.Same(button) is not { } now || reading.Label(now) != says) return null;
        }
        return "the question is still there. Look again";
    }
    private async Task<string?> Scroll(Act a)
    {
        var n = a.Id is { } i ? reading.Of(i) : null;
        bool isUp = Rx.Has(a.Text, "up"), toEnd = Rx.Has(a.Text, "end|bottom");
        const string stuck = "it can't be scrolled any further, or not at all";
        if (!toEnd) return await Move(n, isUp, false) ? null : stuck;
        // To the very end, also of a list that loads more whenever it gets there. Such a list can go on for ever, so not for longer than this.
        double limit = Awake.Now + 20, still = Awake.Now;
        var count = 0;
        var hasMoved = false;
        for (var here = current; Awake.Now - still < 2;)
        {
            hasMoved |= await Move(n, false, true);
            await Task.Delay(150);
            if (isOver || Pass.IsOver) return "it was stopped before the end";
            if (await Look() is not { } p || current != here) return "the page changed meanwhile, so this may not be the end. Look";
            var now = p.All().Count();
            if (now > count) (count, still) = (now, Awake.Now);
            if (Awake.Now > limit) return "it loads more and more, so this is not the end. What has come so far can be searched with find; scroll to the end again to go on";
        }
        return hasMoved || Root is not { } r || Part(n, r) is var (all, view) && !all.Any(x => x.Rect.Bottom > view.Bottom + 1) ? null : stuck;
    }
    /// <summary>What lies in the part that is to be scrolled, and where that shows: in the nearest one around this that holds more than it shows, and otherwise on the page.</summary>
    internal static (List<Node> All, Box View) Part(Node? n, Node page)
    {
        static List<Node> of(Node x) => [.. x.All().Where(l => l.Children.Count == 0 && !l.Rect.IsEmpty)];
        // A sign can reach a little out of its button.
        const double little = 24;
        for (var (p, k) = (n, 0); p != null && p.Key != page.Key && k < 12; (p, k) = (p.Parent, k + 1))
            if (p.Rect.Height > 2 * little && of(p) is var own && own.Any(l => l.Rect.Bottom > p.Rect.Bottom + little || l.Rect.Y < p.Rect.Y - little)) return (own, p.Rect);
        // What sticks out of a list on the page moves with that list, and the page is meant.
        static bool isInList(Node l, Node page) { for (var p = l.Parent; p != null && p.Key != page.Key; p = p.Parent) if (p.Rect.Height > 2 * little && (l.Rect.Bottom > p.Rect.Bottom + little || l.Rect.Y < p.Rect.Y - little)) return true; return false; }
        var all = of(page);
        var some = all.Where(l => !isInList(l, page)).ToList();
        return (some.Any(l => l.Rect.Bottom > page.Rect.Bottom + 1 || l.Rect.Y < page.Rect.Y - 1) ? some : all, page.Rect);
    }
    /// <summary>Scrolls, and looks whether anything has moved. Not every browser does it when it is asked to, and Firefox can't be asked. All of them bring a thing into view, so then it is one that lies about a page further on.</summary>
    private async Task<bool> Move(Node? n, bool isUp, bool toEnd)
    {
        if (await Look() is not { } root) return false;
        var was = root.All().Where(x => !x.Rect.IsEmpty).GroupBy(x => x.Key).ToDictionary(g => g.Key, g => g.First().Rect.Y);
        async Task<bool> moved(double limit)
        {
            for (var end = Awake.Now + limit; ; await Task.Delay(40))
            {
                if (await Look() is not { } now || now.All().Any(x => was.TryGetValue(x.Key, out var y) && !x.Rect.IsEmpty && Math.Abs(x.Rect.Y - y) > 1)) return true;
                if (Awake.Now > end) return false;
            }
        }
        if (await page.Scroll(n, isUp, toEnd) && await moved(0.4)) return true;
        if (Root is not { } r) return false;
        if (n != null) n = reading.Same(n);
        var (all, view) = Part(n, r);
        var most = view.Height * 0.8;
        var to = isUp ? all.Where(l => l.Rect.Y < view.Y - 1).ToList() is var up && toEnd ? up.MinBy(l => l.Rect.Y) : up.Where(l => l.Rect.Y >= view.Y - most).MinBy(l => l.Rect.Y) ?? up.MaxBy(l => l.Rect.Y)
            : all.Where(l => l.Rect.Bottom > view.Bottom + 1).ToList() is var down && toEnd ? down.MaxBy(l => l.Rect.Bottom) : down.Where(l => l.Rect.Bottom <= view.Bottom + most).MaxBy(l => l.Rect.Bottom) ?? down.MinBy(l => l.Rect.Bottom);
        for (var x = to; x != null && x != r; x = x.Parent) if (await page.BringIntoView(x)) return await moved(0.6);
        return false;
    }
    private static readonly HashSet<string> yes = Words.Set("on true yes 1 checked");
    private async Task<string?> Set(Node n, string role, string text, int i, bool isHarmless)
    {
        var patience = browser.IsSlow(Tab) ? 6 : 2;
        if (role is "checkbox" or "radio" or "switch" || n.IsOn != null && role is not ("field" or "select" or "slider"))
        {
            bool on = yes.Contains(text.ToLowerInvariant()), was = n.IsOn ?? n.IsSelected;
            if (was == on) return null;
            if (role == "radio" && !on) return $"[{i}] is only turned off by choosing another one";
            if (!await page.Press(n) && !await page.Select(n)) return $"[{i}] can't be changed; click it";
            // Pressed a second time it would be as before, so a slow browser gets the time it takes.
            double? goneAt = null;
            for (var end = Awake.Now + patience; Awake.Now < end; await Task.Delay(40))
            {
                await Look();
                if (reading.Same(n) is not { } now) { if (goneAt is { } first && Awake.Now - first >= 0.1) return null; goneAt ??= Awake.Now; continue; }
                goneAt = null;
                if ((now.IsOn ?? now.IsSelected) == on) return null;
            }
            if (goneAt != null) { await Task.Delay(100); await Look(); if (reading.Same(n) == null) return null; }
            return $"[{i}] did not change";
        }
        if (role == "select")
        {
            List<Node> options() => [.. reading.Roots.SelectMany(r => r.All()).Where(x => x.Type == Node.ListItem && (x.IsIn(n) || x.Can.HasFlag(Can.Select)))];
            string bare(Node x) => reading.Label(x).ToLowerInvariant();
            // It doesn't always close when it is asked to.
            async Task<bool> isShut()
            {
                bool? isOpen() => reading.Same(n)?.IsOpen;
                for (var k = 0; k < 6; k++) { await Look(); if (isOpen() != true) return true; await Task.Delay(40); }
                await page.Key("escape", 0.03);
                for (var k = 0; k < 10; k++) { await Look(); if (isOpen() != true) return true; await Task.Delay(40); }
                return false;
            }
            var want = text.Trim().ToLowerInvariant();
            var isOpened = false;
            if (options().All(o => bare(o) != want)) { isOpened = await page.Open(n, true) || await page.Press(n); for (var k = 0; k < 15 && options().All(o => bare(o) != want); k++) { await Task.Delay(40); await Look(); } }
            // Only by its whole name: "Del" was judged as "Del", and not as "Delete everything".
            var m = options().FirstOrDefault(o => bare(o) == want);
            var isDone = m != null && (await page.Select(m) || await page.Press(m));
            if (isOpened) await page.Open(n, false);
            // Firefox shows the list in a window that nobody can read. Closed, the letters that are typed choose in it, and they choose the first one that begins with them.
            if (m == null && want != "" && options().Count == 0 && await isShut())
            {
                if (!isHarmless) return $"NOT DONE: this browser doesn't say what [{i}] offers, so the first option that begins with \"{text.Cut(80)}\" would be chosen, whatever it is. If a wrong one can easily be undone, repeat the action with \"harmless\": true";
                if (!await page.Focus(n) || await Astray(n, i) is not null) return $"[{i}] can't be set";
                var typed = Rx.Replace(text, @"\s+", " ", false).Trim();
                await page.Type(typed);
                for (var k = 0; k < 12; k++) { await Look(); if (reading.Same(n) is not { } now || Same(now.Value, text)) return null; await Task.Delay(40); }
                return $"its options can't be read. After typing \"{typed.Cut(80)}\" [{i}] shows \"{(reading.Same(n)?.Value ?? "").Cut(200)}\"";
            }
            return m == null ? $"no option \"{text}\". Give the whole name of one. Options: {string.Join(", ", options().Select(reading.Label).Take(80))}" : isDone ? null : $"\"{text}\" can't be chosen in [{i}]";
        }
        if (role != "field") return $"[{i}] is not a field; click it instead";
        var stood = n.Value ?? "";
        if (!await page.Write(n, text))
        {
            // Some editors take only keys.
            if (n.Value is { Length: > 300 }) return $"[{i}] can't be set as a whole; click where the change belongs and use type";
            if (!await page.Focus(n) || await Astray(n, i) is not null) return $"[{i}] can't be set; click it and use type";
            await page.Key("ctrl+a", 0.03);
            if (await Astray(n, i) is { } no) return no;
            if (text == "") await page.Key("delete", 0.03);
            // In many editors Enter alone sends what is written, and nobody was asked about that.
            foreach (var (l, part) in text.ReplaceLineEndings("\n").Split('\n').Index())
            {
                if (l > 0 && await Astray(n, i) is { } gone) return gone;
                if (l > 0) await page.Key("shift+return", 0.03);
                if (part != "") await page.Type(part);
            }
        }
        // A slow browser still says for a while what was there before.
        for (var began = Awake.Now; ; await Task.Delay(40))
        {
            await Look();
            if (reading.Same(n) is not { } now || Same(now.Value, text)) return null;
            if (Awake.Now - began > (Same(now.Value, stood) ? patience : 0.35)) break;
        }
        return $"[{i}] now shows \"{(reading.Same(n)?.Value ?? "").Cut(200)}\"";
    }
    private static bool Same(string? a, string b) { static string p(string? s) => Rx.Replace((s ?? "").Replace('\u00A0', ' '), @"\s+", " ", false).Trim(); return p(a) == p(b); }
    /// <summary>Why keys must not be sent now, or null.</summary>
    private async Task<string?> Astray(Node? e, int? i, string? key = null)
    {
        var f = await page.Focused();
        for (var k = 0; k < 10 && e != null && f?.Key != e.Key && !(f != null && Within(f, e)); k++) { await Task.Delay(25); f = await page.Focused(); }
        if (f == null) return "nothing on the page has the keyboard, so nothing was typed. Click the field first";
        if ((f.IsPassword || reading.About(new Act("type", "x"), "", null) is { Card: true }) && !(key != null && Keys.OnlyMoves(key))) return "NOT DONE: a field for a password or for card details has the keyboard, and those are off limits";
        return e == null || f.Key == e.Key || Within(f, e) && reading.Role(e) == "field" ? null : $"[{i}] can't be typed into, so nothing was typed. Click the field and use its id";
    }
    private bool Within(Node f, Node e) => reading.Same(f)?.IsIn(e) == true;
    private async Task<string?> Press(Act a, Node? n, string role)
    {
        var text = a.Text!;
        var k = Keys.Read(text);
        if (a.Kind == "key" && !IsForThePage(k)) return $"NOT DONE: {text.Cut(40)} is for the browser and not for the page. Use tabs, open, goto or a button on the page";
        if ((a.Kind == "key" && k.Key == "v" && k.Mods.Contains("ctrl")) && page.HasCopiedSecret) return "NOT DONE: what the user has copied is a password, and those are off limits";
        // It was judged as something that nobody knows, and would go to whatever has the keyboard by now.
        if (n == null && !(a.Kind == "key" && Keys.OnlyMoves(text))) return "NOT DONE: nobody can say what has the keyboard on this page, so nothing was pressed. Click the field or the button first, or use its id";
        if (n != null && (await page.Focused())?.Key != n.Key) await page.Focus(n);
        await Look();
        if (await Astray(n, a.Id, a.Kind == "key" ? text : null) is { } no) return no;
        if (a.Kind == "key") { await page.Key(text, Math.Clamp(a.Seconds ?? 0.03, 0.03, 10)); return null; }
        return await AppSurface.Lines(page, text);
    }

    /// <summary>Another page in the same tab. It has to be let in anew.</summary>
    public async Task<bool> Go(Uri to)
    {
        if (IsTheirs || await Here() == null || !await browser.Go(to, Tab, Pass)) return false;
        (Site, IsAllowed, Messages, judged, current) = (null, false, false, null, "");
        if (await browser.At(Tab) is { } now) Take(now);
        return true;
    }
    public Task<Picture> Shoot() => throw new Failure("there are no pictures of the user's own browser yet; use the text");

    // MARK: Before the user's eyes

    public bool IsInFront => browser.IsInFront && browser.IsSeen(Tab.Window);
    public async Task<bool> IsShown() => !isGone && browser.IsSeen(Tab.Window) && await browser.At(Tab) is { IsShown: true };
    /// <summary>Whether its window is what they see, also after this task is over. They may have gone on from its page to another one there.</summary>
    public Func<bool> Sight() { var (b, w) = (browser, Tab.Window); return () => b.IsSeen(w); }
    /// <summary>Whether the user has seen it since it was opened.</summary>
    public bool WasShown { get; private set; }
    /// <summary>Puts it before the user, wherever they are. False when it is gone, or didn't come.</summary>
    public async Task<bool> ComeForward()
    {
        if (await browser.At(Tab) == null) return false;
        var isThere = await browser.Show(Tab);
        if (isThere) IsBefore();
        return isThere;
    }
    /// <summary>The user had this very page before them when they spoke of it, so it isn't brought to them again when they have gone on.</summary>
    public void WasBefore() => WasShown = true;
    public void IsBefore() { WasShown = true; scene?.Shows(task, Sight(), Again()); }
    /// <summary>Brings it to the front again, also after this task is over, as long as it is still open.</summary>
    public Func<Task<bool>> Again() { var (b, t) = (browser, Tab); return async () => await b.At(t) != null && await b.Show(t); }
    public void Halt() { isOver = true; Pass.End(); }
    /// <summary>The page stays with the user.</summary>
    public Task Close() { Halt(); return Task.CompletedTask; }
}

/// <summary>Which windows of a browser are private. They don't say it themselves; only the window's name does, in the language the browser is in.</summary>
public static class PrivateWindow
{
    private const string words = @"InPrivate|Incognito|Inkognito|Navigation privée|Privater? Modus|Privates? (Fenster|Surfen)|Private Browsing|Incógnito|Navegación privada|Navegação (anônima|privada)|Anônim[ao]|In incognito|Navigazione (anonima|in incognito)|Privénavigatie|Privat surfning|Privat (browsing|nettlesing)|Tryb (incognito|prywatny)|Инкогнито|Приватный просмотр|Gizli|التصفح المتخفي|וגנבה|無痕|无痕|隐身|隱私|シークレット|プライベート|시크릿|사생활 보호";
    /// <summary>"Page - Google Chrome (Incognito)", "Page - [InPrivate] - Microsoft Edge", "Page — Mozilla Firefox Private Browsing". A page can have such a word in its own title too, and then it is left alone as well.</summary>
    public static bool IsOne(string window, IEnumerable<string>? others = null) => Rx.Has(window, words) || others?.Any(o => Rx.Has(o, words)) == true;
}
