namespace Understudy;

/// <summary>The user's own mouse and keyboard. What programs send doesn't count, and nothing of what is typed is kept.</summary>
public interface IHands
{
    /// <summary>Listens only while somebody needs it.</summary>
    void Listen(bool isOn);
    /// <summary>They moved the mouse or pressed something, within that moment. A click, a scroll or a key comes as <see cref="Pressed"/> first, which says whether it was in a window
    /// of this app or its shortcut. <see cref="Ended"/>: Esc twice.</summary>
    Action Touched { set; }
    Action<bool> Pressed { set; }
    Action Ended { set; }
    /// <summary>Another program has come to the front.</summary>
    Action Arrived { set; }
    /// <summary>Seconds since they pressed something, and since they used the mouse or keyboard at all.</summary>
    double SincePressed { get; }
    double Away { get; }
    /// <summary>A button of the mouse or a key is down.</summary>
    bool IsDown { get; }
}
/// <summary>Everything that is Windows. Tests have one that only pretends.</summary>
public interface IPlatform
{
    IBrowser Browser { get; }
    IDesktop Desktop { get; }
    IKnobs Knobs { get; }
    IHands Hands { get; }
    Task<string> Play(Media m);
    /// <summary>Whether nothing is playing.</summary>
    Task<bool> IsSilent();
    /// <summary>A page out of sight that is signed in nowhere.</summary>
    Task<ISurface> Hidden(Uri u, bool askedByUser, CancellationToken stop);
    /// <summary>Opens a page in the user's browser without looking whether it came.</summary>
    Task<bool> InBrowser(Uri u);
    /// <summary>The user's key for Claude.</summary>
    string? Key();
    bool IsLocked { get; }
    /// <summary>A video, a presentation or a game keeps the display awake.</summary>
    bool IsPlaying { get; }
    /// <summary>A task is about to come.</summary>
    void GetReady();
}

/// <summary>Everything behind the app: the queue, the user's screen and what agents ask for. It shows nothing by itself.</summary>
public sealed class Engine
{
    private readonly IPlatform pc;
    private readonly string settingsFile;
    private Settings settings;
    public Settings Settings
    {
        get => settings;
        set { if (settings == value) return; settings = value; value.Save(settingsFile); Purse.Limit(value.MonthLimit, value.DayLimit); Meant.Add(value.Names); }
    }
    public Purse Purse { get; }
    public Desk Desk { get; }
    public Commands Commands { get; }
    /// <summary>What the user's tasks have put before them.</summary>
    public Scene Scene { get; }
    private readonly Func<string?, Purse, Claude> connect;
    private Claude? claude;
    private DateTime? began, touchedAt;
    private int? watched;
    /// <summary>Tasks of the user's own that work in front of them, and what their hand stops there for a moment.</summary>
    private readonly Dictionary<int, Front> fronts = [];

    /// <param name="folder">Where the list of tasks, the settings and the spending are.</param>
    /// <param name="connect">For tests: another way to Claude.</param>
    public Engine(IPlatform pc, string folder, Func<string?, Purse, Claude>? connect = null)
    {
        (this.pc, this.connect) = (pc, connect ?? ((key, purse) => new Claude(key, purse)));
        string file(string n) => System.IO.Path.Combine(folder, n);
        settingsFile = file("settings.json");
        settings = Settings.Load(settingsFile);
        Meant.Add(settings.Names);
        Purse = new Purse(file("spending.json"), settings.MonthLimit, settings.DayLimit);
        Desk = new Desk(file("tasks.json"), Work, away: () => pc.Hands.Away, locked: () => pc.IsLocked);
        Scene = new Scene(Desk);
        Commands = new Commands(Desk, () => Settings.AgentsMayUse, Surface, asking =>
        {
            // For as long as this agent is there. It is asked again the next time.
            HashSet<string> given = [], refused = [];
            return async (site, why, place) =>
            {
                if (place != "") throw new Failure("no login of the user can be used here yet. If the task needs one, say so and finish: they have to do that part themselves");
                if (given.Contains(site)) return true;
                if (refused.Contains(site)) return false;
                var yes = await asking(Asks.AppOnce, why, site);
                (yes ? given : refused).Add(site);
                return yes;
            };
        });
        Desk.IsWatched = () => watched != null;
        Desk.MayWhileAway = () => Settings.WhileAway;
        Desk.IsPlaying = () => pc.IsPlaying;
        Desk.IsFront = IsInFront;
        // A task of the user's goes before an agent's turn at the screen, which goes on afterwards.
        Desk.TurnMoved = isAside => { if (isAside) Commands.Pause(true); else GoOn(); };
        pc.Hands.Touched = Touched;
        pc.Hands.Pressed = isOurs => { foreach (var f in fronts.Values) f.Pressed(isOurs); };
        pc.Hands.Arrived = () => { foreach (var f in fronts.Values) f.Arrived(); };
        pc.Hands.Ended = () =>
        {
            if (Desk.Turn != null) TakeBack();
            // Esc twice ends everything that is at work in front of them.
            Desk.Stop([.. Desk.Jobs.Where(j => !j.IsOver && j.Started != null && IsInFront(j)).Select(j => j.Id)]);
        };
    }

