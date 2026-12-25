namespace Understudy.Tests;

/// <summary>Several tasks of the user's at once, all in front of them and all in one browser, which a stand-in takes the place of.</summary>
public abstract class SceneChecks : Checks
{
    /// <summary>The desk, the scene and the browser, put together as the app does it. What a task does comes from the test instead of a model.</summary>
    private protected sealed class Stand
    {
        private readonly Action<string> fail;
        public PretendBrowser Browser { get; } = new((u, _) => $"<page title='Page of {u.Host}'><a href='/login'>Log in</a><h1>Page of {u.Host}</h1><input label='Note'/><button>Add one</button></page>");
        public Desk Desk { get; }
        public Scene Scene { get; }
        public Dictionary<string, Func<Session, int, Task>> Does { get; } = [];
        public HashSet<string> Ends { get; } = [];
        public Dictionary<string, int> Did { get; } = [];
        public List<string> Failed { get; } = [];
        /// <summary>The way to a result that came to its end behind something else.</summary>
        public Dictionary<int, Func<Task<bool>>> Behind { get; } = [];
        public bool IsBusy { get; set; }
        private readonly List<Front> fronts = [];
        /// <summary>The user presses something themselves.</summary>
        public void Pressed() => fronts.ForEach(f => f.Pressed());
        public Stand(Action<string> fail)
        {
            this.fail = fail;
            Scene scene = null!;
            Desk = new Desk(null, async (j, ask, stop) =>
            {
                var d = Desk!;
                var f = new Front(Browser, new PretendDesktop(), _ => Task.FromResult(""), (site, isIn) => d.Ask(Asks.YourTurn, "", "", site, j.Id, until: isIn), (q, x) => d.Ask(Asks.Approve, "", q, x, j.Id), () => IsBusy,
                    async () => { while (IsBusy) { await d.Gate(j.Id, stop); await Task.Delay(10, stop); } }, scene, j.Id, stop: stop);
                fronts.Add(f);
                var grant = new Front.Grant();
                Session s = null!;
                s = new Session(true, async (t, _) => await f.Surface(t) ?? throw new Failure("only the browser here"), (q, x) => ask(Asks.Approve, q, x), f, () => d.Gate(j.Id, stop), login: Front.Login(grant, (a, b) => s.IsMeant(a, b), ask), asks: () => grant.Asks, stop: stop) { Wish = j.Wish };
                try
                {
                    await Does[j.Goal](s, j.Id);
                    var isThere = await s.ComeForward(false);
                    var again = s.Again();
                    await s.Close();
                    var isOpen = isThere && !await scene.Ended(j.Id);
                    if (!isThere) await scene.Ended(j.Id);
                    if (!isOpen && again != null) Behind[j.Id] = again.Bring;
                    return new(JobState.Done, "", IsOpen: isOpen);
                }
                catch (Exception e)
                {
                    await s.Close();
                    await scene.Ended(j.Id, true);
                    return new(e is OperationCanceledException ? JobState.Stopped : JobState.Failed, e.ToString());
                }
                finally { scene.Left(j.Id); }
            }) { IsFront = _ => true };
            Scene = scene = new(Desk);
            Browser.Add("https://own.example/diary"); // what the user has open, in window 7
        }
        /// <summary>A task that opens a page and works in it until the test ends it. It writes its own name there, so a step in another task's page would show.</summary>
        public void Works(string name, string? at = null, double after = 0) => Does[name] = async (s, id) =>
        {
            if (after > 0) await Task.Delay(TimeSpan.FromSeconds(after));
            var r = await s.Open($"https://{at ?? name + ".example"}/note");
            if (r.Failed) fail($"{name}: {r.Text}");
            while (!Ends.Contains(name))
            {
                var v = (await s.Look()).Text;
                if (IdOf(v, "Note") is not { } field || IdOf(v, "Add one") is not { } button) { Failed.Add($"{name}: {v}"); await Task.Delay(20); continue; }
                Desk.Step(id, true);
                r = await s.Do([new("set", name, field), new("click", id: button)]);
                Desk.Step(id, false);
                if (r.Failed) Failed.Add($"{name}: {r.Text}"); else Did[name] = N(name) + 1;
            }
        };
        public static int? IdOf(string t, string name) => Rx.Make(@"\[(\d+) [a-z]+ """ + name).Match(t) is { Success: true } m ? int.Parse(m.Groups[1].Value) : null;
        public int Add(string s, int? with = null) => Desk.Add(s, "You", true, with: with).Id;
        public int N(string s) => Did.GetValueOrDefault(s);
        public PretendBrowser.Page Of(string name) => Browser.All.First(p => p.Address.Contains(name));
        public string? Top => Browser.IsInFront && Browser.Windows.Count > 0 && Browser.Shown.TryGetValue(Browser.Windows[0], out var id) ? Browser.All.First(p => p.Id == id).Address : null;
        public bool IsOver(int id) => Desk.Job(id)?.IsOver == true;
    }
    private protected Stand New() => new(s => Fail(s));
    private protected async Task End(Stand s, string name) { s.Ends.Add(name); await Eventually($"{name} is over", () => s.Desk.Jobs.Last(j => j.Goal == name).IsOver, 500); }
    private protected const string alpha = "https://alpha.example/note", beta = "https://beta.example/note";
}

