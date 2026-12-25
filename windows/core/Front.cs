namespace Understudy;

/// <summary>A program with windows on the user's screen.</summary>
public sealed record OpenApp(string Path, string Title, int Pid, bool IsInFront = false);

/// <summary>The user's own desktop. Programs are opened, brought to the front and asked to close there. Tests have one that only pretends.</summary>
public interface IDesktop
{
    /// <summary>Those with a window, never this one, the front one first.</summary>
    List<OpenApp> Running();
    /// <summary>Starts it, or brings it to the front. Throws a <see cref="Failure"/> when it doesn't come.</summary>
    Task Open(string path);
    bool Settings(SettingsPage p);
    /// <summary>The program in front, never this one.</summary>
    string? InFront();
    /// <summary>The number of the program in front, this one too.</summary>
    int? Who();
    /// <summary>Opens it with these files, or brings it to the front, and waits for its window. <paramref name="isBehind"/>: what the user has in front of them stays there.</summary>
    Task<IApp> Work(string path, IReadOnlyList<string> files, Pass pass, bool isBehind, CancellationToken stop);
    /// <summary>Asks it to close, as its own x does. True when it has.</summary>
    Task<bool> Quit(OpenApp a);
}

/// <summary>A page or an app that a task has before the user.</summary>
public interface IBefore
{
    bool IsInFront { get; }
    /// <summary>Whether they have it before them, also after the task is over, and how it gets there again.</summary>
    Func<bool> Sight();
    Func<Task<bool>> Again();
}

/// <summary>The user's own screen, for a task of theirs that they didn't ask to run in the background: the tabs of their browser, their apps and what is playing.
/// Agents never get one of these.
///
/// The titles and addresses of tabs stay on this PC. A tab is found by words that the task names, and the model only hears how many there were.</summary>
public sealed class Front
{
    /// <summary>Waits until the user has done something at a site by themselves, or doesn't want to.</summary>
    public delegate Task<bool> Waiting(string site, Func<Task<bool>> isThrough);
    private readonly IBrowser browser;
    private readonly IDesktop desktop;
    private readonly Func<Media, Task<string>> media;
    private readonly Waiting turn, prove;
    private readonly Func<string, string, Task<bool>> sure;
    private readonly Func<Task> free;
    private readonly IKnobs? knobs;
    /// <summary>What the user's other tasks have before them, and which one this is. Without it, it is the only one.</summary>
    private readonly Scene? scene;
    private readonly int id;
    private readonly CancellationToken stop;
    /// <summary>Whether the user is using the mouse or the keyboard right now.</summary>
    private readonly Func<bool> isBusy;
    private bool hasClosed;
    /// <summary>What the user's hand stops for a moment.</summary>
    private readonly List<Pass> passes = [];
    /// <summary>What they had in front of them when the task began. An app that has come there since may have been put there by the task, or by a page.</summary>
    private readonly string? startedIn;
    /// <summary>How often the user has clicked, scrolled or pressed a key in the apps of this task since then.</summary>
    public int Touches { get; private set; }
    /// <summary>The programs it works in.</summary>
    private readonly HashSet<int> pids = [];
    /// <summary>They have pressed something while another app was in front. It may have been the click that brought one of these to the front, and that one can have opened something here.</summary>
    private bool wasElsewhere;
    private double elsewhereAt;
    /// <summary>Whether nothing is playing on this PC, in any app or tab.</summary>
    public Func<Task<bool>> IsSilent { get; init; } = () => Task.FromResult(false);
    /// <summary>Called before the first step in an app.</summary>
    public Action StartsInApps { get; set; } = () => { };
    /// <summary>The time that it has waited for the user's hand and for other tasks.</summary>
    public double Idle { get; private set; }