    // MARK: The user's hand

    /// <summary>The user's mouse and keys stop an agent that has their screen, at once, also when they are only on the way to the pill.</summary>
    private void Touched()
    {
        foreach (var f in fronts.Values) f.Touched();
        if (Desk.Turn is not { IsPaused: false } t) return;
        if (t.WhileAway) { Desk.EndTurn(t.Id, "the user is back"); return; }
        // In the first moment it is the hand that pressed Allow.
        if (began is not { } b || DateTime.UtcNow - b < TimeSpan.FromSeconds(1.5)) return;
        touchedAt = DateTime.UtcNow;
        Commands.Pause(true);
        Desk.PauseTurn();
    }
    /// <summary>The way to the pill has paused the turn. A yes to what this agent asks there lets it go on, unless the user had it paused before.</summary>
    private void Answered(Question q) { if (Desk.Turn is { IsPaused: true } t && q.Kind is Asks.Approve or Asks.AppOnce && q.Owner != "" && q.Owner == t.Owner && touchedAt > q.At) GoOn(); }
    /// <summary>Nothing more is pressed from here on, also not until the agent has heard of it.</summary>
    public void TakeBack() { Commands.Pause(true); Desk.TakeBack(); }
    public void GoOn()
    {
        if (Desk.IsTurnAside) { Desk.ResumeTurn(); return; } // once the user's own task is done
        began = DateTime.UtcNow;
        Commands.Pause(false);
        Desk.ResumeTurn();
    }
    /// <summary>Listens only while somebody has the screen, or while a task of the user's works in front of them. Called when anything at the desk changes.</summary>
    public void WatchScreen()
    {
        if (Desk.Turn?.Id != watched) (watched, began) = (Desk.Turn?.Id, DateTime.UtcNow);
        pc.Hands.Listen(watched != null || fronts.Count > 0);
    }
    /// <summary>The key that has sent a task isn't one that they are busy with.</summary>
    private bool IsHandBusy => pc.Hands.SincePressed < Math.Min(0.8, (DateTime.UtcNow - sentAt).TotalSeconds - 0.1) || pc.Hands.IsDown;
    private DateTime sentAt = DateTime.MinValue;

    // MARK: What the user asks for

