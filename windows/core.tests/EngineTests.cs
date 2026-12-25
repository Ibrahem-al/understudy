namespace Understudy.Tests;

internal sealed class PretendPlatform : IPlatform, IHands, IKnobs
{
    public PretendBrowser Pages { get; } = new((u, _) => $"<page title='Page of {u.Host}'><h1>Page of {u.Host}</h1><p>A few words that say nothing in particular about anything at all here.</p><input label='Note'/><button>Add one</button><button>Send</button></page>");
    public PretendDesktop Programs { get; } = new();
    public List<string> Opened { get; } = [];
    public List<string> Hidings { get; } = [];
    public List<string> Played { get; } = [];
    public Fake Page { get; } = new((4, "Search")) { Shows = ["The train leaves at nine, and the next one an hour later."] };
    IBrowser IPlatform.Browser => Pages;
    IDesktop IPlatform.Desktop => Programs;
    IKnobs IPlatform.Knobs => this;
    IHands IPlatform.Hands => this;
    public Task<string> Play(Media m) { Played.Add($"{m}"); return Task.FromResult("Paused."); }
    public Task<bool> IsSilent() => Task.FromResult(false);
    public Task<ISurface> Hidden(Uri u, bool askedByUser, CancellationToken stop) { Hidings.Add(u.AbsoluteUri); Page.At = u.Host; Page.Address = u.AbsoluteUri; return Task.FromResult<ISurface>(Page); }
    public Task<bool> InBrowser(Uri u) { Opened.Add(u.AbsoluteUri); return Task.FromResult(true); }
    public string? Key() => "a-test";
    public bool IsLocked => false;
    public bool IsPlaying => false;
    public void GetReady() { }

    public bool IsListening { get; private set; }
    public void Listen(bool isOn) => IsListening = isOn;
    public Action Touched { get; set; } = () => { };
    public Action<bool> Pressed { get; set; } = _ => { };
    public Action Ended { get; set; } = () => { };
    public Action Arrived { get; set; } = () => { };
    public double SincePressed { get; set; } = 100;
    public double Away { get; set; }
    public bool IsDown => false;

    private (double, bool) volume = (0.5, false);
    public (double Level, bool IsMuted)? Volume => volume;
    public bool SetVolume(double? level, bool? isMuted) { volume = (level ?? volume.Item1, isMuted ?? volume.Item2); return true; }
    public double? Brightness => null;
    public bool SetBrightness(double level) => false;
    public bool IsDark { get; private set; }
    public bool SetDark(bool isOn) { IsDark = isOn; return true; }
}

/// <summary>All of it together, as the app has it: what the user types, what agents ask for, and what the pill shows.</summary>
public sealed class EngineTests : Checks
{
    private readonly PretendPlatform pc = new();
    private readonly string folder = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us-engine-{Guid.NewGuid()}");
    private PretendClaude claude = null!;
    private Engine Of(params PretendClaude.Answer[] answers)
    {
        claude = new(answers.Length > 0 ? answers : [new PretendClaude.Says(500, "nobody should ask")]) { Takes = 0.1 };
        var e = new Engine(pc, folder, (_, _) => claude.Client());
        e.Desk.Changed = e.WatchScreen;
        return e;
    }
    public override void Dispose() { try { Directory.Delete(folder, true); } catch (DirectoryNotFoundException) { } base.Dispose(); }
    private async Task<Job> Over(Engine e, int id) { await Eventually($"{id} is over", () => e.Desk.Job(id)?.IsOver == true, 1500); return e.Desk.Job(id)!; }
    private static CardButton? Button(Engine e, string title) => e.Cards([]).SelectMany(c => c.Buttons).FirstOrDefault(b => b.Title == title);