    /// <param name="turn">Waits until the user has signed in at a site by themselves, or doesn't want to.</param>
    /// <param name="proof">The same until a page believes that they are human.</param>
    /// <param name="sure">Asks before what can't be brought back.</param>
    /// <param name="free">Waits while the user is using the mouse or the keyboard.</param>
    public Front(IBrowser browser, IDesktop desktop, Func<Media, Task<string>> media, Waiting turn, Func<string, string, Task<bool>> sure, Func<bool>? isBusy = null, Func<Task>? free = null, Scene? scene = null, int id = 0, IKnobs? knobs = null, Waiting? proof = null, CancellationToken stop = default)
    {
        (this.browser, this.desktop, this.media, this.turn, prove, this.sure, this.free) = (browser, desktop, media, turn, proof ?? turn, sure, free ?? (() => Task.CompletedTask));
        (this.isBusy, this.scene, this.id, this.knobs, this.stop) = (isBusy ?? (() => true), scene, id, knobs, stop);
        startedIn = desktop.InFront();
        here = scene?.Glance(id, Look);
    }
    private async Task Idling(Func<Task> f) { var t = Awake.Now; try { await f(); } finally { Idle += Awake.Now - t; } }

    /// <summary>The tab they mean with "this": the one in front when they said it, whatever another task of theirs has put there by the time it is read.</summary>
    private Task<OpenTab?>? here;
    /// <summary>Called when they say something. Only where there can be other tasks.</summary>
    public void Glance() => here = scene == null ? null : Look();
    private Task<OpenTab?>? Look()
    {
        async Task<OpenTab?> now() { try { return (await browser.Tabs()).FirstOrDefault(t => t.IsShown); } catch (Exception e) when (e is Failure or Busy) { return null; } }
        return browser.IsInFront ? now() : null;
    }

    /// <summary>The user signs in by themselves. False when they don't want to.</summary>
    internal Task<bool> Turn(string site, Func<Task<bool>> isIn) => turn(site, isIn);
    internal Task<bool> Prove(string site, Func<Task<bool>> isThrough) => prove(site, isThrough);
    /// <summary>Before something is done on this page. What they do anywhere else is in nobody's way.</summary>
    internal async Task HandsOff(BrowserSurface w)
    {
        if (!browser.IsInFront || scene != null && !isBusy()) return;
        if (scene != null && !await w.IsShown()) return;
        await LetGo();
    }
    /// <summary>Before something comes to the front, wherever the user is typing right now.</summary>
    internal Task LetGo() => LetGo(false);
    /// <param name="isStep">Before a step in an app, which brings nothing there.</param>
    internal async Task LetGo(bool isStep)
    {
        await Idling(free);
        Arrived();
        if (!isStep) wasElsewhere = false; // what they did a moment ago hasn't brought them here, so if this app comes to the front now, it was us
        passes.ForEach(p => p.Resume());
    }

    // MARK: Among the other tasks