public sealed class SceneTests : SceneChecks
{
    // MARK: Who is in front

    /// <summary>Two things in one breath: both work at the same time, the first in front and the second behind it.</summary>
    [Fact] public void TwoInOneBreathWorkSideBySide() => Loop.Run(async () =>
    {
        var s = New();
        s.Works("alpha", after: 0.5); // the second one is ready first, and waits all the same
        s.Works("beta");
        int a = s.Add("alpha"), b = s.Add("beta", a);
        await Eventually("both work", () => s.N("alpha") > 1 && s.N("beta") > 1, 800);
        Expect(s.Desk.AtWork.SequenceEqual([a, b]) && s.Top == alpha && s.Browser.All.Count == 3, $"{s.Top}");
        var before = s.N("beta");
        await End(s, "alpha");
        Expect(s.Desk.Job(a)?.Opened == true && !s.Behind.ContainsKey(a));
        await Eventually("the other goes on", () => s.N("beta") > before + 1);
        // They are looking at what the first one has found, so the second says that it is ready and stays where it is.
        await End(s, "beta");
        Expect(s.Top == alpha && s.Desk.Job(b)?.Opened == false, s.Top);
        Expect(s.Behind.TryGetValue(b, out var way) && await way() && s.Top == beta, s.Top);
        Expect(s.Failed.Count == 0 && !s.Browser.Read.Any(p => p.Contains("own.example")), string.Join('\n', s.Failed));
        foreach (var n in new[] { "alpha", "beta" }) { var p = s.Of(n); Expect(p.By.SetEquals([n]) && p.Done["Add one"] == s.N(n), $"{n}: {string.Join(',', p.By)}"); }
        Expect(s.Of("own").By.Count == 0);
    });
    /// <summary>When they have gone somewhere else meanwhile, what comes last comes to them.</summary>
    [Fact] public void TheSecondComesForwardWhenTheyHaveLeftTheFirst() => Loop.Run(async () =>
    {
        var s = New();
        s.Works("alpha");
        s.Works("beta");
        int a = s.Add("alpha"), b = s.Add("beta", a);
        await Eventually("both work", () => s.N("alpha") > 0 && s.N("beta") > 0, 800);
        await End(s, "alpha");
        s.Browser.Windows.Remove(7);
        s.Browser.Windows.Insert(0, 7);
        await End(s, "beta");
        Expect(s.Top == beta && s.Desk.Job(b)?.Opened == true && !s.Behind.ContainsKey(b), s.Top);
    });
    /// <summary>What they ask for next is in front at once, and what they asked for before goes on behind it.</summary>
    [Fact] public void ANewRequestIsInFrontAtOnce() => Loop.Run(async () =>
    {
        var s = New();
        foreach (var w in new[] { "alpha", "beta", "gamma" }) s.Works(w);
        var a = s.Add("alpha");
        await Eventually("works", () => s.N("alpha") > 1, 800);
        var b = s.Add("beta");
        await Eventually("in front", () => s.Top == beta && s.N("beta") > 0, 800);
        var before = s.N("alpha");
        await Eventually("behind it", () => s.N("alpha") > before + 1);
        Expect(s.Top == beta && s.Desk.Job(a)?.State == JobState.Working);
        s.Add("gamma");
        await Eventually("before them again", () => s.Top == "https://gamma.example/note", 800);
        await End(s, "beta");
        await End(s, "alpha");
        Expect(s.Top == "https://gamma.example/note" && s.Behind.ContainsKey(a) && s.Behind.ContainsKey(b), "nothing is taken away while a newer one works");
        await End(s, "gamma");
        Expect(s.Failed.Count == 0 && s.Top == "https://gamma.example/note", string.Join('\n', s.Failed));
    });
    /// <summary>While they type, only what would get in their way waits.</summary>
    [Fact] public void TheirHandHoldsUpOnlyWhatIsInFront() => Loop.Run(async () =>
    {
        var s = New();
        s.Works("alpha");
        s.Works("beta");
        s.Add("beta", s.Add("alpha"));
        await Eventually("both work", () => s.N("alpha") > 0 && s.N("beta") > 0, 800);
        s.IsBusy = true;
        await Task.Delay(700); // what had begun is finished
        int x = s.N("alpha"), y = s.N("beta");
        await Eventually("behind it goes on", () => s.N("beta") > y + 1);
        Expect(s.N("alpha") == x);
        s.IsBusy = false;
        await Eventually("goes on by itself", () => s.N("alpha") > x);
        s.Desk.StopAll();
    });
    /// <summary>Stopping one, or a question of one, is nothing to the others.</summary>
    [Fact] public void EachIsStoppedAndAskedAlone() => Loop.Run(async () =>
    {
        var s = New();
        s.Works("alpha");
        s.Works("beta");
        s.Does["asks"] = async (t, id) => { await t.Open("https://asks.example/note"); await s.Desk.Ask(Asks.Approve, "", "Send it?", "", id); };
        int a = s.Add("alpha"), b = s.Add("beta", a), c = s.Add("asks", b);
        await Eventually("asks", () => s.Desk.Question?.Job == c && s.N("alpha") > 0 && s.N("beta") > 0, 800);
        int x = s.N("alpha"), y = s.N("beta");
        await Eventually("the others go on", () => s.N("alpha") > x && s.N("beta") > y);
        Expect(s.Desk.Job(c)?.State == JobState.Asking);
        s.Desk.Stop(a);
        await Eventually("one is over", () => !s.Desk.Active.Any(j => j.Id == a));
        var z = s.N("beta");
        await Eventually("the other goes on", () => s.N("beta") > z + 1);
        Expect(s.Desk.Job(a)?.State == JobState.Stopped && s.Desk.Job(b)?.State == JobState.Working && s.Desk.Question?.Job == c && s.Browser.All.Count == 4, "its page stays with them");
        s.Desk.Answer(s.Desk.Question!.Id, true);
        await Eventually("goes on with the yes", () => s.Desk.Job(c)?.State == JobState.Done);
        await End(s, "beta");
        Expect(s.Failed.Count == 0, string.Join('\n', s.Failed));
    });

