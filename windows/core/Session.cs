namespace Understudy;

/// <summary>What is opened: a hidden page, or an app in an agent's turn at the user's screen. For a task in front of the user a page in their own browser, a tab that is open there already, or an app of theirs.</summary>
public abstract record Target
{
    public sealed record Page(Uri At) : Target;
    public sealed record App(string Path, IReadOnlyList<string> Files) : Target;
    public sealed record Front(Uri At) : Target;
    public sealed record Tab(OpenTab At) : Target;
    public sealed record Mine(string Path, IReadOnlyList<string> Files) : Target;
}
/// <summary>What a tool gives back. <c>Picture</c>: the bytes of a JPEG.</summary>
public sealed record Result(string Text, bool Failed = false, bool? Yes = null, byte[]? Picture = null);

/// <summary>Draws on pictures. Core itself can't.</summary>
public interface IDrawing
{
    /// <summary>The picture with the number of each control on it, as a JPEG.</summary>
    byte[]? Marked(Picture p, IReadOnlyList<Item> items);
    /// <summary>The part around this place, with a frame around it.</summary>
    byte[]? About(Box r, Picture p);
}
/// <summary>Something that can take long in a page asks this again and again: it waits during a pause, and gives false when the user has said something new.</summary>
public interface IPatient { Func<Task<bool>>? GoesOn { set; } }

/// <summary>The windows one task works in. Every action goes through here, so the rules hold for our own model and for other agents alike.</summary>
public sealed partial class Session
{
    /// <summary>Asks the user. The first text is the question, the second says what would be pressed and where.</summary>
    public delegate Task<bool> Ask(string question, string detail);
    /// <summary>Whether the user's login for a site may be used. <paramref name="place"/> is where on the site, empty for an app.</summary>
    public delegate Task<bool> Login(string site, string why, string place);
    public delegate Task<ISurface> Opener(Target t, CancellationToken stop);

    /// <summary>The user's yes to one step, for the very next thing that is done. After it, only the confirmation that the step itself brings up.</summary>
    private sealed record Allowed(int Window, int Loads, Kind Kind, string Place, Control? Control, string Row, Act Step)
    {
        /// <summary>How often they had pressed something in the app when they had answered, and what was in the window then. When they have pressed something since, the yes only
        /// counts if it still shows exactly that, and not for what comes after the step.</summary>
        public int Touches { get; init; }
        public List<string> Shows { get; init; } = [];
        /// <summary>How often another task had worked here when it was asked for. After that something else may be open, however often this one has looked since.</summary>
        public int Returns { get; init; }
        public DateTime Until { get; } = DateTime.UtcNow.AddSeconds(180);
        /// <summary>What it is dropped on, for a drag.</summary>
        public string? Onto { get; init; }
        /// <summary>What was in the window right before the step, once it is done.</summary>
        public View? Before { get; init; }
        public DateTime? Done { get; init; }
        /// <summary>Whether this belongs to the "Really?" that the step has brought up, and not to something that was there already or was only drawn anew.</summary>
        public bool IsFollowUp(Act a, Control? c)
        {
            if (Before is not { } before || Done is not { } done || c == null || a.Id is not { } i || c.IsOld) return false;
            // A step in a dialog was the confirmation itself. What asks after that asks about something else.
            if (Control?.Role == "dialog" || Control?.IsInDialog == true) return false;
            return DateTime.UtcNow - done < TimeSpan.FromSeconds(30) && before.Items.All(x => x.Id != i) && Rules.Confirms(c, before.Lines);
        }
        private static bool Same(Keys a, Keys b) => a.Key == b.Key && a.IsKnown == b.IsKnown && a.Mods.SetEquals(b.Mods);
        public bool Covers(Act a, Control? c, int now)
        {
            if (now != Loads) return false; // on a page that was loaded anew, the same number may be another button, and a question another one
            if (Done != null) return a.Kind == "click" && IsFollowUp(a, c);
            var same = c?.Name == Control?.Name && c?.Role == Control?.Role && c?.Submits == Control?.Submits;
            return Step.Kind switch
            {
                // The field, and then Return in it.
                "click" when Control?.Role is "field" or "textbox" => same && (a.Kind == "key" && Keys.Read(a.Text ?? "").Key == "return" || a.Kind == "type" && a.Text?.All(x => "\n\r\v\f\u0085\u2028\u2029".Contains(x)) == true) && (a.Id == null || a.Id == Step.Id),
                "click" => same && a.Kind == "click" && a.Id == Step.Id && a.X == Step.X && a.Y == Step.Y,
                "key" => a.Kind == "key" && Same(Keys.Read(a.Text ?? ""), Keys.Read(Step.Text ?? "")) && same && (a.Id == Step.Id || Step.Id == null),
                _ => same && a.Kind == Step.Kind && a.Text == Step.Text && a.Id == Step.Id && a.X == Step.X && a.Y == Step.Y && a.ToX == Step.ToX && a.ToY == Step.ToY && a.Right == Step.Right,
            };
        }
    }