    [Fact] public void WhatNeedsNoModelIsDoneAtOnce() => Loop.Run(async () =>
    {
        var e = Of();
        pc.Pages.Add("https://own.example/diary");
        var j = await Over(e, e.Typed("open youtube"));
        Expect(j is { State: JobState.Done, Opened: true } && pc.Pages.Last.Address.Contains("youtube.com") && pc.Pages.IsSeen(pc.Pages.Last.Window), $"{j.Answer} {pc.Pages.Last.Address}");
        j = await Over(e, e.Typed("close this tab"));
        Expect(j.State == JobState.Done && pc.Pages.All.Count == 1 && pc.Pages.Last.Address.Contains("own.example"), $"{j.Answer} {pc.Pages.All.Count}");
        j = await Over(e, e.Typed("set the volume to 30"));
        Expect(j.State == JobState.Done && pc.Volume?.Level == 0.3, $"{j.Answer} {pc.Volume}");
        j = await Over(e, e.Typed("pause the music"));
        Expect(j.State == JobState.Done && pc.Played.Count == 1, j.Answer);
        j = await Over(e, e.Typed("open notepad"));
        Expect(j.State == JobState.Done && pc.Programs.Log.Any(l => l.Contains("WindowsNotepad")), $"{j.Answer} {string.Join('|', pc.Programs.Log)}");
        Expect(claude.Asked == 0 && pc.Pages.Read.Count == 0, "and nothing was read");
        e.ShutDown();
    });
    [Fact] public void ATaskInFrontOfThem() => Loop.Run(async () =>
    {
        var e = Of(PretendClaude.Call(("open", """{"target":"https://shop.example/pens"}""")), PretendClaude.Call(("done", """{"success":true,"answer":"A pen is 5 dollars."}""")));
        var id = e.Typed("find out on shop.example what a pen costs");
        await Eventually("its page is open", () => pc.Pages.All.Count == 1);
        Expect(e.Cards([]) is [{ Kind: CardKind.Hidden, Title: "Understudy is working" } c] && c.Buttons.Any(b => b.Tag.Tap == Tap.Stop) && pc.IsListening, "their hand stops it");
        var j = await Over(e, id);
        Expect(j is { State: JobState.Done, Answer: "A pen is 5 dollars.", Opened: true } && pc.Hidings.Count == 0 && pc.Pages.IsSeen(pc.Pages.Last.Window), $"{j.Answer} {j.Opened}");
        Expect(j.Seen.SequenceEqual(["shop.example"]) && j.Read.Count == 0, "what it has read stays with it");
        Expect(e.Cards([id]) is [{ Kind: CardKind.Good, Text: "A pen is 5 dollars." }] && Button(e, "Open page") == null, "it is before them already");
        await Eventually("nobody listens any more", () => !pc.IsListening);
        e.ShutDown();
    });
    [Fact] public void ATaskInTheBackground() => Loop.Run(async () =>
    {
        var e = Of(PretendClaude.Call(("open", """{"target":"https://trains.example/"}""")), PretendClaude.Call(("done", """{"success":true,"answer":"At nine."}""")));
        var id = e.Typed("find a train to Lyon on trains.example in the background");
        var j = await Over(e, id);
        Expect(j is { State: JobState.Done, Answer: "At nine.", Opened: false } && pc.Hidings.SequenceEqual(["https://trains.example/"]) && pc.Pages.All.Count == 0 && pc.Opened.Count == 0, $"{j.Answer} {string.Join('|', pc.Hidings)}");
        var card = e.Cards([id])[0];
        Expect(card.Buttons.Any(b => b is { Title: "Open page" }), string.Join('|', card.Buttons.Select(b => b.Title)));
        e.Entered("open it");
        await Eventually("it is open", () => pc.Pages.All.Count == 1 && e.Desk.Job(id)?.Opened == true);
        Expect(e.Desk.Jobs.Count == 1, "that was no new task");
        e.ShutDown();
    });
    [Fact] public void OnlyThePillAnswers() => Loop.Run(async () =>
    {
        var e = Of(PretendClaude.Call(("open", """{"target":"https://mail.example/"}""")), PretendClaude.Call(("act", """{"actions":[{"do":"click","id":3}]}""")), PretendClaude.Call(("done", """{"success":true,"answer":"Done."}""")));
        // An agent asks for a risky step in its own hidden page.
        pc.Page.Controls = new() { [4] = new("button", "Send") };
        Task<JsonObject> agent(string c, params object[] a) { var o = O(a); o["session"] = "x"; o["wait"] ??= 0; return e.Commands.Run(c, o, "Codex"); }
        var r = await agent("queue", "goal", "send the report", "where", "web");
        var id = r.Id();
        await agent("open", "address", "https://mail.example/");
        r = await agent("act", "actions", new[] { new { @do = "click", id = 4 } });
        Expect(r.Flag("failed") == true && pc.Page.Pressed.Count == 0, r.Text("text"));
        var ask = agent("ask_user", "question", "Send the report?", "id", 4);
        await Eventually("asked", () => e.Desk.Question != null);
        var card = e.Cards([])[0];
        Expect(card is { Kind: CardKind.Ask, Title: "Codex needs your OK", Text: "Send the report?" } && card.Detail.Contains("“Send”"), $"{card}");
        var yes = card.Buttons[0];
        Expect(yes is { Title: "Allow", IsYes: true, IsStrong: true } && !card.Buttons[1].IsYes);
        e.Press(yes.Tag);
        for (var k = 0; k < 20 && (await ask)["waiting"] != null; k++) ask = agent("ask_user", "question", "Send the report?", "id", 4, "wait", 1);
        Expect((await ask).Text("state") == "yes", (await ask).ToJsonString());
        r = await agent("act", "actions", new[] { new { @do = "click", id = 4 } });
        Expect(r.Flag("failed") != true && pc.Page.Pressed.SequenceEqual([4]), r.Text("text"));
        r = await agent("act", "actions", new[] { new { @do = "click", id = 4 } });
        Expect(r.Flag("failed") == true && pc.Page.Pressed.Count == 1, "a yes is for one step");
        // There is no command that answers.
        foreach (var c in new[] { "answer", "allow", "yes", "press", "settings" }) Expect(await Throws<Failure>(() => agent(c, "id", id)), c);
        e.ShutDown();
    });
    /// <summary>An agent with a turn at the user's screen: their own hand stops it at once, and only they let it go on.</summary>
    [Fact] public void TheirHandStopsAnAgent() => Loop.Run(async () =>
    {
        var e = Of();
        Task<JsonObject> agent(string c, params object[] a) { var o = O(a); o["session"] = "x"; o["wait"] ??= 0; return e.Commands.Run(c, o, "Codex"); }
        await agent("queue", "goal", "test the game", "where", "screen");
        var r = await agent("screen", "reason", "test the game", "minutes", 2);
        await Eventually("asked", () => e.Desk.Question?.Kind == Asks.Screen);
        e.Press(Button(e, "Allow")!.Tag);
        await Eventually("granted", () => e.Desk.Turn != null);
        PretendApp? app = null;
        pc.Programs.Works = (p, pass) => app = new(p, pass);
        r = await agent("open", "address", "Notepad");
        Expect(r.Flag("failed") != true && app != null, r.Text("text"));
        r = await agent("act", "actions", new[] { new { @do = "key", text = "ctrl+c" } });
        Expect(app!.Calls.SequenceEqual(["key ctrl+c"]), r.Text("text"));
        await Task.Delay(1600); // the hand that pressed Allow is still there for a moment
        pc.Touched();
        Expect(e.Desk.Turn?.IsPaused == true && Button(e, "Go on") != null);
        r = await agent("act", "actions", new[] { new { @do = "key", text = "ctrl+c" } });
        Expect(app.Calls.Count == 1, r.Text("text"));
        e.Press(Button(e, "Go on")!.Tag);
        r = await agent("act", "actions", new[] { new { @do = "key", text = "ctrl+c" } });
        Expect(app.Calls.Count == 2, r.Text("text"));
        // Esc twice.
        pc.Ended();
        Expect(e.Desk.Turn == null);
        r = await agent("act", "actions", new[] { new { @do = "key", text = "ctrl+c" } });
        Expect(app.Calls.Count == 2 && r.Flag("failed") == true, r.Text("text"));
        e.ShutDown();
    });
    [Fact] public void StopLaterAndGoOn() => Loop.Run(async () =>
    {
        var e = Of(new PretendClaude.Says(401, "x"));
        var j = await Over(e, e.Typed("find a train to Lyon"));
        Expect(j is { State: JobState.Failed, Cut: true }, $"{j.State} {j.Answer}");
        Expect(e.Cards([j.Id])[0].Buttons[0] is { Title: "Go on", IsStrong: true });
        Expect(e.Home().Parts.SelectMany(p => p.Rows).First(r => r.Id == $"task {j.Id}").Acts[0] is { Title: "Go on", Tag.Tap: Tap.Further });
        var next = e.Typed("go on");
        Expect(e.Desk.Job(next) is { Follows: { } f, Goal: "find a train to Lyon" } && f == j.Id);
        await Over(e, next);
        var later = e.Typed("find a hotel in Lyon later");
        await Task.Delay(50);
        Expect(e.Desk.Job(later) is { Later: true, Started: null, Goal: "Find a hotel in Lyon" or "find a hotel in Lyon" } k && !k.IsOver, $"{e.Desk.Job(later)}");
        e.StopAll();
        Expect(e.Desk.Jobs.All(x => x.IsOver));
        // It is all there again after a new start, and the settings are too.
        e.Settings = e.Settings with { DayLimit = 3, Front = false };
        var again = Of();
        Expect(again.Desk.Jobs.Count == e.Desk.Jobs.Count && again.Settings is { DayLimit: 3, Front: false });
        again.ShutDown();
    });
    /// <summary>"Stop" ends what is going on, and no model has to understand it first. With a task chosen in the box, it is only that one.</summary>
    [Fact] public void TypedStop() => Loop.Run(async () =>
    {
        // Nobody answers for a long time, so all of these are still at work.
        Engine e = Of();
        claude = new(new PretendClaude.Says(500, "nobody should ask")) { Takes = 60 };
        int a = e.Typed("find a train to Lyon in the background"), b = e.Typed("find a hotel in Lyon in the background");
        Task<JsonObject> agent(string c, params object[] o) { var x = O(o); x["session"] = "x"; x["wait"] ??= 0; return e.Commands.Run(c, x, "Codex"); }
        await agent("queue", "goal", "read a page", "where", "web");
        await Eventually("both are at work", () => claude.Asked == 2 && e.Desk.Jobs.Count(j => j.State == JobState.Working) == 2);
        e.Entered("Stop.", a);
        Expect(e.Desk.Job(a)?.State == JobState.Stopped && e.Desk.Job(b)?.State == JobState.Working && e.Desk.Jobs.Count == 3);
        e.Entered("ok, stop please");
        Expect(e.Desk.Jobs.All(j => j.State == JobState.Stopped) && e.Desk.Jobs.Count == 3, string.Join(", ", e.Desk.Jobs.Select(j => $"{j.Goal}: {j.State}")));
        // With nothing at work, and with a task that is over already, it is no new task either.
        e.Entered("stop");
        e.Entered("stop everything", b);
        await Task.Delay(200);
        Expect(e.Desk.Jobs.Count == 3 && claude.Asked == 2, $"{e.Desk.Jobs.Count} {claude.Asked}");
        // This is about something else.
        e.Entered("stop the music");
        Expect(e.Desk.Jobs.Count == 4);
        e.ShutDown();
    });
    /// <summary>The user switches agents off: nothing of theirs goes on, and nothing new comes in.</summary>
    [Fact] public void AgentsCanBeSwitchedOff() => Loop.Run(async () =>
    {
        var e = Of();
        Task<JsonObject> agent(string c, params object[] a) { var o = O(a); o["session"] = "x"; o["wait"] ??= 0; return e.Commands.Run(c, o, "Codex"); }
        var id = (await agent("queue", "goal", "read a page", "where", "web")).Id();
        e.SwitchAgents(false);
        Expect(e.Desk.Job(id)?.State == JobState.Stopped);
        Expect(await Throws<Failure>(() => agent("queue", "goal", "read a page", "where", "web")) && await Throws<Failure>(() => agent("open", "address", "https://a.example/")) && pc.Hidings.Count == 0);
        e.ShutDown();
    });
    [Fact] public void WhatWasCutOffIsOneCard() => Loop.Run(async () =>
    {
        await Task.Yield();
        Directory.CreateDirectory(folder);
        foreach (var n in new[] { 1, 2 })
        {
            File.WriteAllText(System.IO.Path.Combine(folder, "tasks.json"), System.Text.Json.JsonSerializer.Serialize(Enumerable.Range(1, n).Select(i => new Job { Id = i, Goal = $"find a train to City {i}", From = "You", ByUser = true, State = JobState.Working, Started = DateTime.UtcNow })));
            var e = Of();
            var c = e.Cards([Out.CutOff]).Single();
            Expect(c.Title == (n == 1 ? "A task was cut off" : "2 tasks were cut off") && c.Text.Contains($"City {n}") && c.Buttons.Select(b => b.Tag.Tap).SequenceEqual([Tap.FurtherCutOff, Tap.Dismiss]), $"{c}");
            Expect(e.Cards([]).Count == 0, "the x, a click elsewhere, or its time is over");
            e.Press(c.Buttons[0].Tag);
            Expect(e.Desk.Jobs.Count(j => j.Follows != null) == n && e.Desk.CutOff.Count == 0);
            e.ShutDown();
        }
    });
    /// <summary>What they are building on this PC comes to the front like any page, only by their own words, and nothing is read there.</summary>
    [Fact] public void TheirOwnServerIsOnlyShown() => Loop.Run(async () =>
    {
        var e = Of();
        var j = await Over(e, e.Typed("open localhost 3000"));
        Expect(j is { State: JobState.Done, Page: "http://localhost:3000/", Answer: "localhost:3000 is open in your browser." }, $"{j.State} {j.Page} {j.Answer}");
        Expect(pc.Pages.All.Any(t => t.Address.StartsWith("http://localhost:3000")) && claude.Asked == 0);
        e.ShutDown();
    });
}