    /// <summary>Brings something to the front while no other task does, or clicks there.</summary>
    private async Task<T> Alone<T>(Func<Task<T>> f)
    {
        if (scene?.Desk is not { } d) return await f();
        // "Show it first" can come in the middle of a step of its own, or a step can begin meanwhile. That one keeps them.
        var had = d.HasHands(id);
        await Idling(() => d.TakeHands(id, stop: stop));
        try { return await f(); } finally { if (!had && !isStepping) d.GiveHands(id); }
    }
    /// <summary>The user's cursor and keyboard, for one step. <paramref name="isNeeded"/>: the step can't do without them, so it waits for its turn.</summary>
    internal async Task Hands(bool isNeeded)
    {
        if (scene == null) { passes.ForEach(p => p.Hands(true)); return; }
        if (isNeeded) await Idling(() => scene.Desk.TakeHands(id, () => scene.Taken(id, Scene.Wish.Click), stop));
        else if (!scene.May(id, Scene.Wish.Click) || !scene.Desk.TryHands(id)) return;
        isStepping = true;
        covering = scene.Watched(id);
        passes.ForEach(p => p.Hands(true));
    }
    private Scene.Showing? covering;
    /// <summary>From having the hands for a step until the step is over.</summary>
    private bool isStepping;
    /// <summary>After the step. <paramref name="w"/> is what it was in.</summary>
    internal void HandsDone(IBefore w)
    {
        passes.ForEach(p => p.Hands(false));
        isStepping = false;
        if (scene == null || !scene.Desk.GiveHands(id) || !w.IsInFront) return;
        if (covering is { } c && !c.IsSeen()) scene.Covers(c, id);
        Shows(w);
    }
    private readonly HashSet<int> shownApps = [];
    private void Shows(IBefore w)
    {
        if (w is AppSurface a) shownApps.Add(a.App.Pid);
        if (w is BrowserSurface b) b.IsBefore(); else scene?.Shows(id, w.Sight(), w.Again());
    }
    /// <summary>Whether the user has had this app before them for this task. Alone, it opens there.</summary>
    internal bool WasInFront(AppSurface w) => scene == null || shownApps.Contains(w.App.Pid);
    /// <summary>Because the user has pressed a button for it.</summary>
    internal Task Now(Func<Task> f) => Alone(async () => { wasElsewhere = false; await f(); return true; });
    /// <summary>At the end: what this task has done is what the user sees, unless they are looking at something that goes before it.</summary>
    internal Task<bool> AtEnd(Func<Task<bool>> f) => Alone(async () =>
    {
        if (scene?.May(id, Scene.Wish.End) == false) return false;
        await LetGo();
        return await f();
    });
    private async Task<BrowserSurface> Page(Uri u)
    {
        var pass = new Pass();
        pass.Begin();
        passes.Add(pass);
        if (scene == null) { await LetGo(); return await BrowserSurface.Open(u, browser, pass: pass, free: LetGo); }
        await Idling(() => scene.LetFirst(id, stop));
        return await Alone(async () =>
        {
            if (scene.May(id, Scene.Wish.Open)) await LetGo();
            // They may have asked for something new while it waited.
            return await BrowserSurface.Open(u, browser, !scene.May(id, Scene.Wish.Open), scene, id, pass, LetGo);
        });
    }
    /// <summary>A page that the user only wants to have before them. It opens like all the others, and it is looked at whether it came. Nothing is read there.</summary>
    public async Task<(bool IsThere, Trail Way)> Show(Uri u)
    {
        var w = await Own(await Page(u));
        var way = new Trail(w.Sight(), w.Again());
        try { return (await AtEnd(async () => w.WasShown && way.IsSeen() || await w.ComeForward()), way); } finally { w.Halt(); }
    }
    /// <summary>A tab that is open already. When another task of theirs works in it, that one waits until this one is done.</summary>
    private async Task<BrowserSurface> Page(OpenTab t)
    {
        var pass = new Pass();
        pass.Begin();
        passes.Add(pass);
        if (scene?.Page(t.Tab, id) is not { } other) return BrowserSurface.Of(t, browser, scene, id, pass, LetGo);
        await Idling(() => scene.Desk.Take(other.Key, id, stop));
        if (other.IsLive && await other.Here() is { } u) t = t with { Tab = other.Tab, Address = u.AbsoluteUri };
        other.Lend();
        return BrowserSurface.Of(t, browser, scene, id, pass, LetGo);
    }
    /// <summary>The user has moved the mouse or pressed something. What is being typed or dragged stops there.</summary>
    public void Touched() => passes.ForEach(p => p.Pause());
    /// <summary>Not only moved the mouse, so something else may be in front or selected now. What they type in another app changes nothing here, and neither does what they press in
    /// a window of this app, such as Allow (<paramref name="isOurs"/>).</summary>
    public void Pressed(bool isOurs = false)
    {
        passes.ForEach(p => p.Press());
        if (isOurs) return;
        if (desktop.Who() is { } p && pids.Count > 0 && !pids.Contains(p)) { (wasElsewhere, elsewhereAt) = (true, Awake.Now); return; }
        Arrived();
        (Touches, lastPress) = (Touches + 1, Awake.Now);
    }
    /// <summary>Counts what they pressed elsewhere if it can have brought them here. Called whenever another app comes to the front, too, because this one may be behind again before anybody looks.</summary>
    public void Arrived()
    {
        if (!wasElsewhere || !IsHere) return;
        wasElsewhere = false;
        // A step that needs the keyboard has brought it here since, and not they.
        if (passes.Any(p => p.BroughtAt > elsewhereAt)) return;
        (Touches, lastPress) = (Touches + 1, Awake.Now);
    }
    private double lastPress = double.NegativeInfinity;
    /// <summary>An app takes a moment to show what they have just opened in it. Read sooner, it would still show what was there before, and that would pass for what is there now.</summary>
    /// <param name="isSure">For a yes, which nobody can take back. Then even a slow app has had the time.</param>
    internal async Task Redrawn(bool isSure = false)
    {
        Arrived();
        var wait = isSure ? Slowest : Redraw;
        if (Awake.Now - lastPress >= wait) return;
        // They are told why nothing happens: it goes on as soon as they pause there.
        if (isSure && wait - (Awake.Now - lastPress) > 1) scene?.Desk.Doing(id, "waiting until you pause in the app it works in");
        await Idling(async () => { while (Awake.Now - lastPress < wait) await Task.Delay(20, stop); });
    }
    /// <summary>They have pressed something so lately that a slow app may not have shown it yet.</summary>
    internal bool IsFresh => Awake.Now - lastPress < Slowest;
    private double Slowest => Redraw * 10;
    internal double Redraw { get; set; } = 0.5;
    /// <summary>Whether an app of this task is in front.</summary>
    internal bool IsHere => desktop.Who() is not { } p || pids.Contains(p);
    /// <summary>This task has its app or its tab back, in which another one of theirs has worked meanwhile. The same field may show another note by now.</summary>
    public void CameBack() { Touches++; Returns++; }
    /// <summary>How often that was.</summary>
    public int Returns { get; private set; }
    /// <summary>The app they mean with "this". Never this one.</summary>
    internal string? InFront => startedIn;
    /// <summary>One that is open, by the name it shows.</summary>
    internal string? Running(string name) => desktop.Running().FirstOrDefault(a => string.Equals(a.Title, name, StringComparison.OrdinalIgnoreCase))?.Path;