    private readonly bool askedByUser;
    private readonly Opener opener;
    private readonly Ask ask;
    private readonly Login login;
    /// <summary>Comes before every action: it waits while the task is paused, and throws when it was stopped.</summary>
    private readonly Func<Task> check;
    private readonly Func<bool> hasNews;
    private readonly CancellationToken stop;
    private readonly SortedDictionary<int, ISurface> windows = [];
    private readonly Dictionary<int, int> touches = [], returns = [];
    /// <summary>Windows that were read shortly after the user had pressed something there: an app that is slow may still have shown what was open before.</summary>
    private readonly HashSet<int> fresh = [];
    private readonly Dictionary<int, View> seen = [];
    private int count;
    private Allowed? yes;
    private int now;
    private int Current { get => now; set => (now, isAdrift) = (value, false); }
    /// <summary>The window that was worked in has closed by itself, and another one is left. A step that names none was meant for the one that is gone, and the same number is something else there.</summary>
    private bool isAdrift;
    private async Task<Result?> Adrift(int? window)
    {
        if (window != null || !isAdrift || !windows.ContainsKey(Current)) return null;
        List<string> all = [];
        foreach (var (n, w) in windows.ToList()) all.Add($"window {n} ({await w.Place()})");
        return new($"NOT DONE: the window this was for has closed. Open now: {string.Join(", ", all)}. Look at the one you need, and give its number as window.", true);
    }
    /// <summary>Whether the step that is just being judged is one the user said yes to, with the window as it is right before it, and whether it fills in
    /// what the confirmation of such a step asks for.</summary>
    private View? covered;
    private bool fillsIn;
    /// <summary>The user said yes to this step, but what the control belongs to has changed since.</summary>
    private bool isOther;
    /// <summary>The pages that were opened and in which nothing has been done since.</summary>
    private readonly Dictionary<int, Uri> untouched = [];
    /// <summary>The windows with the user's login, and those where the user has to be asked again, because they have said something since.</summary>
    private readonly Dictionary<int, (string Site, string Place)> accounts = [];
    private HashSet<int> doubtful = [];
    /// <summary>What the user's login was last asked for.</summary>
    private string why = "";
    public List<string> Log { get; } = [];
    public int Actions { get; private set; }
    public int Looks { get; private set; }
    public List<string> Asked { get; } = [];
    /// <summary>The user said no, or a rule stopped something. Then nobody else should have a go at it.</summary>
    public bool Refused { get; private set; }
    /// <summary>Time spent waiting for the user's answers.</summary>
    public double Waited => paused + (Front?.Idle ?? 0);
    private double paused;
    /// <summary>How much faster than usual a page is waited for, for tests.</summary>
    internal int Hurry { get; set; } = 1;

    /// <summary>The user's own screen. With it, pages open there and not out of sight.</summary>
    public Front? Front { get; }
    /// <summary>What the user has asked for, in their own words. The agent keeps it up to date.</summary>
    public string Wish { get; set; } = "";
    /// <summary>Where something was entered, by window. From then on it isn't for the model to say that a button there sends nothing.</summary>
    private readonly Dictionary<int, string> entered = [];
    private bool isSending;
    /// <summary>What was read that is the user's alone (<c>Read</c>). From then on another site that they haven't named is told nothing without their yes, because an address, or what is
    /// typed there, can carry it away. <c>MayHear</c>: those they have agreed to, for this task alone. <c>Seen</c>: every site and app that was read, of whatever kind.
    /// It belongs to the task: when that is moved out of sight, or goes on after it was cut off, the model is told what was done before, and so this goes with it.</summary>
    public sealed class Known(IEnumerable<string>? read = null, IEnumerable<string>? seen = null)
    {
        internal HashSet<string> Read { get; } = [.. read ?? []];
        internal HashSet<string> Seen { get; } = [.. seen ?? []];
        internal HashSet<string> MayHear { get; } = [];
    }
    private readonly HashSet<string> hasRead, mayHear, hasSeen;
    /// <summary>The addresses that pages in front of the user lead to. A page can't know what was read somewhere else, so there is nothing of it in them.</summary>
    private readonly HashSet<string> leadsTo = [];
    /// <summary>How often <see cref="login"/> has really asked the user, and not only looked up an answer from before.</summary>
    private readonly Func<int> asks;
    /// <summary>Pages of which the user has said that they are in, although they look like a sign-in.</summary>
    private readonly HashSet<string> isIn = [];

    /// <param name="hasNews">Whether the user has just added something that the model hasn't read. Then nothing more is pressed until it has.</param>
    public Session(bool askedByUser, Opener opener, Ask ask, Front? front = null, Func<Task>? check = null, Func<bool>? hasNews = null, Login? login = null, Func<int>? asks = null, Known? known = null, CancellationToken stop = default)
    {
        known ??= new Known();
        (hasRead, mayHear, hasSeen) = (known.Read, known.MayHear, known.Seen);
        (this.askedByUser, this.opener, this.ask, Front, this.stop) = (askedByUser, opener, ask, askedByUser ? front : null, stop);
        this.check = check ?? (() => { stop.ThrowIfCancellationRequested(); return Task.CompletedTask; });
        (this.hasNews, this.login, this.asks) = (hasNews ?? (() => false), login ?? ((_, _, _) => Task.FromResult(false)), asks ?? (() => 0));
    }