    /// <summary>What the user has typed begins at once, unless they have put it off themselves.</summary>
    public int Typed(string text)
    {
        sentAt = DateTime.UtcNow;
        if (Words.IsGoOn(text) && Desk.LastCut is { } cut && Desk.Further(cut) is { } more) return more.Id;
        var later = Words.Later(text);
        return Desk.Add(later ?? text, "You", true, later: later != null).Id;
    }
    /// <summary>What was typed in the box: a new task, something for one that is at work, "open it", or "stop", which nobody has to understand first.</summary>
    public void Entered(string text, int? task = null)
    {
        if (Words.IsStop(text)) { if (task is { } t) Desk.Stop(t); else StopWork(); return; }
        if (task == null && Words.IsOpenIt(text) && Desk.Jobs.Where(j => j.ByUser && j.IsOver && j.State != JobState.Stopped).MaxBy(j => j.Ended ?? j.Created) is { } last && HasWaiting(last)) { Visit(last.Id); return; }
        if (task is not { } i || !Desk.Tell(i, text)) Typed(text);
    }
    /// <summary>The box is open, so a task is about to come. What takes a moment before the first step is done meanwhile.</summary>
    public void GetReady() { try { Connect().Warm(); } catch (Failure) { } pc.GetReady(); }
    /// <summary>The key is read once, when the first task comes.</summary>
    private Claude Connect() => claude ??= connect(pc.Key(), Purse);
    /// <summary>Whether Anthropic has taken the key that is saved, and null as long as nobody has asked.</summary>
    public bool? KeyWorks { get; private set; }
    /// <summary>What the user has to know about their key: why it wasn't saved, or why nobody can say whether it works.</summary>
    public string KeyProblem { get; private set; } = "";
    private const string unreachable = "Anthropic can’t be reached right now.";
    /// <summary>What was pasted as a key goes to the place where Windows keeps it, unless Anthropic says no to it. Without internet it is saved all the same, and the first task shows it.</summary>
    /// <param name="save">Says whether it could be saved.</param>
    /// <returns>The key, once it is saved.</returns>
    public async Task<string?> TakeKey(string pasted, Func<string, bool> save)
    {
        if (Claude.Cleaned(pasted) is not { } key) { KeyProblem = "That doesn’t look like a key of Anthropic’s. It begins with sk-ant- and has no spaces in it."; return null; }
        bool? works = null;
        try { using var once = connect(key, Purse); works = await once.IsAccepted(); } catch (Exception e) when (e is Failure or HttpRequestException or OperationCanceledException) { }
        if (works == false) { KeyProblem = "Anthropic doesn’t accept this key. Copy it once more, or make a new one."; return null; }
        if (!save(key)) { KeyProblem = "Windows couldn’t save the key. Try it once more."; return null; }
        (claude, KeyWorks, KeyProblem) = (null, works, "");
        return key;
    }
    /// <summary>The user has taken their key away.</summary>
    public void ForgetKey() => (claude, KeyWorks, KeyProblem) = (null, null, "");
    /// <summary>Whether Anthropic takes the key that is saved. It costs nothing.</summary>
    public async Task CheckKey()
    {
        try { (KeyWorks, KeyProblem) = (await Connect().IsAccepted(), ""); }
        catch (Exception e) when (e is Failure or HttpRequestException or OperationCanceledException) { (KeyWorks, KeyProblem) = (null, e is Failure ? e.Message : unreachable); }
    }
    /// <summary>What else they have asked for lately, so that a misspelled name is still understood.</summary>
    private List<string> Earlier(Job j)
    {
        var same = Desk.Before(j.Id).Select(b => b.Id).ToHashSet();
        return [.. Desk.Jobs.Where(o => o.ByUser && o.Id < j.Id && !same.Contains(o.Id) && j.Created - o.Created < TimeSpan.FromHours(3)).TakeLast(5).Select(o => o.Wish)];
    }
    /// <summary>Whether this task is done in front of the user.</summary>
    public bool IsInFront(Job j) => Settings.Front && j.ByUser && j.Background != true;

    private Front Front(Job j, CancellationToken stop)
    {
        Front.Waiting turn(Asks kind, string doing, string text) => (site, isThrough) => { Desk.Doing(j.Id, doing); return Desk.Ask(kind, Home.Name, text, site, j.Id, until: isThrough, stop: stop); };
        async Task free()
        {
            for (double? since = null; IsHandBusy; await Task.Delay(100, stop))
            {
                since ??= Awake.Now;
                if (Awake.Now - since > 1) Desk.Doing(j.Id, "waiting until you let go of the mouse and keyboard");
                await Desk.Gate(j.Id, stop);
            }
        }
        return new Front(pc.Browser, pc.Desktop, pc.Play, turn(Asks.YourTurn, "waiting for you to sign in", "I’ll go on once you’re in."), (q, d) => Desk.Ask(Asks.Approve, Home.Name, q, d, j.Id, stop: stop), () => IsHandBusy, free, Scene, j.Id, pc.Knobs,
            turn(Asks.Prove, "waiting for you", "I’ll go on once it lets you through."), stop) { IsSilent = pc.IsSilent };
    }
    private async Task<ISurface> Surface(Target t, Pass pass, CancellationToken stop)
    {
        switch (t)
        {
            case Target.Page(var u): return await pc.Hidden(u, false, stop);
            case Target.App(var path, var files):
                // Once more, because something else could have been put in this place while the user was asked.
                if ((Rules.App(path, false) ?? Rules.TheirApp(path) ?? Rules.Files(files, path)) is { } no) throw new Failure(no);
                return new AppSurface(await pc.Desktop.Work(path, files, pass, false, stop), pass, files);
            default: throw new Failure("only the user's own tasks work on their screen");
        }
    }

    /// <summary>Those that ended behind what the user is looking at, with the way to bring their page or app to the front. They have a button for it.</summary>
    private readonly Dictionary<int, Trail> behind = [];
    /// <summary>The same for those that are still at work.</summary>
    private readonly Dictionary<int, Func<Task>> working = [];
    private static string Bare(Uri u) => Links.Host(u) is { Length: > 0 } h ? (h.StartsWith("www.") ? h[4..] : h) + (u.IsDefaultPort ? "" : $":{u.Port}") : "The page";