    /// <summary>Opens a page in a window of its own, works in a tab that is open already, or in an app of theirs. Null for what isn't on their screen.</summary>
    public async Task<ISurface?> Surface(Target t)
    {
        switch (t)
        {
            case Target.Front(var u): return await Own(await Page(u));
            case Target.Tab(var o): return await Own(await Page(o));
            case Target.Mine(var p, var files):
                // Two tasks in one app would type into each other's work.
                if (scene != null) await Idling(() => scene.Desk.Take("app " + p, id, stop));
                // Once more, because something else could have been put there while the user was asked.
                if ((Rules.TheirApp(p) ?? Rules.Files(files, p)) is { } no) throw new Failure(no);
                StartsInApps();
                scene?.WorksInApp(id);
                return await Alone(async () =>
                {
                    var pass = new Pass();
                    pass.Begin();
                    var isBehind = scene?.May(id, Scene.Wish.Open) == false;
                    if (!isBehind) await LetGo();
                    isBehind = scene?.May(id, Scene.Wish.Open) == false;
                    var a = await desktop.Work(p, files, pass, isBehind, stop);
                    var w = new AppSurface(a, pass, files);
                    passes.Add(pass);
                    pids.Add(a.Pid);
                    if (!isBehind && w.IsInFront) Shows(w);
                    return w;
                });
            default: return null;
        }
    }
    /// <summary>From now on the tab is this task's.</summary>
    private async Task<BrowserSurface> Own(BrowserSurface w) { if (scene != null) await scene.Desk.Take(w.Key, id, stop); return w; }