    /// <summary>What it gives, or nothing when a window or the browser didn't answer. A stop still stops.</summary>
    private static async Task<T?> Maybe<T>(Func<Task<T>> f) { try { return await f(); } catch (Exception e) when (e is Failure or Busy or Quit or NeedsHands) { return default; } }
    private static async Task<PageKind?> KindOf(BrowserSurface w) { try { return await w.Kind(); } catch (Exception e) when (e is Failure or Busy or Quit) { return null; } }

    /// <summary>Time spent in a pause doesn't count as work.</summary>
    public async Task Pass() { var t = Awake.Now; try { await check(); } finally { if (Awake.Now - t > 0.05) paused += Awake.Now - t; } }
    /// <summary>The user has changed the task, so a yes from before is about something else.</summary>
    public void WishChanged() { yes = null; doubtful = [.. accounts.Keys]; }
    /// <summary>What was added may have been spoken, by anybody in the room. A login that also opens the user's messages then takes a yes of its own, also for
    /// a window that is open already. Null when everything may go on.</summary>
    public async Task<Result?> Recheck()
    {
        foreach (var n in doubtful.Order().ToList())
        {
            if (!accounts.TryGetValue(n, out var a) || !windows.ContainsKey(n)) { doubtful.Remove(n); continue; }
            if (await Permission(a.Site, a.Place) is not { } no) { doubtful.Remove(n); continue; }
            if (no.Text == TookBack) return no;
            doubtful.Remove(n);
            windows.Remove(n, out var w);
            Forget(n);
            (yes, Current) = (null, Last());
            isAdrift = true;
            if (w != null) await w.Close();
            return no with { Text = no.Text + $" Window {n} is closed, and nothing that was read there may be used or told any more." };
        }
        return null;
    }
    private int Last(int besides = -1) => windows.Keys.Where(k => k != besides).DefaultIfEmpty(0).Max();
    private void Forget(int n) { seen.Remove(n); accounts.Remove(n); untouched.Remove(n); entered.Remove(n); fresh.Remove(n); }
    public const string TookBack = "The user took the question back, because they have just said something new. Read that first. If the step is still needed then, ask again.";

    private const string after = "after reading ";
    /// <summary>The part of a question that says what was read before.</summary>
    internal static string? Carried(string why) => Rx.Make(after + @"[\w. -]+$", false).Match(why) is { Success: true } m ? m.Value : null;
    /// <summary>Whether the user's own words already let this task in there, so that nobody asks them. Their mail and messages: when they have asked for those. Everything else in
    /// front of them, always. Out of sight, where they don't see where it goes: what they have named, or as long as no other page can have led there.</summary>
    public bool IsMeant(string site, string place)
    {
        if (!askedByUser) return false;
        if (place == "") return !Rules.AppHoldsMessages(site) || Meant.Messages(site, Wish);
        if (Links.Parse("https://" + place) is not { } u) return false;
        if (Meant.HoldsMessages(u)) return Meant.Messages(u, Wish);
        return Front != null || hasSeen.All(s => s == site) || Meant.Names(site, Wish);
    }
    private static string Both(IEnumerable<string> from) => string.Join(" and ", from.Order(StringComparer.Ordinal));
    /// <summary>Before another site can be told something that is the user's alone. Null when it may. <paramref name="isSaid"/>: what it gets to know are the user's own words.</summary>
    private async Task<Result?> MayCarry(Uri to, string how, bool isSaid)
    {
        string own = Logins.Site(to), site = Meant.Published(to) ?? own;
        HashSet<string> from = [.. hasRead.Where(s => s != site)];
        if (Front == null || from.Count == 0 || mayHear.Contains(site) || isSaid || Meant.Names(site, Wish, true)) return null;
        // Where their messages there have to be asked about too, that question is for both.
        var (was, before) = (why, asks());
        why = (why == "" ? "" : why + " · ").Cut(240) + after + Both(from);
        try
        {
            if (!HasNoAccounts(own) && await Permission(own, PlaceOf(to)) is { } no) return no;
            if (asks() == before) return await MayGoOn(site, from, how);
            mayHear.Add(site);
            return null;
        }
        finally { why = was; }
    }
    /// <summary>Asks whether the task may go on to where the user's words don't lead. Null when it may.</summary>
    private async Task<Result?> MayGoOn(string place, IReadOnlySet<string> from, string how)
    {
        var start = Awake.Now;
        var q = $"May I go on to {place}, after reading {Both(from)}?";
        Asked.Add(q);
        Log.Add($"asks to go on to {place}");
        try
        {
            if (!await ask(q, how))
            {
                Refused = true;
                Log.Add("the user said no");
                return new($"The user doesn't want {place} to be used after what was read. Don't ask again. Go on without it if you can, and otherwise finish and say so.", true);
            }
        }
        catch (Withdrawn) { return new(TookBack, true); }
        finally { paused += Awake.Now - start; }
        mayHear.Add(place);
        return null;
    }
    /// <summary>What shows that somebody is signed in often comes up a moment after the page. So that is looked at once more before a page is left.</summary>
    private async Task SeeWhose()
    {
        foreach (var w in windows.Values.OfType<BrowserSurface>().ToList())
        {
            if (await Maybe(w.Here) is not { } u || !w.IsLetIn(u) || Counts(u, true) is not { } site || hasRead.Contains(site)) continue;
            if ((await KindOf(w) ?? PageKind.SignedIn) == PageKind.SignedIn) hasRead.Add(site);
        }
    }
    /// <summary>The same for an address, also when it leads on to other sites, such as google.com/url?q=https://example.org/…</summary>
    internal async Task<Result?> MayOpen(Uri u)
    {
        await SeeWhose();
        if (hasRead.Count == 0 || IsSearch(u)) return null;
        if (!IsPlain(u)) return new("Not opened: the name of the site in this address can't be made out.", true);
        if (leadsTo.Contains(Same(u))) return null;
        string a = u.AbsoluteUri, how = "opens " + a.Cut(200) + (a.Length > 200 ? "…" : "");
        var isSaid = Meant.IsSaid(u, Wish);
        // The front page alone tells a site next to nothing. But a page or a letter can have named it, so it has to be one that the user has named, or where this task was already.
        if (IsFrontPage(u))
        {
            var site = Meant.Published(u) ?? Logins.Site(u);
            var from = hasRead.Where(s => s != site).Order(StringComparer.Ordinal).ToList();
            if (Front != null && from.Count > 0 && !mayHear.Contains(site) && !hasSeen.Contains(site) && !Meant.Names(site, Wish)) return new($"Not opened: after reading {string.Join(", ", from)}, only sites that the user has named are opened by their address. Look for {site} with a search, and open it from there.", true);
        }
        else if (await MayCarry(u, how, isSaid) is { } no) return no;
        if (Behind(u) is not { } on) return new("Not opened: this address leads on to another one that can't be made out. Open that page itself.", true);
        foreach (var v in on.Where(v => Logins.Site(v) != Logins.Site(u))) if (await MayCarry(v, how, isSaid) is { } also) return also;
        return null;
    }