    /// <summary>What needs no model: "pause", "close all tabs". Null when that did nothing and more is needed: "play this video" on a page where nothing has played yet.</summary>
    private async Task<Finish?> Quick(Words.Order q, Job j, CancellationToken stop)
    {
        try
        {
            var (isDone, text) = await Front(j, stop).Quick(q, j.Goal, async () =>
            {
                Desk.InFront(j.Id);
                await Desk.TakeHands(j.Id, stop: stop);
                Desk.Doing(j.Id, q.What switch { Words.Quick.CloseAll or Words.Quick.CloseOthers or Words.Quick.CloseTab => "closing tabs", Words.Quick.NextTab or Words.Quick.PreviousTab => "switching to a tab", _ => "opening Settings" });
            });
            if (text == Player.Nothing) return null;
            await Scene.Ended(j.Id);
            return new(isDone ? JobState.Done : JobState.Failed, text, Log: ["done without a model"]);
        }
        catch (OperationCanceledException) { return new(JobState.Stopped, "Stopped."); }
        catch (Withdrawn) { return null; }
        catch (Exception e) when (e is Failure or Busy or Understudy.Quit) { return new(JobState.Failed, Words.WhyNot(e.Message)); }
        finally { Scene.Left(j.Id); }
    }
    /// <summary>"Open YouTube", "open Blender": nothing but a name, so no model has to look at it. Null when that isn't for here or didn't work, and then the model does it.</summary>
    private async Task<Finish?> Open(OnlyNamed n, Job j, CancellationToken stop)
    {
        var isFront = IsInFront(j);
        if (j.Background == true || !isFront && n.Page == null) return null;
        Desk.InFront(j.Id, isFront);
        try
        {
            if (n.Page is { } u)
            {
                var name = Bare(u);
                Desk.Doing(j.Id, $"opening {name}");
                var isOpen = await Show(u, j, stop);
                if (stop.IsCancellationRequested) return new(JobState.Stopped, "Stopped.");
                if (isFront && await Scene.Ended(j.Id)) isOpen = false;
                var isReady = behind.ContainsKey(j.Id);
                return new(isOpen || !isFront || isReady ? JobState.Done : JobState.Failed, isOpen ? $"{name} is open in your browser." : isFront && !isReady ? "The page didn’t open." : "It’s ready behind “Open page”.", u.AbsoluteUri, isOpen, Log: [$"show \"{u.AbsoluteUri}\"", "done without a model"]);
            }
            Desk.Doing(j.Id, "opening an app");
            if ((await Front(j, stop).App("show", n.App!, j.Goal)).Failed) return null;
            await Scene.Ended(j.Id);
            return new(JobState.Done, "It’s open.", Log: [$"app show \"{n.App}\"", "done without a model"]);
        }
        catch (OperationCanceledException) { return new(JobState.Stopped, "Stopped."); }
        catch (Exception e) when (e is Failure or Busy or Understudy.Quit) { return null; }
        finally { if (isFront) Scene.Left(j.Id); }
    }