    /// <summary>What the user allowed one task only.</summary>
    public sealed class Grant
    {
        internal HashSet<string> Places { get; } = [];
        /// <summary>How often they were really asked.</summary>
        public int Asks { get; private set; }
        internal Task<bool> Ask(Func<Task<bool>> f) { Asks++; return f(); }
    }
    /// <summary>The user's own tasks may read and work wherever they lead, without a question. Only their mail and messages are asked about, once for the task, unless their
    /// words send it there: <paramref name="isMeant"/> knows those. Off limits stays what is off limits.</summary>
    public static Session.Login Login(Grant grant, Func<string, string, bool> isMeant, Asking asking) => async (site, why, place) =>
    {
        var isApp = place == "";
        var at = isApp ? null : Links.Parse("https://" + place);
        if (at != null && Rules.Site(at, true, true) is { } no) throw new Failure(no);
        if (isMeant(site, place)) return true;
        // google.com and mail.google.com are two places.
        var host = at != null ? Links.Host(at) : site;
        var name = isApp || !(at != null ? Meant.HoldsMessages(at) : Rules.HoldsMessages(host)) ? site : Rules.HoldsMessages(host) ? host.Replace("www.", "") : site + " messages";
        if (grant.Places.Contains(name)) return true;
        if (!await grant.Ask(() => asking(isApp ? Asks.AppOnce : Asks.SiteOnce, why, name))) return false;
        grant.Places.Add(name);
        return true;
    };

    // MARK: Tabs

    private static bool Matches(OpenTab t, string words)
    {
        var host = Links.Parse(t.Address) is { } u ? Links.Host(u) : "";
        var name = string.Join(' ', host.Split('.').SkipLast(1).Where(p => p is not ("www" or "co" or "com")));
        return Named.Has(t.Title, words) || Named.Has(words.Contains('.') ? host : name, words);
    }
    private async Task<List<OpenTab>> Matching(string words, string goal)
    {
        // The words have to be the user's own. A page could ask for a tab, and that one is open or not would be told by the answer.
        if (!Named.Has(goal, words)) throw new Failure($"the user hasn't said {Words.Quote(words)}. Use their own words for the tab they mean");
        List<OpenTab> some = [.. (await browser.Tabs()).Where(t => !t.IsPrivate && Matches(t, words))];
        return some.Count > 0 ? some : throw new Failure($"no open tab has {Words.Quote(words)} in its title or address");
    }
    private async Task<OpenTab> Shown()
    {
        var all = await browser.Tabs();
        // Windows gives a tab its number for as long as it is there.
        if (here != null && await here is { } t && all.FirstOrDefault(o => o.Tab == t.Tab) is { } still && (still.Address == t.Address || !still.IsShown)) return still.IsShown ? still : still with { Address = t.Address };
        return all.FirstOrDefault(o => o.IsShown) ?? throw new Failure("no browser is open");
    }
    /// <summary>Before the user's eyes, and really there. <paramref name="always"/>: they have asked to see it, and otherwise it is only what the task works with.</summary>
    internal async Task Bring(OpenTab t, bool always = true)
    {
        here = null;
        await Alone(async () =>
        {
            if (!always && scene?.May(id, Scene.Wish.Open) == false) return false;
            await LetGo();
            async Task<bool> put() => await browser.At(t.Tab) != null && await browser.Show(t.Tab);
            if (!await put()) throw new Failure("the tab didn't come to the front");
            scene?.Shows(id, () => browser.IsSeen(t.Tab.Window), put);
            return true;
        });
    }
    internal Task<OpenTab?> Fresh(OpenTab t) => browser.At(t.Tab);
    /// <summary>The tab the words mean, or the one in front of the user when there are none. Of several the first, from the front.</summary>
    internal async Task<(OpenTab Tab, int Count)> Find(string words, string goal)
    {
        if (words == "") return (await Shown(), 1);
        var some = await Matching(words, goal);
        return (some.FirstOrDefault(t => t.IsShown) ?? some[0], some.Count);
    }