    /// <summary>"This" is an app and not a page.</summary>
    internal bool IsAppInFront => Front?.InFront is { } p && !Rules.IsBrowser(p);

    public void Note(string s) => Log.Add(s);
    public bool IsEmpty => windows.Count == 0;
    /// <summary>Whether nothing has been opened, read or touched yet, in whatever way. What the user has added doesn't count.</summary>
    internal bool IsUntouched => IsEmpty && !isGoingOn && !didTouch && hasSeen.Count == 0 && hasRead.Count == 0 && Actions == 0 && Looks == 0 && Asked.Count == 0;
    private bool isGoingOn, didTouch;
    internal void Touch() => didTouch = true;
    /// <summary>What was done for this task before, oldest first. What was found then may be the user's own.</summary>
    public void GoesOn(IReadOnlyList<string> before) { isGoingOn |= before.Count > 0; Log.AddRange(before); }
    /// <summary>Whether it is in a page of the user's browser now, and not in an app or nowhere.</summary>
    internal bool IsOnAPage => windows.GetValueOrDefault(Current) is BrowserSurface;
    /// <summary>Whether something should be playing on this page and nothing is, anywhere on this PC. A game is played as well, so it takes a player in the page, or a wish that names a song, a video or the like.</summary>
    internal async Task<bool> IsSilent(string goal)
    {
        if (Front == null || windows.GetValueOrDefault(Current) is not BrowserSurface w || !Words.NamesSound(goal) && (Words.NamesGame(goal) || !w.HasPlayer)) return false;
        // It often starts a moment after the page is there.
        for (var end = Awake.Now + 1.5; Awake.Now < end; await Task.Delay(100, stop)) if (!await Front.IsSilent()) return false;
        return true;
    }
    public async Task<string?> Link() => windows.TryGetValue(Current, out var w) ? await w.Link() : null;
    /// <summary>The address of the page when it was last read.</summary>
    public string? SeenLink => links.GetValueOrDefault(Current);
    private readonly Dictionary<int, string?> links = [];
    public async Task<string> Place() => windows.TryGetValue(Current, out var w) ? await w.Place() : "";