    private async Task<Finish> Work(Job j, Asking ask, CancellationToken stop)
    {
        if (!j.ByUser) return new(JobState.Failed, "Agents do their work themselves."); // the models here work only for the user
        var old = Desk.Before(j.Id);
        List<string> tried = [.. old.SelectMany(b => b.Page != null ? b.Log.Append($"the last page was {b.Page}") : b.Log)];
        var told = tried.Count;
        bool isOver(Finish f)
        {
            if (f.State == JobState.Stopped || !Desk.HasOtherNews(j.Id)) return true;
            tried = [$"\"{j.Goal.Cut(100)}\": {f.Answer}"];
            return false;
        }
        // "Skip it" is about what is playing only when something is.
        var plain = Settings.Front && j.Added.Count == 0 && j.Follows == null ? Words.Quickly(j.Goal) : null;
        if (plain != null && Words.SaysNoPlayer(j.Goal) && await pc.IsSilent()) plain = null;
        if (plain != null)
        {
            if (await Quick(plain, j, stop) is { } f) { if (isOver(f)) return f; } else tried = [Desk.HasOtherNews(j.Id) ? "nothing was done yet" : "the play key alone started nothing"];
        }
        else if (j.Added.Count == 0 && j.Follows == null && OnlyNamed.Find(j.Goal, Desk.Jobs.Where(o => o.Id < j.Id)) is { } n && await Open(n, j, stop) is { } f && isOver(f)) return f;
        var grant = new Front.Grant();
        var known = new Session.Known(old.SelectMany(b => b.Read), old.SelectMany(b => b.Seen));
        var all = new Finish(JobState.Stopped, "", Log: tried);
        // Again when they say in the middle of it that it should go on in front of them, or in the background, and when they add something while it is just ending.
        while (Desk.Job(j.Id) is { IsOver: false } now)
        {
            Desk.ReadNews(j.Id); // it is told all of it from the start
            var (f, isMoved) = await Attempt(now, IsInFront(now), grant, known, all.Log!, ask, stop);
            all = f with { Dollars = all.Dollars + f.Dollars, Steps = all.Steps + f.Steps, Log = [.. all.Log!, .. f.Log ?? []] };
            if (isMoved) continue;
            if (f.State == JobState.Stopped || f.IsCut || !Desk.HasOtherNews(j.Id)) break;
            all.Log!.Add($"it ended with this answer, and the user added something: {f.Answer.Cut(1500)}");
        }
        // What was done before stays with the task that did it.
        return all with { Log = [.. all.Log!.Skip(told)], Seen = [.. known.Seen.Order(StringComparer.Ordinal)], Read = [.. known.Read.Order(StringComparer.Ordinal)] };
    }
    private async Task<(Finish, bool IsMoved)> Attempt(Job j, bool isFront, Front.Grant grant, Session.Known known, List<string> before, Asking ask, CancellationToken stop)
    {
        var id = j.Id;
        Desk.InFront(id, isFront);
        Session? s = null;
        try
        {
            var c = Connect();
            var front = isFront ? Front(j, stop) : null;
            // Their clicks and keys and ours could get between each other.
            if (front != null) { fronts[id] = front; WatchScreen(); }
            Session.Login none = (_, _, _) => throw new Failure("no login of the user can be used here yet. If the task needs one, say so and finish: they have to do that part themselves");
            s = new Session(true, async (t, open) => front != null && await front.Surface(t) is { } w ? w
                : t is Target.Page(var u) ? await pc.Hidden(u, true, open) : throw new Failure("apps can only be used in front of the user here. Finish and say so"),
                (q, d) => ask(Asks.Approve, q, d), front, () => Desk.Gate(id, stop), () => Desk.HasNews(id), isFront ? Understudy.Front.Login(grant, (site, place) => s!.IsMeant(site, place), ask) : none, () => grant.Asks, known, stop)
            { Pictured = d => Desk.Picture(d, id) };
            s.GoesOn(before);
            // It had to leave its app or its tab to a newer task and has it back. It looks before it does anything.
            Desk.CameBack[id] = () => { front?.CameBack(); return Task.CompletedTask; };
            working[id] = s.BringForward;
            var it = s;
            var ear = new Ear
            {
                HasNews = () => Desk.HasNews(id), Doing = d => Desk.Doing(id, d), IsMoved = () => Desk.Job(id) is { } now && IsInFront(now) != isFront, Step = isOn => Desk.Step(id, isOn, it.IsInTheirApp),
                Read = () => { var n = Desk.ReadNews(id); if (n.Count > 0) front?.Glance(); return n; },
            };
            var o = await new Agent(c, s, shows: true, ear: ear, earlier: Earlier(j), stop: stop).Run(j.Wish);
            var page = s.SeenLink; // the one it has read, not where that has gone since
            // "Open it", said while it worked, counts too, whatever the model made of it.
            var wanted = o.Show ?? (o.Claimed == true && Desk.Job(id)?.Background == false && !o.IsTakenBack ? Session.ShownPage(page) : null);
            Desk.Step(id, true);
            // In front of them it also ends in front of them, with nothing left to press. Only what they are looking at from another task isn't taken away.
            var isStopped = o.Problem == "stopped" || stop.IsCancellationRequested;
            var isThere = false;
            if (isFront && !o.IsMoved && !isStopped) try { isThere = await s.ComeForward(wanted != null); } catch (Exception e) when (e is OperationCanceledException or Failure or Busy) { }
            var again = s.Again();
            var mayCome = !isFront || isThere || Scene.May(id, Scene.Wish.End);
            await s.Close();
            List<string> log() => [.. it.Log.Skip(before.Count)];
            if (o.IsMoved) return (new(JobState.Stopped, "", Dollars: o.Dollars, Steps: o.Steps, Log: log()), true);
            var isOpen = isThere;
            if ((mayCome || page == null) && (!isThere || wanted != null && wanted.AbsoluteUri != page)) isOpen = await Show(wanted, j, stop) || isThere;
            if (isFront && await Scene.Ended(id, isStopped)) isOpen = false;
            if (isFront && !isOpen && (!mayCome || isThere) && again != null) behind[id] = again;
            var done = log();
            if (o.Problem != "" && !isStopped) done.Add($"problem: {o.Problem}");
            var isMissing = o.IsDirect && !isOpen && isFront && !behind.ContainsKey(id);
            var answer = o.IsDirect && !isOpen ? isMissing ? "The page didn’t open." : "It’s ready behind “Open page”." : o.Answer != "" ? o.Answer : o.Problem == "" ? "It ended without an answer." : Words.WhyNot(o.Problem);
            return (new(isStopped ? JobState.Stopped : o.Claimed == true && !isMissing ? JobState.Done : JobState.Failed, answer, wanted?.AbsoluteUri ?? page, isOpen, o.IsCut, o.Dollars, o.Steps, done), false);
        }
        catch (OperationCanceledException) { return (new(JobState.Stopped, "Stopped."), false); }
        catch (Exception e) when (e is Failure or Busy or Understudy.Quit) { return (new(JobState.Failed, Words.WhyNot(e.Message)), false); }
        finally
        {
            if (s != null) await s.Close();
            Desk.CameBack.Remove(id);
            if (isFront) { fronts.Remove(id); working.Remove(id); Scene.Left(id); WatchScreen(); }
        }
    }