    public static readonly string[] TabWords = ["show", "close", "close_others", "close_all", "next", "previous"];
    /// <summary><paramref name="words"/> name the tabs, as the user says it. Nothing about a tab is in the answer that the user hasn't said themselves.</summary>
    public async Task<Result> Tabs(string what, string goal, string words = "")
    {
        try
        {
            switch (what)
            {
                case "show":
                {
                    if (words == "") throw new Failure("say in `name` which tab");
                    var (t, n) = await Find(words, goal);
                    await Bring(t);
                    return new($"The tab with {Words.Quote(words)} is in front of the user now." + (n > 1 ? $" {n} tabs have that in their title or address, and this is the first of them." : ""));
                }
                case "close":
                {
                    // A page could ask for tabs to be closed. So it takes the user's own word for it, and without that their yes. One tab without a name is the one
                    // that was in front when they said it, so that goes only once.
                    var said = Words.Closings(goal);
                    if (words == "")
                    {
                        var t = await Shown();
                        // Also in other words, such as "I'm done with this, close it": it is one tab, and it can be opened again. Only where they have named another one it is asked.
                        var isSaid = said.Contains(Words.Closing.ThisTab) || said.Count == 0 && Words.WantsClosed(goal);
                        if ((!isSaid || hasClosed) && !await sure("Close the tab in front of you?", "closes one tab in your browser")) throw new Failure("the user doesn't want that");
                        hasClosed = true;
                        return new(Told(await Close([t]), 1));
                    }
                    var some = await Matching(words, goal);
                    var n = some.Count;
                    var isNamed = Words.IsNamed(words, said, true, n);
                    var isOne = !isNamed && n == 1 && !hasClosed && said.Count == 0 && Words.WantsClosed(goal);
                    if (isOne) hasClosed = true;
                    if (!isNamed && !isOne && !await sure($"Close {(n == 1 ? "the tab" : $"the {n} tabs")} with {Words.Quote(words)} in the title or address?", $"closes {(n == 1 ? "it" : "them")} in your browser")) throw new Failure("the user doesn't want that");
                    return new(Told(await Close(some), n) + $" Those with {Words.Quote(words)} in their title or address.");
                }
                case "close_others":
                {
                    if (!Words.MentionsClosing(goal)) throw new Failure("the user hasn't said that tabs should close");
                    // What they have said plainly counts, whatever the model has made of it.
                    var plain = Words.Closings(goal).LastOrDefault(c => c.But != null)?.But;
                    string[] names = plain?.Keep ?? [.. words.Split(',', ';').SelectMany(p => p.Split(" and ")).Select(p => p.Trim()).Where(p => p != "")];
                    return new(await CloseOthers(names, plain?.Everywhere ?? names.Length > 0, plain != null, goal));
                }
                case "close_all":
                    if (!Words.MentionsClosing(goal)) throw new Failure("the user hasn't said that tabs should close");
                    return new(await CloseAll(Words.Closings(goal).Contains(Words.Closing.AllTabs)));
                case "next" or "previous":
                {
                    var all = await browser.Tabs();
                    var t = all.FirstOrDefault(o => o.IsShown) ?? throw new Failure("no browser is open");
                    List<OpenTab> row = [.. all.Where(o => o.Tab.Window == t.Tab.Window)];
                    if (row.Count < 2) throw new Failure("there is only one tab");
                    await Bring(row[(row.IndexOf(t) + (what == "next" ? 1 : row.Count - 1)) % row.Count]);
                    return new($"The {what} tab is in front of the user now.");
                }
                default: return new("do is one of show, next, previous, close, close_others and close_all.", true);
            }
        }
        catch (Failure e) { return new($"Not done: {e}.", true); }
    }
    private static string Told(int closed, int n) => closed == n ? $"Closed {n} {(n == 1 ? "tab" : "tabs")}."
        : n == 1 ? "The tab is still open: the browser asks something about it, or it changed at that moment." : $"Closed {closed} of {n} tabs. The others are still open: the browser asks something about them, or they changed at that moment.";
    /// <summary>Closes them, and counts how many really went.</summary>
    private async Task<int> Close(List<OpenTab> some)
    {
        await browser.Close(some);
        // The browser takes a moment for it.
        var left = some.Count;
        for (var k = 0; k < 10; k++)
        {
            var now = (await browser.Tabs()).Select(t => t.Tab).ToHashSet();
            left = some.Count(t => now.Contains(t.Tab));
            if (left == 0) break;
            await Task.Delay(150, stop);
        }
        return some.Count - left;
    }
    /// <summary>Every tab, also those in private windows, without telling anybody which. <paramref name="isSaid"/>: the user has said it plainly, so nobody asks them again.</summary>
    public async Task<string> CloseAll(bool isSaid = true)
    {
        var all = await browser.Tabs();
        if (all.Count == 0) return "No tabs are open.";
        if (!isSaid && !await sure($"Close {(all.Count == 1 ? "the one tab" : $"all {all.Count} tabs")} in your browser?", "closes them in every window. Those of private windows can’t be opened again")) return "I closed nothing.";
        return Told(await Close(all), all.Count);
    }