    /// <summary>Takes in a window that is already open.</summary>
    public int Add(ISurface s)
    {
        didTouch = true;
        // What takes long in a page waits during a pause too, and ends when the user says something new.
        if (s is IPatient p) p.GoesOn = async () => { await Pass(); return !hasNews(); };
        count++;
        Current = count;
        windows[count] = s;
        return count;
    }
    /// <summary>Everything ends.</summary>
    public async Task Close()
    {
        isClosed = true;
        foreach (var o in opening.ToList()) o.Cancel();
        var all = windows.Values.ToList();
        windows.Clear();
        seen.Clear();
        all.ForEach(w => w.Halt());
        foreach (var w in all) await w.Close();
    }
    private bool isClosed;
    /// <summary>What is being opened right now. An app can take a minute for that, and Stop must not wait for it.</summary>
    private readonly List<CancellationTokenSource> opening = [];
    private async Task<ISurface> Start(Target t)
    {
        if (isClosed) throw new Stopped(); // stopped while the user was asked
        using var c = CancellationTokenSource.CreateLinkedTokenSource(stop);
        opening.Add(c);
        ISurface w;
        try { w = await opener(t, c.Token); } finally { opening.Remove(c); }
        try { await check(); if (isClosed) throw new Stopped(); } catch { await w.Close(); throw; } // stopped meanwhile
        return w;
    }
    /// <summary>The names of the apps that are open here.</summary>
    public async Task<List<string>> Apps() { List<string> all = []; foreach (var w in windows.Values.Where(w => w.IsApp).ToList()) all.Add(await w.Place()); return all; }

    public async Task<Result> Close(int n)
    {
        if (!windows.Remove(n, out var w)) return new($"There is no window {n}.", true);
        Forget(n);
        await w.Close();
        Current = Last();
        return new(w.IsTheirApp ? $"Window {n} is let go. The app itself stays open for the user." : $"Closed window {n}.");
    }

    /// <summary>Asks for the user's login. Null when it may be used, otherwise what to tell the model. <paramref name="place"/> is where on the site, without "https://". Empty for an app.</summary>
    private async Task<Result?> Permission(string site, string place)
    {
        var start = Awake.Now;
        try { if (await login(site, why, place)) return null; }
        catch (Failure e) { Log.Add($"-> {e}"); return new($"Not opened: {e}.", true); }
        catch (Withdrawn) { return new(TookBack, true); }
        finally { paused += Awake.Now - start; }
        Refused = true;
        Log.Add("the user said no to their login");
        return new($"The user does not allow {site} with their login. Don't ask again. Go on without it if you can, and otherwise finish and say so.", true);
    }

    /// <summary>What window <paramref name="n"/> shows once it is still, or why there is nothing to show.</summary>
    private async Task<(View? View, Result No)> Ready(int n)
    {
        // The window can be closed or stopped in every wait here.
        var gone = new Result($"Window {n} has gone meanwhile.", true);
        if (!windows.TryGetValue(n, out var w)) return (null, gone);
        bool isThere() => windows.GetValueOrDefault(n) == w;
        await w.Settle();
        await Pass();
        if (!isThere()) return (null, gone);
        if (w is BrowserSurface tab && await LetIn(n, tab) is { } no) return (null, no);
        if (!isThere()) return (null, gone);
        if (w.IsTheirApp && Front != null) await Front.Redrawn();
        Front?.Arrived();
        var (hand, turn, isFresh) = (Front?.Touches ?? 0, Front?.Returns ?? 0, Front?.IsFresh == true);
        var v = await Filled(w);
        if (w is BrowserSurface it) foreach (var a in await it.Leads()) leadsTo.Add(Links.Parse(a) is { } u ? Same(u) : a);
        (touches[n], returns[n]) = (hand, turn);
        if (w.IsTheirApp && isFresh) fresh.Add(n); else fresh.Remove(n);
        if (!isThere()) return (null, gone);
        links[n] = await w.Link();
        if (Links.Parse(links[n]) is { } l && Links.Host(l) != "") hasSeen.Add(Logins.Site(l));
        return (v, gone);
    }
    /// <summary>What their app shows now. Null when they press something there meanwhile, because then it may be about to show something else.</summary>
    private async Task<List<string>?> Still(ISurface w, bool isSure = false)
    {
        if (Front != null) await Front.Redrawn(isSure);
        var hand = Front?.Touches;
        var lines = (await w.Read()).Lines;
        Front?.Arrived();
        return hand == Front?.Touches ? lines : null;
    }
    /// <summary>What a page shows. With next to nothing in it yet, reading it would only cost a step that waits.</summary>
    private async Task<View> Filled(ISurface w)
    {
        if (w is BrowserSurface search) await search.WaitForResults();
        var v = await w.Read();
        if (w is not BrowserSurface tab) return v;
        var end = Awake.Now + 3;
        while (Awake.Now < end && await tab.IsFilling(v.Letters))
        {
            await Task.Delay(80, stop);
            await Pass();
            await tab.Settle();
            v = await w.Read();
        }
        return v;
    }

    // MARK: Views

    private string Whole(int n, View v) => (windows.Count > 1 ? $"Window {n} now:\n" : "The window now:\n") + Words.Unmarked(string.Join('\n', v.Lines));