    // MARK: Pages for the user

    /// <summary>Opens what the user asked to see, in front of them. Only at the end of a task of theirs that worked, and not over an agent that is just using
    /// the screen; then the pill has the button for it.</summary>
    private async Task<bool> Show(Uri? page, Job j, CancellationToken stop)
    {
        if (!j.ByUser || page == null || page.Scheme != "https" && !OnlyNamed.IsLocal(page)) return false;
        try { await Desk.Gate(j.Id, stop); } catch (OperationCanceledException) { return false; }
        if (Desk.Job(j.Id) is not { IsOver: false, Background: not true } || Desk.HasOtherNews(j.Id) || Desk.Turn != null && !Desk.IsTurnAside) return false;
        if (!IsInFront(j)) return await pc.InBrowser(page);
        try
        {
            var (isThere, way) = await Front(j, stop).Show(page);
            if (!isThere) behind[j.Id] = way;
            return isThere;
        }
        catch (OperationCanceledException) { return false; }
        catch (Exception e) when (e is Failure or Busy) { return await pc.InBrowser(page); }
    }
    /// <summary>Whether something of this task waits to be seen: behind the button on its card, or a page that they haven't seen yet. Later "open it" is about something else.</summary>
    public bool HasWaiting(Job j) => behind.ContainsKey(j.Id) || j is { Page: not null, Opened: false } && DateTime.UtcNow - (j.Ended ?? j.Created) < TimeSpan.FromMinutes(10);
    /// <summary>The page of a task that is over, when the user presses the button or says "open it".</summary>
    public void Visit(int id)
    {
        if (Desk.Job(id) is not { } j) return;
        async Task go()
        {
            // It is still open where the task has left it. If not, it is opened anew.
            if (behind.Remove(id, out var way) && await way.Bring()) { Scene.Visits(id, way); Desk.WasOpened(id); return; }
            if (OnlyNamed.PageOf(j) is { } page && await Anew(page, id)) Desk.WasOpened(id);
        }
        go().Go();
    }
    private async Task<bool> Anew(Uri page, int id)
    {
        if (!Settings.Front) return await pc.InBrowser(page);
        try
        {
            var p = await BrowserSurface.Open(page, pc.Browser, scene: Scene, task: id);
            p.Halt();
            if (p.WasShown) Scene.Visits(id, new(p.Sight(), p.Again()));
            return p.WasShown;
        }
        catch (Exception e) when (e is Failure or Busy) { return await pc.InBrowser(page); }
    }
    /// <summary>What a task works with comes to the front, because the user wants to see it before they answer.</summary>
    private async Task BringUp(int id) { if (working.TryGetValue(id, out var w)) await w(); Desk.Changed(); }
    /// <summary>Whether a question is about something that lies behind what another task of theirs has put before them.</summary>
    private bool IsBehind(Question q) => q.Job is { } i && working.ContainsKey(i) && Scene.Shown is { } s && s.Id != i;

    // MARK: Ending

    public void StopAll() { Commands.Pause(true); Desk.StopAll(); Commands.StopAll(); }
    /// <summary>The pill's Stop: every task, and what agents do right now.</summary>
    public void StopWork() { Commands.Pause(true); Desk.StopAll(); Commands.StopBusy(); }
    public void SwitchAgents(bool on) { Settings = Settings with { AgentsMayUse = on }; if (!on) { Desk.StopAgents(); Commands.StopAll(); } }
    public void ShutDown() { Desk.ShutDown(); StopAll(); pc.Hands.Listen(false); }

    // MARK: The pill