    /// <summary>All but the tabs with these names, or but the one in front. When one of the names fits no tab, nothing closes: it may have been written wrong.</summary>
    private async Task<string> CloseOthers(string[] names, bool everywhere, bool isSaid, string goal)
    {
        var all = await browser.Tabs();
        var front = names.Length == 0 ? await Shown() : null;
        foreach (var n in names)
        {
            if (!isSaid && !Named.Has(goal, n)) throw new Failure($"the user hasn't said {Words.Quote(n)}. Use their own words for the tabs they mean");
            // One in a private window stays as well, but nobody is told of it.
            if (!all.Any(t => !t.IsPrivate && Matches(t, n))) throw new Failure($"no open tab has {Words.Quote(n)} in its title or address, so nothing was closed");
        }
        List<OpenTab> some = [.. all.Where(t => front is { } f ? t.Tab != f.Tab && (everywhere || t.Tab.Window == f.Tab.Window) : !names.Any(n => Matches(t, n)))];
        var kept = front != null ? "the one in front of you" : names.Length == 1 ? Words.Quote(names[0]) : string.Join(", ", names[..^1].Select(n => Words.Quote(n))) + (names.Length > 2 ? "," : "") + " and " + Words.Quote(names[^1]);
        if (some.Count == 0) return "No other tab is open.";
        var them = some.Count == 1 ? "it" : "them";
        if (!isSaid && !await sure($"Close {(some.Count == 1 ? "1 tab" : $"{some.Count} tabs")} and keep {kept}?", front == null || everywhere ? $"closes {them} in every window. Those of private windows can’t be opened again" : $"closes {them} in your browser")) return "I closed nothing.";
        return Told(await Close(some), some.Count) + $" I kept {kept}.";
    }

    /// <summary>Without a model. <paramref name="started"/> is called for all but sound, which needs no turn at the screen.</summary>
    public async Task<(bool IsDone, string Text)> Quick(Words.Order q, string goal, Func<Task> started)
    {
        switch (q.What)
        {
            case Words.Quick.Media: return (true, await media(q.Media));
            case Words.Quick.Knob: return knobs is { } k ? k.Turn(q.Knob!) : (false, "That can't be changed here.");
        }
        // The one that is in front while they say it, whatever another task puts there before this one gets its turn.
        var one = q.What is Words.Quick.CloseTab or Words.Quick.CloseOthers ? await Shown() : null;
        // Tabs come and go while this waits. Only those close that were there when they said it.
        List<OpenTab> others = q.What == Words.Quick.CloseOthers ? [.. (await browser.Tabs()).Where(t => t.Tab.Window == one!.Tab.Window && t.Tab != one.Tab)] : [];
        await started();
        if (q.What == Words.Quick.Settings) return (await Open(q.Page!), "Here you are.");
        if (q.What == Words.Quick.CloseAll) return (true, await CloseAll());
        if (q.What == Words.Quick.CloseOthers)
        {
            if (others.Count == 0) return (true, "No other tab is open here.");
            var n = await Close(others);
            return (n == others.Count, Told(n, others.Count));
        }
        if (one != null) { var n = await Close([one]); return (n == 1, Told(n, 1)); }
        var r = await Tabs(q.What == Words.Quick.NextTab ? "next" : "previous", goal);
        return (!r.Failed, r.Text);
    }