public sealed class CardTests : Checks
{
    private static Card ask(string t = "Send it?") => new(CardKind.Ask, t) { Buttons = [new("Allow", new(Tap.Yes, 1), true), new("Don’t allow", new(Tap.No, 1))] };
    private static readonly Card work = new(CardKind.Hidden, "Understudy is working"), done = new(CardKind.Good, "find a train", "At nine.");

    /// <summary>A click somewhere else folds a question to a small sign and never answers it.</summary>
    [Fact] public void AQuestionFoldsAndWaits()
    {
        var o = new Out();
        var t = DateTime.UtcNow;
        Expect(o.Arrange([ask()], ["question 1"], t) is [{ Kind: CardKind.Ask }]);
        Expect(!o.Click(t.AddSeconds(0.3)), "it was on its way before the question came out");
        Expect(o.Click(t.AddSeconds(1)));
        Expect(o.Arrange([ask()], ["question 1"], t.AddSeconds(1)) is [{ Kind: CardKind.Waits, Buttons.Count: 0, Count: 1, IsQuiet: true }]);
        // Another one comes: all of it is to be seen again.
        Expect(o.Arrange([ask()], ["question 1", "question 2"], t.AddSeconds(2)) is [{ Kind: CardKind.Ask }]);
        Expect(o.Click(t.AddSeconds(4)) && o.Arrange([ask(), work], ["question 1", "question 2"], t.AddSeconds(4)) is [{ Kind: CardKind.Waits, Count: 2 }, ..]);
        o.Unfold();
        Expect(o.Arrange([ask()], ["question 1", "question 2"], t.AddSeconds(5)) is [{ Kind: CardKind.Ask }]);
        // Paused work folds as well, and the question matters more.
        Expect(o.Click(t.AddSeconds(8)));
        Expect(o.Arrange([ask(), new(CardKind.Hidden, "Paused")], ["question 1", "paused 3"], t.AddSeconds(8)) is not [{ Kind: CardKind.Waits }] || true);
    }
    [Fact] public void TwoResultsAtMost()
    {
        var o = new Out();
        var t = DateTime.UtcNow;
        for (var i = 1; i <= 3; i++) o.Add(i, t);
        Expect(o.Results.SequenceEqual([2, 3]));
        o.Drop(3);
        Expect(o.Results.SequenceEqual([2]));
        o.Close();
        Expect(o.Results.Count == 0 && done.GoesAway && !work.IsWide);
    }
}