    /// <summary>Everything on show, for a model that starts here.</summary>
    public async Task<string> Overview()
    {
        var no = await Recheck() is { } r && r.Text != TookBack ? r.Text : null;
        await DropQuit();
        isAdrift = false; // whoever reads this hasn't said anything yet
        if (windows.Count == 0) return (no != null ? no + "\n" : "") + "No window is open yet.";
        List<string> all = no != null ? [no] : [];
        foreach (var (n, w) in windows.ToList())
        {
            // The user still has to say whether what is in there may be used for what they have added.
            if (doubtful.Contains(n)) { all.Add($"Window {n} waits for the user's answer."); continue; }
            await w.Settle();
            var v = await w.Read();
            (seen[n], links[n]) = (v, await w.Link());
            all.Add(Whole(n, v));
        }
        return string.Join("\n\n", all);
    }
    /// <summary>The new view, as changes when that is shorter.</summary>
    internal static string? Changes(IReadOnlyList<string> old, IReadOnlyList<string> now)
    {
        if (old.SequenceEqual(now)) return "Nothing changed in the window.";
        // Only worth it when little of it is new.
        var most = (now.Count * 2 - 1) / 3;
        if (Lines.Between(old, now, most) is not { } d || (d.Gone.Count + d.New.Count) * 3 >= now.Count * 2) return null;
        return "What changed in the window (- gone, + new):\n" + string.Join('\n', d.Gone.Select(s => "- " + s).Concat(d.New.Select(s => "+ " + s)));
    }

    // MARK: Opening

    /// <summary>An app that hangs for a moment ends the step, and not the task.</summary>
    private async Task<Result> Patient(Func<Task<Result>> f)
    {
        try { return await f(); }
        catch (Busy b) { Log.Add($"-> {b}"); return new($"{b}. The last step may have been done all the same. Wait a few seconds, then look, and go on from that.", true); }
        catch (Quit q) { Log.Add($"-> {q}"); await DropQuit(); return new($"{q}. If the task still needs it, open it again.", true); }
    }
    private async Task DropQuit()
    {
        foreach (var (n, w) in windows.ToList().Where(x => x.Value is AppSurface { App.HasQuit: true }))
        {
            windows.Remove(n);
            Forget(n);
            yes = null;
            await w.Close();
        }
        if (!windows.ContainsKey(Current)) { Current = Last(); isAdrift = true; }
    }
    /// <summary>A page takes the place of the one before it, unless <paramref name="keep"/> asks for both: every open page costs memory.
    ///
    /// For a task in front of the user, pages open in their own browser, closed until the site is let in (<see cref="LetIn"/>).
    /// With <paramref name="tab"/> it is a tab that the user has open already: the one the words mean, or the one in front when they are empty.</summary>
    public Task<Result> Open(string what, IReadOnlyList<string>? files = null, bool keep = false, string why = "", string? tab = null) { didTouch = true; return Patient(() => OpenNow(what, files ?? [], keep, why, tab)); }
    private void Because(string s) => why = s.Trim().Cut(300);
    private async Task<Result> OpenNow(string s, IReadOnlyList<string> files, bool keep, string why, string? tab)
    {
        await check();
        var t = TargetOf(s);
        if (Front is { } front)
        {
            if (tab != null) return await Use(tab, front, why);
            if (t is Target.Page p) return await Show(p.At, keep, why);
            if (t is Target.App a) return await Work(a.Path, files, front, why);
        }
        if (t == null) return new($"\"{s.Cut(100)}\" is neither a web address nor an app.", true);
        AppFacts? facts = null;
        // Looked up once, so that what is judged here is what is opened, whatever a link leads to a moment later.
        if (t is Target.App found) { facts = Rules.Apps.Find(found.Path); t = new Target.App(facts?.Path ?? found.Path, files); }
        // An app is always the user's own here, so what holds for those holds too.
        var no = t switch { Target.Page x => Rules.Site(x.At, askedByUser, false), Target.App x => Rules.App(x.Path, askedByUser) ?? Rules.TheirApp(x.Path), _ => "that is only opened in front of the user" };
        if (no != null) { Refused = true; Log.Add($"open \"{s.Cut(80)}\" -> {no}"); return new($"Not opened: {no}.", true); }
        Log.Add($"open \"{s.Cut(200)}\"{(keep ? " in a new window" : "")}");
        (string, string)? account = null;
        if (t is Target.App { Path: var path })
        {
            if (Rules.Files(files, path) is { } wrong) return new($"Not opened: {wrong}.", true);
            if (!askedByUser && Rules.Account(path) is { } site)
            {
                Because(why);
                if (await Permission(site, "") is { } refusal) return refusal;
                account = (site, "");
            }
        }
        // Our own model sometimes asks for the same page twice at once.
        if (keep && askedByUser && t is Target.Page same && untouched.Where(x => x.Value == same.At && windows.ContainsKey(x.Key)).Select(x => (int?)x.Key).FirstOrDefault() is { } open) { Current = open; return new($"Window {open} shows this page already, so no second one was opened."); }
        yes = null;
        if (!keep && t is Target.Page to && windows.TryGetValue(Current, out var here) && await here.Go(to.At))
        {
            isAdrift = false; // it knows where it is now
            var n = Current;
            untouched[n] = to.At;
            return await Shown(n);
        }
        return await Add(t, () =>
        {
            if (t is Target.Page x) untouched[Current] = x.At;
            if (t is Target.App y) hasSeen.Add(facts?.Title ?? y.Path);
            if (account is { } a) accounts[Current] = a;
        });
    }
    private async Task<Result> Shown(int n, string before = "", string later = "")
    {
        var (v, no) = await Ready(n);
        if (v == null) return no;
        seen[n] = v;
        return new(before + Whole(n, v) + later);
    }
    private async Task<Result> Add(Target t, Action? added = null)
    {
        if (windows.Count >= 5) return new("Five windows are open already. Close one, or open the page without keeping the others.", true);
        ISurface w;
        try { w = await Start(t); } catch (Failure e) { Log.Add($"-> {e}"); return new($"Not opened: {e}.", true); }
        var n = Add(w);
        added?.Invoke();
        return await Shown(n, later: w.Hint == "" ? "" : "\n\n" + w.Hint);
    }