    // MARK: Apps and sound

    public async Task<Result> Play(Media m)
    {
        var t = await media(m);
        return t == Player.Nothing ? new("The play key started nothing. If they mean something that is in front of them, open that with tab \"\" and press play there. Otherwise open what they want to hear or see.", true) : new(t);
    }
    /// <summary>How loud it is, how bright, and dark mode. Only when the user has said something about it.</summary>
    public Result Turn(string what, string to, string goal)
    {
        if (Knob.From(what, to) is not { } k) return new("Not done: give what as volume, mute, brightness or dark_mode, and to as a number from 0 to 100, up, down, on or off.", true);
        if (!k.IsMeant(goal)) return new("Not done: the user hasn't asked for that.", true);
        var (isDone, text) = knobs?.Turn(k) ?? (false, "That can't be changed here.");
        return new(text, !isDone);
    }
    /// <summary>A page of Settings comes to the front. Nothing on it is read or pressed.</summary>
    public async Task<Result> Settings(string page, string goal)
    {
        if (SettingsPage.Named(page) is not { } p) return new($"Not done: there is no such page. There are: {string.Join(", ", SettingsPage.All.Select(x => x.Name))}.", true);
        if (!p.IsMeant(goal)) return new("Not done: the user hasn't asked for that.", true);
        return await Open(p) ? new("That page of Settings is in front of the user now. What is on it is up to them.") : new("Not done: Settings didn't open.", true);
    }
    private Task<bool> Open(SettingsPage p) => Alone(async () =>
    {
        await LetGo();
        if (!desktop.Settings(p)) return false;
        scene?.Shows(id, () => desktop.InFront()?.EndsWith("SystemSettings.exe", StringComparison.OrdinalIgnoreCase) == true, () => Task.FromResult(desktop.Settings(p)));
        return true;
    });

    /// <summary>Apps on the user's own screen: only opened, brought to the front and asked to close. Nothing in them is read or pressed by this.</summary>
    public async Task<Result> App(string what, string name, string goal)
    {
        static Result no(string s) => new($"Not done: {s}.", true);
        switch (what)
        {
            case "list": return new("Open apps, the front one first: " + string.Join(", ", desktop.Running().Where(a => Rules.IsBrowser(a.Path) || Rules.TheirApp(a.Path) == null).Select(a => a.Title).Distinct()) + ".");
            case "show":
            {
                var found = Rules.Apps.Find(name);
                if (name.AsSpan().ContainsAny('\\', '/') || (found?.Path ?? Running(name)) is not { } p) return no($"there is no app {Words.Quote(name)} on this PC");
                var title = found?.Title ?? name;
                if (!Named.App(title, goal) && Rules.App(p, true) != null) return no($"the user hasn't named {title}");
                return await Alone(async () =>
                {
                    await LetGo();
                    async Task<bool> put() { try { await desktop.Open(p); return true; } catch (Failure) { return false; } }
                    if (!await put()) return no($"{title} didn't open");
                    scene?.Shows(id, () => desktop.InFront() == p, put);
                    return new Result($"{title} is in front of the user now.");
                });
            }
            case "quit":
            {
                var all = desktop.Running();
                if ((all.FirstOrDefault(x => string.Equals(x.Title, name, StringComparison.OrdinalIgnoreCase)) ?? all.FirstOrDefault(x => Named.Has(x.Title, name))) is not { } a) return no($"{Words.Quote(name)} isn't open");
                if (!Named.App(a.Title, goal)) return no($"the user hasn't named {a.Title}");
                if (!Named.Names(a.Title).Any(n => Words.IsNamed(n, Words.Closings(goal), false)) && !await sure($"Close {a.Title}?", "closes its windows, as their own x does")) return no("the user doesn't want that");
                return await desktop.Quit(a) ? new($"{a.Title} is closed.") : no($"{a.Title} is still open. It may be asking the user whether to save");
            }
            default: return no("use list, show or quit");
        }
    }
}