    /// <summary>What waits for the user, each thing by a name of its own.</summary>
    public HashSet<string> Waiting => [.. Desk.Questions.Select(q => $"question {q.Id}"), .. Desk.Jobs.Where(IsHeld).Select(j => $"paused {j.Id}")];
    private bool IsHeld(Job j) => j.State == JobState.Paused && !Desk.IsKept(j.Id);

    /// <summary>One button for each thing. The answer to a question comes only from here, and the window lets only the user's own hand press it.</summary>
    public void Press(Tag t)
    {
        switch (t.Tap)
        {
            case Tap.Stop: Desk.Stop(t.Id); break;
            case Tap.StopAgent: Commands.Stop(t.Text); break;
            case Tap.StopAll: StopWork(); break;
            case Tap.TakeBack: TakeBack(); break;
            case Tap.GoOn: GoOn(); break;
            case Tap.GiveHour: if (Desk.Questions.Any(q => q.Id == t.Id)) Desk.GiveScreen(60); break; // starts with whoever asks now
            case Tap.Resume: Desk.Resume([.. Desk.Jobs.Where(IsHeld).Select(j => j.Id)]); break;
            case Tap.Link: if (Desk.Questions.FirstOrDefault(q => q.Id == t.Id)?.Link is { } u) pc.InBrowser(u).Go(); break;
            case Tap.Yes:
            {
                var q = Desk.Questions.FirstOrDefault(q => q.Id == t.Id);
                Desk.Answer(t.Id, true);
                if (q != null) Answered(q);
                break;
            }
            case Tap.No: Desk.Answer(t.Id, false); break;
            case Tap.Page: Visit(t.Id); break;
            case Tap.Further: Desk.Further(t.Id); break;
            case Tap.FurtherCutOff: Desk.FurtherCutOff(); break;
            case Tap.Show: BringUp(t.Id).Go(); break;
        }
    }