    // MARK: Each in its own page

    /// <summary>The user opens, closes and switches tabs all the time while two tasks work at the very same address, where they have the same page open themselves. No step may land anywhere but in the task's own page.</summary>
    [Theory, InlineData(3), InlineData(11), InlineData(29)] public void NoStepLandsInAnotherPage(int seed) => Loop.Run(async () =>
    {
        var r = new Random(seed);
        var s = New();
        s.Works("alpha", "same.example");
        s.Works("beta", "same.example");
        s.Add("beta", s.Add("alpha"));
        await Eventually("both work", () => s.N("alpha") > 0 && s.N("beta") > 0, 800);
        var b = s.Browser;
        var ours = b.All.TakeLast(2).ToList();
        for (var i = 0; i < 40; i++)
        {
            var one = ours[r.Next(2)];
            var row = b.All.Where(p => p.Window == one.Window).ToList();
            s.Pressed();
            switch (r.Next(4))
            {
                case 0: b.Add("https://same.example/note", one.Window); break;
                case 1: if (row.FirstOrDefault(p => !ours.Contains(p)) is { } theirs) b.Remove(theirs); break;
                default: b.Shown[one.Window] = row[r.Next(row.Count)].Id; break;
            }
            await Task.Delay(20 + r.Next(100));
        }
        foreach (var p in ours) b.Shown[p.Window] = p.Id;
        int x = s.N("alpha"), y = s.N("beta");
        await Eventually("both still find their page", () => s.N("alpha") > x && s.N("beta") > y, 1000);
        await End(s, "alpha");
        await End(s, "beta");
        Expect(b.All.Where(p => !ours.Contains(p)).All(p => p.By.Count == 0 && p.Done.Count == 0), "nothing in a tab of theirs");
        Expect(ours[0].By.Count == 1 && ours[1].By.Count == 1 && !ours[0].By.SetEquals(ours[1].By), $"{string.Join(',', ours[0].By)} {string.Join(',', ours[1].By)}");
        foreach (var p in ours) { var name = p.By.First(); int done = p.Done["Add one"], missed = s.Failed.Count(f => f.StartsWith(name)); Expect(done >= s.N(name) && done <= s.N(name) + missed, $"{name}: {done}, {s.N(name)} and {missed}"); }
    });
    /// <summary>The page that another task of theirs works with: that one waits, and looks again before it does anything.</summary>
    [Fact] public void InOnePageOneAfterTheOther() => Loop.Run(async () =>
    {
        var s = New();
        var isReady = false;
        var text = "";
        s.Does["alpha"] = async (t, _) =>
        {
            var field = Stand.IdOf((await t.Open(alpha)).Text, "Note")!.Value;
            isReady = true;
            while (!s.Ends.Contains("beta")) await Task.Delay(10);
            text = (await t.Do([new("set", "alpha", field)])).Text;
            await t.Look();
            Expect(!(await t.Do([new("set", "alpha", field)])).Failed);
        };
        s.Does["use this page and write beta"] = async (t, _) =>
        {
            var v = await t.Open("", tab: "");
            Expect(!v.Failed && v.Text.Contains("Page of alpha.example"), v.Text);
            Expect(!(await t.Do([new("set", "beta", Stand.IdOf(v.Text, "Note"))])).Failed);
            s.Ends.Add("beta");
            await Task.Delay(300);
            Expect(text == "", "the other waits until this one is done");
        };
        var a = s.Add("alpha");
        await Eventually("open", () => isReady, 800);
        var b = s.Add("use this page and write beta");
        await Eventually("both done", () => s.Desk.Job(a)?.State == JobState.Done && s.Desk.Job(b)?.State == JobState.Done, 1000);
        Expect(text.Contains("another task of the user's has worked in this tab"), $"{text} {s.Desk.Job(a)?.Answer} {s.Desk.Job(b)?.Answer}");
        Expect(s.Browser.All.Count == 2 && s.Browser.All[1].Notes.SequenceEqual(["beta", "alpha"]), string.Join('|', s.Browser.All[1].Notes));
    });
    /// <summary>"Open alpha and read this page" means what they had before them when they said it, and not what the first of the two has opened since.</summary>
    [Fact] public void ThisIsWhatTheyHadBeforeThem() => Loop.Run(async () =>
    {
        var s = New();
        var text = "";
        s.Works("alpha");
        s.Does["read this page"] = async (t, _) => { await Eventually("the other is in front", () => s.Top == alpha, 500); text = (await t.Open("", tab: "")).Text; };
        var a = s.Add("alpha");
        // It gets to its work only after the first one has opened its page.
        await Eventually("in front", () => s.Top == alpha, 500);
        var b = s.Add("read this page", a);
        await Eventually("read", () => s.IsOver(b), 800);
        Expect(text.Contains("Page of own.example") && s.Top == alpha, text);
        // Said later, it is the one they have before them now.
        text = "";
        var c = s.Add("read this page");
        await Eventually("read", () => s.IsOver(c), 800);
        Expect(text.Contains("Page of alpha.example"), text);
        s.Desk.StopAll();
    });
}