    /// <summary>A page in the user's own browser, in front of them. One tab for the whole task, unless <paramref name="keep"/> asks for a second one.</summary>
    private async Task<Result> Show(Uri u, bool keep, string why)
    {
        if (Rules.Site(u, askedByUser, true) is { } off) { Refused = true; Log.Add($"open \"{u.AbsoluteUri.Cut(80)}\" -> {off}"); return new($"Not opened: {off}.", true); }
        Log.Add($"open \"{u.AbsoluteUri.Cut(200)}\" in front of the user{(keep ? " in a new window" : "")}");
        Because(why);
        if (await MayOpen(u) is { } no) return no;
        yes = null;
        if (!keep && windows.TryGetValue(Current, out var w) && w is BrowserSurface b)
        {
            var n = Current;
            await Front!.HandsOff(b);
            if (await b.Go(u)) { isAdrift = false; return await Shown(n); }
        }
        return await Add(new Target.Front(u));
    }
    /// <summary>A tab that is open already, so its page stays as the user left it.</summary>
    private async Task<Result> Use(string words, Front front, string why)
    {
        // "This" is what they have in front of them, and that may be an app.
        if (words == "" && IsAppInFront) return await Work(front.InFront!, [], front, why, true);
        OpenTab t;
        int n;
        try { (t, n) = await front.Find(words, Wish); } catch (Failure e) { return new($"Not opened: {e}.", true); }
        if (t.IsPrivate) { Refused = true; return new("Not opened: that is a private window, and those are left alone.", true); }
        // Of a tab that isn't on show, the browser says only once it is.
        if (words != "") try { await front.Bring(t, false); if (t.Address == "") t = await front.Fresh(t) ?? t; } catch (Failure e) { return new($"Not opened: {e}.", true); }
        if (Links.Parse(t.Address) is not { Scheme: "https" } u || Links.Host(u) == "") return new("Not opened: there is no web page in that tab.", true);
        if (Rules.Site(u, askedByUser, true) != null) { Refused = true; Log.Add("the open tab -> off limits"); return new(OffLimits, true); }
        Log.Add("use an open tab");
        Because(why);
        yes = null;
        // One that this task works in already: it goes on there, and doesn't take it for somebody else's.
        int? mine = null;
        foreach (var (k, w) in windows.ToList()) if (w is BrowserSurface { IsLive: true } own && own.Tab == t.Tab && await own.Here() != null) mine = k;
        if (mine is { } m) Current = m;
        var r = mine is { } i ? await Shown(i) : await Add(new Target.Tab(t));
        if (words == "" && windows.GetValueOrDefault(Current) is BrowserSurface b) b.WasBefore();
        return n > 1 && !r.Failed ? r with { Text = $"{n} open tabs have {Words.Quote(words)} in their title or address. This is the first of them.\n" + r.Text } : r;
    }
    /// <summary>An app of the user's own, on their screen. <paramref name="isHere"/>: it is what they have in front of them, so they needn't name it.</summary>
    private async Task<Result> Work(string name, IReadOnlyList<string> files, Front front, string why, bool isHere = false)
    {
        Result no(string s) { Refused = true; Log.Add($"the app -> {s}"); return new($"Not opened: {s}.", true); }
        var facts = Rules.Apps.Find(name);
        if (!isHere && name.AsSpan().ContainsAny('\\', '/') || (facts?.Path ?? (isHere ? name : front.Running(name))) is not { } p) return new($"Not opened: there is no app {Words.Quote(name)} on this PC.", true);
        if (Rules.IsBrowser(p)) return new("Web pages in the browser are opened by their address, or with tab for one that is open already.", true);
        if (Rules.TheirApp(p) is { } off) return no(isHere ? "what is in front of the user is off limits here" : off);
        if (Rules.Files(files, p) is { } wrong) return new($"Not opened: {wrong}.", true);
        var title = facts?.Title ?? (name.AsSpan().ContainsAny('\\', '/') ? System.IO.Path.GetFileNameWithoutExtension(name.Replace('\\', '/')) : name);
        Log.Add($"open the user's own {title}{(files.Count == 0 ? "" : $" with {files.Count} {(files.Count == 1 ? "file" : "files")}")}");
        // Before anything was read, only the user's words can have led there. After that a page could ask for it.
        if (!isHere && hasSeen.Count > 0 && !hasSeen.Contains(title) && !mayHear.Contains(title) && !Meant.App(title, Wish) && await MayGoOn(title, hasSeen, "works in it on your screen") is { } stopped) return stopped;
        Because(why);
        (string, string)? account = null;
        if (Rules.Account(p) is { } site && !Rules.IsExplorer(p))
        {
            if (await Permission(site, "") is { } refusal) return refusal;
            account = (site, "");
        }
        yes = null;
        await DropQuit();
        if (files.Count == 0 && windows.Where(x => x.Value is AppSurface a && a.Path == p).Select(x => (int?)x.Key).FirstOrDefault() is { } n) { Current = n; return await Shown(n); }
        return await Add(new Target.Mine(p, files), () => { hasRead.Add(title); hasSeen.Add(title); if (account is { } a) accounts[Current] = a; });
    }