    /// <summary>A question the way it is asked, in the pill and in the window.</summary>
    public Card Ask(Question q)
    {
        var mine = q.Job is { } i && Desk.Job(i)?.ByUser == true;
        CardButton no(string title = "Don’t allow") => new(title, new(Tap.No, q.Id));
        CardButton yes(string title = "Allow", bool isStrong = true) => new(title, new(Tap.Yes, q.Id), isStrong);
        CardButton[] show(string title, bool isStrong = false) => IsBehind(q) ? [new(title, new(Tap.Show, q.Job!.Value), isStrong)] : [];
        const string messages = "Your messages are there, and you haven’t asked for them. Only for this task.";
        return q.Kind switch
        {
            Asks.SiteOnce => new(CardKind.Ask, $"May I read {q.Detail} in your browser?", q.Text, messages) { Buttons = [yes(), no()] },
            Asks.AppOnce when mine => new(CardKind.Ask, $"May I work in {q.Detail}?", q.Text, messages) { Buttons = [yes(), no()] },
            Asks.AppOnce => new(CardKind.Ask, $"May {q.Who} use {q.Detail}, signed in as you?", q.Text, "Your own one, on your screen, while it has its turn there. Risky steps are still asked every time.") { Buttons = [yes(), no()] },
            Asks.YourTurn => new(CardKind.Ask, $"Your turn: sign in to {q.Detail}", q.Text, "Sign in on the page in your browser. I don’t look at what you type there.") { Buttons = [.. show("Show the page", true), yes("I’m in", false), no("Not now")] },
            Asks.Prove => new(CardKind.Ask, $"Your turn: {q.Detail} wants to see that you’re human", q.Text, "Do what the page in your browser asks for.") { Buttons = [.. show("Show the page", true), yes("Done", false), no("Not now")] },
            Asks.Screen => new(CardKind.Ask, $"{q.Who} would like to use your screen and cursor", q.Text, $"It lasts {q.Detail}. It may use tools of its own, so Stop tells it to stop but can’t hold those back.") { Buttons = [yes(), new("Allow for 1 hour", new(Tap.GiveHour, q.Id)), no("Not now")] },
            Asks.Help => new(CardKind.Ask, $"{q.Who} needs you", q.Text, "It waits for you. Never give a password to an agent: only type one into the site or app itself.") { Buttons = [.. q.Link is { } u ? [new CardButton($"Open {Links.Host(u)}", new(Tap.Link, q.Id), true)] : Array.Empty<CardButton>(), yes("I’ve done it", q.Link == null), no("Not now")] },
            _ => new(CardKind.Ask, mine ? "OK to go on?" : $"{q.Who} needs your OK", q.Text, $"Allow {q.Detail}.") { Buttons = [yes(), no(), .. show("Show it first")], Picture = q.Picture },
        };
    }
    /// <summary>What the pill shows. <paramref name="unread"/> are results that have just come.</summary>
    public List<Card> Cards(IReadOnlyList<int> unread)
    {
        List<Card> all = [];
        all.AddRange(Desk.Shown.Select(Ask));
        if (Desk.Turn is { } t)
        {
            if (!Desk.IsTurnAside) all.Add(t.IsPaused ? new(CardKind.Screen, "Paused, the PC is yours", $"{t.Who} waits") { Buttons = [new("Go on", new(Tap.GoOn)), new("Stop", new(Tap.TakeBack))] }
                : new(CardKind.Screen, $"{t.Who} is using your screen", t.Reason) { Buttons = [new("Stop", new(Tap.TakeBack))] });
        }
        else if (Desk.OpenUntil is { } u && u > DateTime.UtcNow) all.Add(new(CardKind.Screen, "Agents may use your screen", $"until {u.ToLocalTime():t}") { Buttons = [new("Take it back", new(Tap.TakeBack))] });
        // An agent's turn shows while it does something in it.
        var busy = Commands.Busy;
        var work = Desk.Jobs.Where(j => j.State == JobState.Working && (j.ByUser || busy.Any(b => b.Session == j.Owner))).ToList();
        var held = Desk.Jobs.Where(IsHeld).ToList();
        var others = busy.Where(b => !Desk.Jobs.Any(j => !j.ByUser && j.Owner == b.Session && !j.IsOver)).ToList();
        if ((work.FirstOrDefault(j => j.Id == Scene.Shown?.Id) ?? work.FirstOrDefault(j => j.ByUser) ?? work.FirstOrDefault()) is { } first)
        {
            var n = Desk.Jobs.Count(j => !j.IsOver && !Desk.IsKept(j.Id)) + others.Count - 1;
            all.Add(new(CardKind.Hidden, $"{(first.ByUser ? Home.Name : first.From)} is working{(IsInFront(first) ? "" : ", hidden")}", first.Doing == "" ? first.Goal : $"{first.Goal.Cut(40)}{(first.Goal.Length > 40 ? "…" : "")} · {first.Doing}", n > 0 ? $"+{n} more" : "") { Buttons = [n > 0 ? new("Stop all", new(Tap.StopAll)) : new("Stop", new(Tap.Stop, first.Id))], Count = n + 1 });
        }
        else if (others.Count > 0) all.Add(new(CardKind.Hidden, $"{others[0].Who} is using a hidden window", "", others.Count > 1 ? $"+{others.Count - 1} more" : "") { Buttons = [others.Count > 1 ? new("Stop all", new(Tap.StopAll)) : new("Stop", new(Tap.StopAgent, Text: others[0].Session))] });
        else if (held.Count > 0) all.Add(new(CardKind.Hidden, held.Count == 1 ? "Paused" : $"{held.Count} tasks are paused", (held[0].ByUser ? "" : $"{held[0].From}: ") + held[0].Goal) { Buttons = [new("Go on", new(Tap.Resume)), held.Count > 1 ? new("Stop all", new(Tap.StopAll)) : new("Stop", new(Tap.Stop, held[0].Id))] });
        var cut = Desk.CutOff.Select(Desk.Job).OfType<Job>().Where(j => j.Cut).ToList();
        if (unread.Contains(Out.CutOff) && cut.Count > 0) all.Add(new(CardKind.Bad, cut.Count == 1 ? "A task was cut off" : $"{cut.Count} tasks were cut off", cut.Count == 1 ? cut[0].Title : string.Join('\n', cut.Take(3).Select(j => "• " + j.Title)) + (cut.Count > 3 ? $"\nand {cut.Count - 3} more" : ""))
            { Buttons = [new("Go on", new(Tap.FurtherCutOff, Out.CutOff), true), new("", new(Tap.Dismiss, Out.CutOff))] });
        foreach (var j in unread.Select(Desk.Job).OfType<Job>().TakeLast(3).Where(j => j.State != JobState.Stopped))
        {
            List<CardButton> b = [j.Cut ? new("Go on", new(Tap.Further, j.Id), true) : new("Copy", new(Tap.Copy, j.Id))];
            // What was done in front of them needs no second click.
            if (behind.ContainsKey(j.Id) || j is { Page: not null, Opened: false } && !IsInFront(j)) b.Add(new(j.Page == null ? "Show it" : "Open page", new(Tap.Page, j.Id)));
            all.Add(new(j.State == JobState.Done ? CardKind.Good : CardKind.Bad, j.Title, j.Answer) { Buttons = [.. b, new("", new(Tap.Dismiss, j.Id))] });
        }
        return all;
    }
}