/// <summary>Who may come to the front, and whose the cursor is, without a browser.</summary>
public sealed class HandsTests : Checks
{
    private static (Desk, Scene, int[]) Of(int n)
    {
        var d = new Desk(null, async (_, _, stop) => { try { await Task.Delay(-1, stop); } catch (OperationCanceledException) { } return new(JobState.Stopped, ""); }) { IsFront = _ => true };
        var first = d.Add("a", "You", true).Id;
        return (d, new Scene(d), [first, .. Enumerable.Range(1, n - 1).Select(_ => d.Add("b", "You", true, with: first).Id)]);
    }
    private static int Add(Desk d, string s = "c") => d.Add(s, "You", true).Id;
    private static readonly Scene.Wish[] wishes = [Scene.Wish.Open, Scene.Wish.End, Scene.Wish.Click];

    [Fact] public void WhoMayComeToTheFront() => Loop.Run(() =>
    {
        var (d, s, i) = Of(2);
        var (a, b) = (i[0], i[1]);
        Expect(d.Request(a) == d.Request(b) && s.May(a, Scene.Wish.Open) && s.Taken(b, Scene.Wish.Open) == a && s.May(b, Scene.Wish.End) && s.May(b, Scene.Wish.Click));
        // Where the other one clicks with their cursor, nothing comes over it at its end either.
        s.WorksInApp(a);
        Expect(s.Taken(b, Scene.Wish.End) == a && s.May(b, Scene.Wish.Click));
        // A newer one goes before both in everything.
        var c = Add(d);
        foreach (var w in wishes) Expect(s.May(c, w) && s.Taken(a, w) == c && s.Taken(b, w) == c, $"{w}");
        // One that they have paused holds nobody up.
        d.Pause(c);
        Expect(s.May(a, Scene.Wish.Open) && s.May(b, Scene.Wish.Click));
        d.StopAll();
        return Task.CompletedTask;
    });
    /// <summary>What they look at stays until they have left it.</summary>
    [Fact] public void AResultStaysBeforeThem() => Loop.Run(async () =>
    {
        var (d, s, i) = Of(2);
        var (a, b) = (i[0], i[1]);
        bool isSeen = true, other = true;
        var brought = 0;
        s.Shows(a, () => isSeen, () => { brought++; isSeen = true; return Task.FromResult(true); });
        Expect(s.May(b, Scene.Wish.End), "it is still at work");
        d.Stop(a);
        await Eventually("over", () => !d.AtWork.Contains(a));
        Expect(!await s.Ended(a) && s.Taken(b, Scene.Wish.End) == a && s.Taken(b, Scene.Wish.Open) == a && s.May(b, Scene.Wish.Click));
        isSeen = false;
        Expect(s.May(b, Scene.Wish.End) && s.May(b, Scene.Wish.Open));
        // A task that needs the cursor covers it for as long as it takes, and gives it back.
        isSeen = true;
        if (s.Watched(b) is { } w) s.Covers(w, b); else Fail("not watched");
        s.Shows(b, () => other, () => Task.FromResult(true));
        isSeen = false;
        Expect(await s.Ended(b) && brought == 1 && s.Shown is { IsDone: true } now && now.Id == a);
        // But not when they have gone on themselves meanwhile.
        s.Covers(s.Shown!, b);
        s.Shows(b, () => other, () => Task.FromResult(true));
        other = false;
        Expect(!await s.Ended(b) && brought == 1);
        var c = Add(d);
        Expect(s.May(c, Scene.Wish.Open) && s.May(c, Scene.Wish.End));
        d.StopAll();
    });
    /// <summary>"Open YouTube", and "Open page" on a result: looked at whether it came, and not covered by what was asked for before.</summary>
    [Fact] public void APageThatTheyOnlyWantToSee() => Loop.Run(async () =>
    {
        var browser = new PretendBrowser((u, _) => $"<page title='{u.Host}'/>");
        var (d, scene, i) = Of(2);
        browser.Add("https://own.example/diary");
        Task<(bool IsThere, Trail Way)> show(int id, string s) => new Front(browser, new PretendDesktop(), _ => Task.FromResult(""), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false), () => false, scene: scene, id: id).Show(U("https://" + s));
        var (old, a) = (i[0], i[1]);
        d.Stop(old);
        await Eventually("over", () => !d.AtWork.Contains(old));
        Expect((await show(a, "a.example")).IsThere && browser.IsSeen(browser.Last.Window) && !browser.Read.Any(), "without reading anything");
        var b = Add(d);
        var page = await show(b, "b.example");
        Expect(page.IsThere && browser.IsSeen(browser.Last.Window) && page.Way.IsSeen());
        // What was asked for before doesn't take it away while they look at it, and what is asked for now does.
        await scene.Ended(b);
        Expect(!scene.May(a, Scene.Wish.End) && !scene.May(a, Scene.Wish.Open));
        // It didn't come: that is said.
        browser.Misses = 9;
        browser.OpensBehind = true;
        var c = Add(d);
        var lost = await show(c, "c.example");
        Expect(!lost.IsThere && !lost.Way.IsSeen());
        (browser.Misses, browser.OpensBehind) = (0, false);
        Expect(await lost.Way.Bring() && lost.Way.IsSeen());
        // "Open page" on that one: newer than everything until now.
        scene.Visits(c, lost.Way);
        Expect(!scene.May(a, Scene.Wish.End) && scene.May(Add(d), Scene.Wish.Open));
        d.StopAll();
    });
    /// <summary>Where they are signing in for one task, no other one comes over it. A newer request does.</summary>
    [Fact] public void NothingComesOverTheirSigningIn() => Loop.Run(async () =>
    {
        var (d, s, i) = Of(2);
        var (a, b) = (i[0], i[1]);
        s.Shows(a, () => true, () => Task.FromResult(true));
        var t = d.Ask(Asks.YourTurn, "", "", "a.example", a);
        await Eventually("asked", () => d.Question != null);
        foreach (var w in wishes) Expect(s.Taken(b, w) == a, $"{w}");
        Expect(s.May(Add(d), Scene.Wish.Open));
        d.Answer(d.Question!.Id, true);
        await t;
        Expect(d.AtWork.Contains(a));
        d.StopAll();
    });
    /// <summary>The answer to a question puts the older task ahead for their app, and the newer request ahead at their cursor. Neither may wait for the other.</summary>
    [Theory, InlineData(false), InlineData(true)] public void AnAnswerNeverLocksTwoUp(bool hasTaken) => Loop.Run(async () =>
    {
        var (d, s, i) = Of(1);
        var a = i[0];
        const string key = "app Notes";
        await d.Take(key, a);
        var q = d.Ask(Asks.Approve, "", "Send it?", "", a);
        await Eventually("asked", () => d.Question != null);
        var b = Add(d);
        var bHas = false;
        async Task second() { try { await d.Take(key, b); } catch (OperationCanceledException) { } bHas = true; }
        Task? w = null;
        if (hasTaken) { w = second(); await Eventually("the newer one has it", () => d.Holder(key) == b); }
        d.Answer(d.Question!.Id, true);
        await q;
        w ??= second();
        // Between two steps the newer one gives way, as its own work would.
        var isEnd = false;
        async Task other() { await w; while (!isEnd) { try { await d.Gate(b); } catch (OperationCanceledException) { return; } await Task.Delay(10); } }
        var isDone = false;
        async Task first() { await d.Gate(a); await d.TakeHands(a, () => s.Taken(a, Scene.Wish.Click)); isDone = true; }
        var all = Task.WhenAll(other(), first());
        await Eventually("the first goes on", () => isDone && d.Holder(key) == a);
        Expect(d.GiveHands(a));
        d.Stop(a);
        await Eventually("and then the other", () => bHas && d.Holder(key) == b);
        isEnd = true;
        await all;
        d.StopAll();
    });
    /// <summary>"Show it first" in the middle of a step doesn't take the hands from that step.</summary>
    [Fact] public void ShowingItLeavesTheHandsToTheStep() => Loop.Run(async () =>
    {
        var (d, s, i) = Of(1);
        int a = i[0], b = Add(d);
        var f = new Front(new PretendBrowser((_, _) => null), new PretendDesktop(), _ => Task.FromResult(""), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false), scene: s, id: a);
        await d.TakeHands(a);
        await f.Now(() => Task.CompletedTask);
        Expect(d.HasHands(a) && !d.TryHands(b));
        d.GiveHands(a);
        await f.Now(() => { Expect(d.HasHands(a)); return Task.CompletedTask; });
        Expect(!d.HasHands(a) && d.TryHands(b));
        d.GiveHands(b);
        d.Pause(b); // or the newer one would go first
        // It was shown first, and the step has begun meanwhile.
        await f.Now(async () => { await f.Hands(false); Expect(d.HasHands(a)); });
        Expect(d.HasHands(a));
        d.StopAll();
    });
    /// <summary>One that they pause while it waits for the hands leaves them to the others.</summary>
    [Fact] public void APausedOneIsInNobodysWay() => Loop.Run(async () =>
    {
        var (d, _, i) = Of(1);
        int a = i[0], b = Add(d);
        await d.TakeHands(a);
        var got = false;
        async Task wait() { try { await d.TakeHands(b); got = true; } catch (OperationCanceledException) { } }
        var w = wait();
        await Task.Delay(100);
        d.Pause(b);
        await Task.Delay(100);
        d.GiveHands(a);
        var again = d.TakeHands(a);
        await Eventually("the first has them again", () => again.IsCompletedSuccessfully);
        Expect(!got && d.GiveHands(a));
        d.Resume(b);
        await Eventually("and then the other", () => got);
        d.StopAll();
        await w;
    });
    /// <summary>One pair of hands: the newest first, nobody twice at once, and what waits for long says for whom.</summary>
    [Fact] public void OneAtATimeAtTheirCursor() => Loop.Run(async () =>
    {
        var (d, _, i) = Of(3);
        await d.TakeHands(i[0]);
        Expect(d.TryHands(i[0]) && !d.TryHands(i[1]));
        List<int> got = [];
        // The third one first, although it was asked for last: in one breath they go in their order.
        async Task take(int n) { await d.TakeHands(i[n]); got.Add(n); await Task.Delay(60); d.GiveHands(i[n]); }
        Task[] waits = [take(2), take(1)];
        await Task.Delay(100);
        Expect(got.Count == 0 && d.GiveHands(i[0]) && !d.GiveHands(i[0]));
        await Task.WhenAll(waits);
        Expect(got.SequenceEqual([1, 2]), string.Join(',', got));
        // Held up by a task that has to be over first.
        int? blocks = i[0];
        var w = d.TakeHands(i[1], () => blocks);
        await Eventually("says so", () => d.Job(i[1]) is { Why: "it goes on after “a”", State: JobState.Waiting } && d.IsAside(i[1]), 500);
        blocks = null;
        await w;
        Expect(d.Job(i[1]) is { State: JobState.Working, Why: "" } && !d.IsAside(i[1]));
        // A question lets go of them, and the answer brings them back.
        var q = d.Ask(Asks.Approve, "", "Send it?", "", i[1]);
        await Eventually("asked", () => d.Question != null);
        Expect(d.TryHands(i[2]) && d.GiveHands(i[2]));
        d.Answer(d.Question!.Id, true);
        await q;
        Expect(!d.TryHands(i[2]) && d.TryHands(i[1]));
        // Stopped, it has nothing any more.
        d.Stop(i[1]);
        await Eventually("free", () => d.TryHands(i[2]));
        d.StopAll();
    });
}