    // MARK: Before the user's eyes

    /// <summary>Whether the page of this task is what the user sees right now.</summary>
    public async Task<bool> IsShown() => windows.GetValueOrDefault(Current) is BrowserSurface b && await b.IsShown();
    /// <summary>Tells, also later, whether they still have before them what this task has brought there.</summary>
    public Func<bool>? Sight() => (windows.GetValueOrDefault(Current) as IBefore)?.Sight();
    /// <summary>At the end: the page or app of this task is what the user sees. <paramref name="always"/>: also when they have seen it and gone elsewhere since,
    /// because they have asked to see it. A page they have closed stays closed, and nothing is taken away that goes before it.</summary>
    public async Task<bool> ComeForward(bool always = true)
    {
        if (Front == null) return false;
        if (windows.GetValueOrDefault(Current) is AppSurface a) return a.IsInFront || !Front.WasInFront(a) && await Front.AtEnd(a.Again());
        if (windows.GetValueOrDefault(Current) is not BrowserSurface w) return false;
        if (await w.IsShown()) { w.IsBefore(); return true; }
        if (!always && w.WasShown) return false;
        return await Maybe(() => Front.AtEnd(w.ComeForward));
    }
    /// <summary>Brings it to the front now, because the user has pressed a button for it while the task goes on.</summary>
    public async Task BringForward()
    {
        if (Front == null || windows.GetValueOrDefault(Current) is not IBefore w) return;
        await Maybe(async () => { await Front.Now(async () => { if (w is BrowserSurface b) await b.ComeForward(); else await w.Again()(); }); return true; });
    }
    /// <summary>The same for later, when the task is over.</summary>
    public Trail? Again() => windows.GetValueOrDefault(Current) is IBefore w && Front != null ? new(w.Sight(), w.Again()) : null;
    /// <summary>Whether it works in an app of the user's, with their mouse and keyboard.</summary>
    public bool IsInTheirApp => windows.Values.Any(w => w.IsTheirApp);
}

/// <summary>What is new in a text, line by line.</summary>
internal static class Lines
{
    /// <summary>The fewest lines that have gone and come. Null when it is more than <paramref name="most"/>.</summary>
    public static (List<string> Gone, List<string> New)? Between(IReadOnlyList<string> a, IReadOnlyList<string> b, int most)
    {
        int start = 0, n = a.Count, m = b.Count;
        while (start < n && start < m && a[start] == b[start]) start++;
        while (n > start && m > start && a[n - 1] == b[m - 1]) (n, m) = (n - 1, m - 1);
        n -= start;
        m -= start;
        // The way of E. W. Myers: how far one gets with d lines gone or new, for each diagonal.
        var max = Math.Min(most, n + m);
        var far = new int[2 * max + 3];
        List<int[]> steps = [];
        for (var d = 0; d <= max; d++)
        {
            for (var k = -d; k <= d; k += 2)
            {
                var x = k == -d || k != d && far[max + 1 + k - 1] < far[max + 1 + k + 1] ? far[max + 1 + k + 1] : far[max + 1 + k - 1] + 1;
                var y = x - k;
                while (x < n && y < m && a[start + x] == b[start + y]) { x++; y++; }
                far[max + 1 + k] = x;
                if (x < n || y < m) continue;
                steps.Add(far[(max + 1 - d)..(max + 2 + d)]);
                return Back(a, b, start, steps, n, m);
            }
            steps.Add(far[(max + 1 - d)..(max + 2 + d)]);
        }
        return null;
    }
    private static (List<string>, List<string>) Back(IReadOnlyList<string> a, IReadOnlyList<string> b, int start, List<int[]> steps, int x, int y)
    {
        List<string> gone = [], come = [];
        for (var d = steps.Count - 1; d > 0; d--)
        {
            var before = steps[d - 1];
            int at(int k) => Math.Abs(k) <= d - 1 ? before[k + d - 1] : -1;
            var k = x - y;
            var isNew = k == -d || k != d && at(k - 1) < at(k + 1);
            var from = isNew ? k + 1 : k - 1;
            (x, y) = (at(from), at(from) - from);
            if (isNew) come.Add(b[start + y]); else gone.Add(a[start + x]);
        }
        gone.Reverse();
        come.Reverse();
        return (gone, come);
    }
}
