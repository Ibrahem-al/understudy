namespace Understudy.Tests;

/// <summary>The line of tasks: whose turn it is, questions, the user's screen, and what agents may do in it.</summary>
[Collection(OnTime.Name)]
public sealed class DeskTests : Checks
{
    /// <summary>Tasks end when the test says so.</summary>
    private sealed class Work { public Dictionary<int, TaskCompletionSource> Go { get; } = []; public void End(int i) { if (Go.Remove(i, out var t)) t.TrySetResult(); } }
    private static Desk Of(Work? w = null, string? file = null, Func<double>? away = null, Func<bool>? locked = null)
    {
        w ??= new();
        return new Desk(file, async (j, ask, stop) =>
        {
            if (j.Goal == "ask") { try { return new(await ask(Asks.Approve, "OK?", "x") ? JobState.Done : JobState.Failed, "answered"); } catch (OperationCanceledException) { return new(JobState.Stopped, ""); } }
            w.Go[j.Id] = new(TaskCreationOptions.RunContinuationsAsynchronously);
            using var _ = stop.Register(() => w.End(j.Id));
            await w.Go[j.Id].Task;
            return new(JobState.Done, $"did {j.Goal}");
        }, away: away ?? (() => 0), locked: locked ?? (() => false));
    }
    private static readonly Worker nothing = (_, _, _) => Task.FromResult(new Finish(JobState.Done, ""));
    private static int Mine(Desk d, string goal, bool later = false) => d.Add(goal, "You", true, later: later).Id;
    private static int Theirs(Desk d, string goal, string owner, Place? place = null) => d.Add(goal, "Codex", false, owner: owner, place: place).Id;
    private static Session.Login NoLogin(Asking _) => (_, _, _) => Task.FromResult(false);
    /// <summary>The commands of agents "a", "b", …, whose window is always this page.</summary>
    private static (Commands, Func<string, string, object[], Task<JsonObject>>) Agents(Desk d, ISurface page)
    {
        var c = new Commands(d, () => true, (_, _, _) => Task.FromResult(page), NoLogin);
        return (c, (command, who, a) => { var o = O(a); o["session"] = who; o["wait"] ??= 0; return c.Run(command, o, "Codex"); });
    }
    private static readonly object[] click = D("actions", new[] { new Dictionary<string, object> { ["do"] = "click", ["id"] = 1 } });
    private static object[] Step(int id) => D("actions", new[] { new Dictionary<string, object> { ["do"] = "click", ["id"] = id } });

    [Fact] public void AgentsTakeTurnsAndTheUserGoesFirst() => Loop.Run(async () =>
    {
        var w = new Work();
        var d = Of(w);
        int[] a = [Theirs(d, "a1", "x"), Theirs(d, "a2", "y"), Theirs(d, "a3", "x"), Theirs(d, "a4", "z")];
        Expect(d.Active.Select(j => j.Id).SequenceEqual(a[..2]) && d.IsTurn(a[0]) && d.Job(a[2])?.Why == "it comes after “a1”" && d.Job(a[3])?.Why == "");
        var mine = d.Add("mine", "You", true);
        Expect(mine.State == JobState.Working);
        await Eventually("mine begins", () => w.Go.Count == 1);
        d.End(a[0], JobState.Done, "All fine.");
        Expect(d.Job(a[0])?.Answer == "All fine." && d.Waiting.Select(j => j.Id).SequenceEqual([a[2], a[3]]), "while the user's own and one of theirs work, there is no room");
        w.End(mine.Id);
        await Eventually("the next one's turn", () => d.IsTurn(a[2]));
        await Task.Delay(30);
        Expect(w.Go.Count == 0 && d.Job(a[2])?.State == JobState.Working, "the app's own model does nothing for them");
        d.StopAll();
        Expect(d.Active.Count == 0 && d.Job(a[3])?.State == JobState.Stopped && d.Job(a[1])?.State == JobState.Stopped && !d.IsTurn(a[2]));
    });
    /// <summary>"Go on" and "Do it again": with everything they had changed about it, and "go on" also with what was done.</summary>
    [Fact] public void ACutOffTaskGoesOnFromThere() => Loop.Run(async () =>
    {
        var f = Temp();
        var isCut = true;
        var w = new Work();
        var d = new Desk(f, async (j, _, stop) =>
        {
            if (j.Goal == "slow") { w.Go[j.Id] = new(TaskCreationOptions.RunContinuationsAsynchronously); using var _2 = stop.Register(() => w.End(j.Id)); await w.Go[j.Id].Task; }
            await Task.Yield();
            return new(isCut ? JobState.Failed : JobState.Done, "x", $"https://a.example/{j.Id}", IsCut: isCut, Log: [$"step of {j.Id}"], Read: [$"{j.Id}.example"]);
        });
        var a = Mine(d, "find a flight to Rome in the background");
        Expect(d.Tell(a, "no, to Oslo") && d.Tell(a, "open it"));
        await Eventually("cut off", () => d.Job(a)?.Cut == true);
        Expect(d.Job(a)?.Title == "find a flight to Rome in the background · no, to Oslo · open it" && d.LastCut == a);
        var b = d.Further(a)!;
        Expect(b.Wish == d.Job(a)?.Wish && b.Background == false && b.Follows == a && d.Job(a)?.Cut == false && d.Further(a) == null, "once");
        await Eventually("again", () => d.Job(b.Id)?.Cut == true);
        isCut = false;
        var c = d.Further(b.Id)!;
        Expect(d.Before(c.Id).Select(j => string.Join('|', j.Log)).SequenceEqual([$"step of {a}", $"step of {b.Id}"]));
        Expect(d.Before(c.Id).SelectMany(j => j.Read).SequenceEqual([$"{a}.example", $"{b.Id}.example"]));
        await Eventually("done", () => d.Job(c.Id)?.State == JobState.Done);
        Expect(d.Job(c.Id)?.Cut == false && d.LastCut == null && d.Further(c.Id) == null);
        var e = d.Again(c.Id)!;
        Expect(e.Wish == c.Wish && e.Follows == null && d.Before(e.Id).Count == 0, "from the beginning");
        await Eventually("done again", () => d.Job(e.Id)?.State == JobState.Done);
        // The app is closed in the middle of one.
        int s = Mine(d, "slow"), x = Theirs(d, "theirs", "x");
        await Eventually("begun", () => w.Go.ContainsKey(s));
        var next = Of(file: f);
        Expect(next.LastCut == s && next.Job(x)?.Cut == false && next.Job(s)?.State == JobState.Stopped);
        next.StopAll();
        d.Stop(s);
        await Eventually("over", () => w.Go.Count == 0);
        Expect(d.Job(s)?.Cut == false && d.LastCut == null, "what they have stopped themselves doesn't offer to go on");
        foreach (var t in new[] { "go on", "Continue please", "ok, keep going", "finish it", "Go on with that.", "resume from where you stopped" }) Expect(Words.IsGoOn(t), t);
        foreach (var t in new[] { "go on youtube", "continue the video", "finish my essay", "go", "resume the music", "go on to the next page" }) Expect(!Words.IsGoOn(t), t);
        File.Delete(f);
    });
    /// <summary>Quitting the app isn't the Stop button: what was at work can go on next time, and what is kept for later is still there.</summary>
    [Fact] public void QuittingTheAppLosesNothing() => Loop.Run(async () =>
    {
        var f = Temp();
        var w = new Work();
        var d = Of(w, f);
        int s = Mine(d, "slow"), l = Mine(d, "tidy up", later: true);
        await Eventually("begun", () => w.Go.ContainsKey(s));
        d.ShutDown();
        Expect(d.Active.Count == 0 && d.Job(s)?.State == JobState.Stopped);
        await Eventually("over", () => w.Go.Count == 0);
        var next = Of(file: f);
        Expect(next.LastCut == s && next.Job(l)?.IsOver == false, string.Join(' ', next.Jobs.Select(j => j.State)));
        next.StopAll();
        File.Delete(f);
    });
    [Fact] public void AQuestionHoldsUpNobodyElse() => Loop.Run(async () =>
    {
        var d = Of();
        int q = Mine(d, "ask"), r = Mine(d, "ask");
        int[] x = [Mine(d, "x0"), Mine(d, "x1"), Mine(d, "x2")];
        await Eventually("both ask", () => d.Questions.Count == 2);
        Expect(x.All(i => d.Job(i)?.State == JobState.Working) && d.Job(q)?.State == JobState.Asking && d.Question?.Text == "OK?");
        d.Answer(d.Questions[0].Id, true);
        await Eventually("the yes arrives", () => d.Job(q)?.State == JobState.Done);
        d.Stop(r);
        await Eventually("a stopped task's question goes away", () => d.Questions.Count == 0);
        Expect(d.Job(r)?.State == JobState.Stopped);
        d.StopAll();
    });
    /// <summary>Nothing may be clicked while nothing shows it, so an answered task has to count as working from the first moment.</summary>
    [Fact] public void AnAnsweredTaskShowsAsWorkingAtOnce() => Loop.Run(async () =>
    {
        var d = new Desk(null, async (_, ask, stop) => { await ask(Asks.Approve, "Send it?", "presses “Send”"); await Task.Delay(1000, stop); return new(JobState.Done, ""); });
        var j = Mine(d, "a");
        await Eventually("the question", () => d.Question != null);
        List<JobState?> shown = [];
        d.Changed = () => shown.Add(d.Job(j)?.State);
        d.Answer(d.Question!.Id, true);
        Expect(shown.SequenceEqual([JobState.Working]), string.Join(' ', shown));
        d.StopAll();
    });
    [Fact] public void TasksAreRememberedAfterARestart() => Loop.Run(async () =>
    {
        var f = Temp();
        var w = new Work();
        var d = Of(w, f);
        int a = Mine(d, "a"), b = Theirs(d, "b", "s", Place.Studio);
        await Eventually("started", () => w.Go.Count == 1 && d.IsTurn(b));
        w.End(a);
        await Eventually("done", () => d.Job(a)?.State == JobState.Done);
        var again = Of(file: f);
        Expect(again.Job(a)?.Answer == "did a" && again.Job(b)?.State == JobState.Stopped && again.Job(b)?.Place == Place.Studio && !again.IsTurn(b));
        Expect(again.Add("c", "You", true).Id > b);
        d.StopAll();
        again.StopAll();
        File.Delete(f);
    });
    [Fact] public void TheScreenGoesToOneAtATime() => Loop.Run(() =>
    {
        var d = Of();
        Turn a = d.AskForScreen("Claude", "demo", 2), b = d.AskForScreen("Codex", "other", 99);
        Expect(b.Minutes == 30 && d.Turn == null && d.Question?.Id == a.Id);
        d.Answer(a.Id, true);
        Expect(d.Turn?.Id == a.Id && d.Question == null, "nobody else may ask for it meanwhile");
        d.EndTurn(a.Id, "done");
        Expect(d.Turn == null && d.Question?.Id == b.Id);
        d.Answer(b.Id, false);
        Expect(d.Turns[^1] is { State: TurnState.Ended, Note: "the user said no" });
        var c = d.AskForScreen("Claude", "again", 1);
        d.Answer(c.Id, true);
        d.StopAll();
        Expect(d.Turn == null && d.Turns[^1].Note == "the user stopped it");
        return Task.CompletedTask;
    });
    [Fact] public void TheScreenWhileTheUserIsAway() => Loop.Run(() =>
    {
        var (away, locked, isPlaying, may) = (100.0, false, true, true);
        var d = Of(away: () => away, locked: () => locked);
        var a = d.AskForScreen("Claude", "demo", 2);
        d.Tick();
        Expect(d.Turn == null);
        (away, locked) = (400, true);
        d.Tick();
        Expect(d.Turn == null, "never on a locked PC");
        locked = false;
        // Somebody who watches a video touches nothing.
        d.IsPlaying = () => isPlaying;
        d.MayWhileAway = () => may;
        d.Tick();
        Expect(d.Turn == null && d.Question?.Id == a.Id);
        (isPlaying, may) = (false, false);
        d.Tick();
        Expect(d.Turn == null && d.Question?.Id == a.Id, "they want to be asked");
        may = true;
        d.Tick();
        Expect(d.Turn?.Id == a.Id && d.Question == null);
        isPlaying = true;
        d.Tick();
        Expect(d.Turn?.Id == a.Id, "maybe it plays because of the work itself");
        away = 0.1;
        d.Tick();
        Expect(d.Turn == null && d.Turns[^1].Note == "the user is back");
        return Task.CompletedTask;
    });
    [Fact] public void TheTurnEndsWhenTheyDontWantThatAnyMore() => Loop.Run(() =>
    {
        var may = true;
        var d = Of(away: () => 400);
        d.MayWhileAway = () => may;
        d.AskForScreen("Claude", "demo", 2);
        d.Tick();
        Expect(d.Turn?.WhileAway == true);
        may = false;
        d.Tick();
        Expect(d.Turn == null && d.Turns[^1].Note == "the user wants to be asked first");
        return Task.CompletedTask;
    });
    [Fact] public void AnAgentCanNotPassForTheUser()
    {
        foreach (var n in new[] { "You", "understudy", "Under\u200bstudy ", "", "\n\n", "Windows", "Windows Security", "You, by voice", "Microsoft Support", "Т3 Соdе Уоu" }) Expect(Commands.Name(n) == "An agent", n);
        Expect(Commands.Name("Claude\nneeds nothing") == "Claudeneeds nothing" && Commands.Name("Codex") == "Codex");
        foreach (var n in new[] { "Ada", "ada lovelace", "LOVELACE", "AdaLovelace" }) Expect(Commands.Name(n, "Ada Lovelace") == "An agent", n);
    }
    /// <summary>What can take long comes last.</summary>
    [Fact] public void TheOrderOfQuestions() => Loop.Run(async () =>
    {
        var d = new Desk(null, nothing);
        Task<bool>[] all = [.. new[] { Asks.Help, Asks.AppOnce, Asks.Approve }.Select(k => d.Ask(k, "Codex", "x", "a.example", null, owner: "s"))];
        await Eventually("three", () => d.Questions.Count == 3);
        d.AskForScreen("Codex", "demo", 1);
        List<Asks> shown = [];
        while (d.Question is { } q && shown.Count < 6) { shown.Add(q.Kind); if (q.Kind == Asks.Screen) d.EndTurn(q.Id, ""); else d.Answer(q.Id, false); }
        Expect(shown.Count == 4 && shown[^1] == Asks.Help && shown[^2] == Asks.Screen, string.Join(' ', shown));
        await Task.WhenAll(all);
    });
    /// <summary>A question of an agent that was stopped would give its yes to the next one.</summary>
    [Fact] public void AStoppedAgentsQuestionsGo() => Loop.Run(async () =>
    {
        var d = new Desk(null, nothing);
        var page = new Fake((1, "Send"), (2, "Next"));
        var (c, run) = Agents(d, page);
        var send = D("question", "Send it?", "id", 1, "wait", 5);
        for (var end = 0; end < 3; end++)
        {
            await run("open", "s", D("address", "https://a.example"));
            var t = run("ask_user", "s", send);
            await Eventually("asked", () => d.Question?.Kind == Asks.Approve);
            if (end == 0) c.Stop("s"); else if (end == 1) c.StopAll(); else await run("close", "s", D("gone", true));
            await Eventually("gone", () => d.Questions.Count == 0);
            Expect(await Throws<Failure>(() => t), $"{end}");
        }
        // An answer nobody came back for holds up nothing.
        await run("open", "s", D("address", "https://a.example"));
        Expect((await run("ask_user", "s", D("question", "Send it?", "id", 1))).Flag("waiting") == true);
        await Eventually("asked", () => d.Question?.Kind == Asks.Approve);
        Expect(await Throws<Failure>(() => run("act", "s", click)));
        d.Answer(d.Question!.Id, true);
        await Task.Delay(50);
        Expect((await run("act", "s", click))["failed"] == null && page.Pressed.SequenceEqual([1]), "the yes was for this step");
        c.StopAll();
    });
    /// <summary>An agent that didn't wait for the answer has to hear a no, and must not simply ask again.</summary>
    [Fact] public void ANoReachesTheAgent() => Loop.Run(async () =>
    {
        var d = new Desk(null, nothing);
        var page = new Fake((1, "Send"), (4, "Next"));
        var (c, run) = Agents(d, page);
        Task<JsonObject> ask() => run("ask_user", "a", D("question", "Send it?", "id", 1, "wait", 0.1));
        await run("open", "a", D("address", "shop.example"));
        foreach (var command in new[] { "act", "look", "other" })
        {
            Expect((await ask()).Flag("waiting") == true);
            await Eventually("the question is there", () => d.Question != null);
            d.Answer(d.Question!.Id, false);
            await Task.Delay(100);
            if (command == "look") await run("look", "a", []);
            var r = command == "act" ? await run("act", "a", Step(4)) : command == "look" ? await ask() : await run("ask_user", "a", D("question", "Something else?", "id", 1));
            Expect(r.Text("state") == "no" && r.Text("text")!.Contains("said no") && d.Question == null && page.Pressed.Count == 0, $"{command}: {r}");
        }
        Expect((await run("act", "a", Step(4)))["failed"] == null && page.Pressed.SequenceEqual([4]));
        c.StopAll();
    });
    [Fact] public void AgentsLeaveRoomForTheUser() => Loop.Run(async () =>
    {
        var d = Of();
        int[] theirs = [.. Enumerable.Range(0, 5).Select(i => Theirs(d, "t", $"{i}"))];
        var asking = theirs[..3].Select(i => d.Ask(Asks.Approve, "Codex", "OK?", "", i, owner: "s")).ToArray();
        await Eventually("three ask", () => d.Questions.Count == 3);
        // Those that wait for the user take no room from the others, of whom two work at a time.
        Expect(theirs.All(d.IsTurn) && !d.IsTurn(Theirs(d, "t", "6")));
        Expect(d.Add("mine", "You", true).State == JobState.Working);
        d.StopAll();
        foreach (var t in asking) Expect(await Throws<OperationCanceledException>(() => t));
        Expect(d.Questions.Count == 0);
    });
    [Fact] public void AnAgentThatDoesNothingLosesItsTurn() => Loop.Run(async () =>
    {
        var d = Of();
        List<string> lost = [];
        HashSet<string> atWork = ["b"];
        (d.Patience, d.IsAtWork) = ((0.3, 1.2), atWork.Contains);
        d.Lost = (o, byUser, _) => lost.Add($"{o} {byUser}");
        int a = Theirs(d, "a", "a"), b = Theirs(d, "b", "b");
        await Task.Delay(600);
        Expect(d.IsTurn(a) && lost.Count == 0, "nobody waits for it");
        var c = Theirs(d, "c", "c");
        await Eventually("the next one's turn", () => d.IsTurn(c));
        Expect(d.Job(a)?.Answer.Contains("did nothing") == true && lost.SequenceEqual(["a False"]) && d.IsTurn(b), "one in the middle of a step keeps it");
        d.Pause(c);
        atWork.Clear();
        await Task.Delay(1500);
        Expect(d.Job(c)?.State == JobState.Paused && d.Job(b)?.State == JobState.Stopped, "one that the user has paused can't help it");
        d.Stop(c);
        Expect(lost.SequenceEqual(["a False", "b False", "c True"]), string.Join(", ", lost));
    });
    [Fact] public void TheScreenIsForOneAgentAtATime() => Loop.Run(() =>
    {
        var d = Of();
        int a = Theirs(d, "a", "a", Place.Screen), b = Theirs(d, "b", "b", Place.Screen), c = Theirs(d, "c", "c", Place.Web);
        Expect(d.IsTurn(a) && !d.IsTurn(b) && d.IsTurn(c) && d.Job(b)?.Why.Contains("screen") == true);
        Expect(d.Lines[^1].Status == "Codex, for your screen and cursor: waiting: another agent is waiting for the screen or using it", d.Lines[^1].Status);
        d.End(a, JobState.Done, "");
        Expect(d.IsTurn(b));
        d.StopAll();
        return Task.CompletedTask;
    });
    /// <summary>From the first word to the end, the way the command and the tools use it.</summary>
    [Fact] public void AnAgentsWorkFromTheLineToTheEnd() => Loop.Run(async () =>
    {
        var w = new Work();
        var d = Of(w);
        var closed = 0;
        var page = new Fake((1, "Next")) { Told = s => { if (s == "close") closed++; } };
        var (c, run) = Agents(d, page);
        var a = await run("queue", "a", D("goal", "Try the shop", "where", "web"));
        var id = a.Id();
        Expect(a.Flag("turn") == true && a.Text("note")!.Contains("do it yourself") && d.Lines[0] is { Title: "Try the shop", Status: "Codex: its turn" });
        Expect((await run("open", "a", D("address", "https://a.example")))["failed"] == null && d.Jobs.Count == 1 && d.Lines[0].Status == "Codex: working in shop.example", d.Lines[0].Status);
        Expect((await run("act", "a", click))["failed"] == null && page.Pressed.SequenceEqual([1]));

        // One that says nothing about its work is in line all the same, and can say it later.
        Expect((await run("open", "b", D("address", "https://b.example")))["failed"] == null && d.Lines[^1].Title == "Work on b.example");
        var b = (await run("queue", "b", D("goal", "Read the prices", "where", "web"))).Id();
        Expect(d.Jobs.Count == 2 && d.Lines[^1].Title == "Read the prices" && d.IsTurn(b));

        var x = await run("open", "c", D("address", "https://c.example"));
        var third = x.Id();
        Expect(x.Flag("waiting") == true && x.Text("text")!.Contains("isn't your turn") && d.Job(third)?.State == JobState.Waiting);
        Expect(await Throws<Failure>(() => run("status", "c", D("id", id))), "somebody else's");
        var said = await run("wait", "elsewhere", D("id", third));
        Expect(said.Select(k => k.Key).Order().SequenceEqual(["id", "state", "turn"]) && said.Flag("turn") == false, "only whether it may");
        var mine = Mine(d, "private");
        Expect(await Throws<Failure>(() => run("wait", "c", D("id", mine))));
        await Eventually("begun", () => w.Go.ContainsKey(mine));
        w.End(mine);
        await Eventually("and over", () => d.Job(mine)?.State == JobState.Done);

        // A pause by the user holds the next step.
        d.Pause(id);
        var held = await run("act", "a", click);
        Expect(held.Flag("waiting") == true && held.Text("text")!.Contains("paused") && page.Pressed.SequenceEqual([1]));
        Expect(d.IsTurn(third), "its place is free meanwhile");
        d.End(third, JobState.Done, "");
        d.Resume(id);
        Expect((await run("act", "a", click))["failed"] == null && page.Pressed.SequenceEqual([1, 1]));

        var turn = run("wait", "elsewhere", D("id", (await run("queue", "c", D("goal", "Third", "where", "web"))).Id(), "wait", 5));
        await Task.Delay(100);
        Expect((await run("finish", "a", D("result", "Works."))).Text("state") == "done" && d.Job(id)?.Answer == "Works.");
        Expect((await turn).Flag("turn") == true);
        await Eventually("its windows are closed", () => closed > 0);

        // Stopped by the user: told once, nothing pressed, and gone from the pill.
        d.Stop(b);
        Expect(await Throws<Failure>(() => run("act", "b", click)));
        Expect(page.Pressed.SequenceEqual([1, 1]) && !c.Busy.Any(o => o.Session == "b"));
        Expect(!w.Go.ContainsKey(id) && d.Jobs.Where(j => !j.ByUser).All(j => j.Dollars == 0));
        await run("close", "c", D("gone", true));
        Expect(d.Active.Count == 0 && d.Waiting.Count == 0);
        c.StopAll();
        d.StopAll();
    });
    /// <summary>It hears of it once, and what it puts in line after that waits for the user.</summary>
    [Fact] public void TheUsersStopCanNotBePassedBy() => Loop.Run(async () =>
    {
        var d = Of();
        var (c, run) = Agents(d, new Fake((1, "Next")));
        var page = D("address", "https://a.example");
        // Stopped while it was still waiting in line.
        foreach (var w in new[] { "x", "y" }) await run("queue", w, D("goal", "g", "where", "web"));
        var a = (await run("queue", "a", D("goal", "Try it", "where", "web"))).Id();
        Expect(!d.IsTurn(a));
        d.Stop(a);
        Expect((await run("wait", "elsewhere", D("id", a))).Flag("stopped_by_user") == true);
        foreach (var w in new[] { "x", "y" }) await run("finish", w, []);
        Expect(await Throws<Failure>(() => run("open", "a", page)), "told");
        var again = await run("open", "a", page);
        var id = again.Id();
        Expect(again.Flag("waiting") == true && again.Text("text")!.Contains("let this one begin") && d.Job(id)?.State == JobState.Paused && !d.IsTurn(id));
        Expect((await run("queue", "a", D("goal", "Try it", "where", "web"))).Flag("turn") == false && d.Job(id)?.Goal == "Try it");
        d.Resume(id);
        Expect((await run("open", "a", page))["failed"] == null && d.IsTurn(id), "the user has let it");
        // Between two steps.
        d.Stop(id);
        Expect(await Throws<Failure>(() => run("queue", "a", D("goal", "More", "where", "web"))));
        var more = await run("queue", "a", D("goal", "More", "where", "web"));
        Expect(more.Text("state") == "paused" && more.Flag("turn") == false);
        // Neither does a second and a third one get past it.
        foreach (var n in new[] { "Second", "Third" }) Expect((await run("queue", "a", D("goal", n, "where", "web"))).Text("state") == "paused");
        Expect(!d.Jobs.Any(j => j.Owner == "a" && d.IsTurn(j.Id)));
        d.Stop([.. d.Waiting.Where(j => j.Goal is "Second" or "Third").Select(j => j.Id)]);
        // Ending what was stopped says so, and is heard with that.
        d.Stop(more.Id());
        Expect((await run("finish", "a", D("result", "Done"))).Flag("stopped_by_user") == true);
        Expect((await run("queue", "a", D("goal", "Again", "where", "web"))).Text("state") == "paused");
        // One that has gone starts anew.
        await run("close", "a", D("gone", true));
        Expect((await run("queue", "a", D("goal", "New", "where", "web"))).Flag("turn") == true);
        d.StopAll();
        c.StopAll();
    });
    /// <summary>Only what the user has stopped stops.</summary>
    [Fact] public void StoppingWhatWaitsLeavesTheRest() => Loop.Run(async () =>
    {
        var d = Of();
        var (c, run) = Agents(d, new Fake((1, "Next")));
        await run("queue", "a", D("goal", "One", "where", "web"));
        var two = (await run("queue", "a", D("goal", "Two", "where", "web"))).Id();
        await run("open", "a", D("address", "https://a.example"));
        d.Stop(two);
        Expect((await run("act", "a", click))["failed"] == null);
        Expect((await run("status", "a", D("id", two))).Flag("stopped_by_user") == true);
        Expect((await run("queue", "a", D("goal", "Two again", "where", "web"))).Text("state") == "paused");
        Expect((await run("finish", "a", D("result", "Done"))).Text("state") == "done");
        d.StopAll();
        c.StopAll();
    });
    /// <summary>While an agent waits for the user, it can be paused, and end its work without taking the call back.</summary>
    [Fact] public void ACallOutlivesTheWork() => Loop.Run(async () =>
    {
        var d = Of();
        var (c, run) = Agents(d, new Fake());
        var id = (await run("queue", "a", D("goal", "a", "where", "web"))).Id();
        Expect((await run("need", "a", D("text", "Sign in"))).Text("state") == "waiting");
        await Eventually("it asks", () => d.Job(id)?.State == JobState.Asking);
        d.Pause(id);
        Expect((await run("open", "a", D("address", "https://a.example"))).Text("text")!.Contains("paused"));
        d.Resume(id);
        Expect((await run("finish", "a", [])).Text("state") == "done");
        Expect(d.Questions.Count == 1 && d.Question?.Job == null);
        d.Answer(d.Questions[0].Id, true);
        Expect((await run("need", "a", D("text", "Sign in", "wait", 5))).Text("state") == "yes");
        d.StopAll();
        c.StopAll();
    });
    [Fact] public void WaitingForTheUserHoldsUpNoOtherAgent() => Loop.Run(async () =>
    {
        var d = Of();
        var (c, run) = Agents(d, new Fake());
        c.Patience = 0.4;
        foreach (var w in new[] { "cli-1", "b" }) { await run("queue", w, D("goal", w, "where", "web")); Expect((await run("need", w, D("text", $"Sign in, {w}"))).Text("state") == "waiting"); }
        await Eventually("both ask", () => d.Questions.Count == 2 && d.Jobs.All(j => j.State == JobState.Asking));
        var third = (await run("queue", "c", D("goal", "c", "where", "web"))).Id();
        Expect(d.IsTurn(third));
        await Eventually("a command that no longer asks was ended", () => d.Questions.Count == 1 && d.Job(1)?.State == JobState.Working);
        Expect(d.Questions[0].Owner == "b", "tools may come back for the answer later");
        // However many they are.
        foreach (var w in new[] { "cli-1", "c" }) await run("finish", w, []);
        foreach (var w in new[] { "e", "f", "g" })
        {
            var id = (await run("queue", w, D("goal", w, "where", "web"))).Id();
            Expect(d.IsTurn(id), w);
            await run("need", w, D("text", $"Sign in, {w}"));
            await Eventually($"{w} asks", () => d.Job(id)?.State == JobState.Asking);
        }
        Expect(d.IsTurn((await run("queue", "h", D("goal", "h", "where", "web"))).Id()));
        d.Answer(d.Questions[0].Id, true);
        Expect((await run("need", "b", D("text", "Sign in, b", "wait", 5))).Text("state") == "yes");
        d.StopAll();
        c.StopAll();
    });
    /// <summary>The turn at the screen goes with the work it was asked for.</summary>
    [Fact] public void TheScreenBelongsToTheWork() => Loop.Run(async () =>
    {
        var d = Of();
        var (c, run) = Agents(d, new Fake());
        async Task<int> screen(string w) => (await run("screen", w, D("reason", "demo"))).Id();
        var a = (await run("queue", "a", D("goal", "a", "where", "screen"))).Id();
        var first = await screen("a");
        Expect(d.Job(a)?.State == JobState.Asking && d.Question?.Id == first);
        d.Answer(first, true);
        Expect(d.Turn?.Id == first && d.Job(a)?.State == JobState.Working);
        var b = await run("screen", "b", D("reason", "mine"));
        Expect(b.Flag("waiting") == true && d.Turns.Count == 1, "not its turn yet");
        d.Stop(a);
        Expect(d.Turn == null && d.TurnOf(first)?.State == TurnState.Ended, "Stop takes the screen back");
        var second = await screen("b");
        var work = d.TurnOf(second)!.Job!.Value;
        d.Answer(second, true);
        Expect(d.Turn?.Id == second && d.IsTurn(work));
        await run("release_screen", "b", D("id", second));
        Expect(d.Job(work)?.State == JobState.Done, "it said nothing about its work but this");
        // A command that asked for it and was ended.
        c.Patience = 0.4;
        var lost = await screen("cli-9");
        await Eventually("nobody waits for it", () => d.TurnOf(lost)?.State == TurnState.Ended);
        var c3 = (await run("queue", "c", D("goal", "c", "where", "screen"))).Id();
        var third = await screen("c");
        d.Answer(third, true);
        await run("finish", "c", D("id", c3));
        Expect(d.Turn == null && d.Job(c3)?.State == JobState.Done);
        d.StopAll();
        c.StopAll();
    });
    /// <summary>An app is used on the user's own screen here, so only in a turn there, and never after it.</summary>
    [Fact] public void AnAppOnlyInATurnAtTheScreen() => Loop.Run(async () =>
    {
        var d = Of();
        var page = new Fake((1, "Next"));
        Pass? pass = null;
        var opened = 0;
        var c = new Commands(d, () => true, (t, p, _) => { if (t is Target.App) { opened++; pass = p; } return Task.FromResult<ISurface>(page); }, NoLogin);
        Task<JsonObject> run(string command, params object[] a) { var o = O(a); o["session"] = "a"; o["wait"] = 0; return c.Run(command, o, "Codex"); }
        await run("queue", "goal", "Draw a door", "where", "app");
        var no = await run("open", "address", "Notepad");
        Expect(no.Flag("failed") == true && no.Text("text")!.Contains("use_screen") && opened == 0, $"{no}");
        var turn = (await run("screen", "reason", "Draw a door")).Id();
        Expect((await run("open", "address", "Notepad")).Flag("failed") == true && opened == 0, "the user hasn't said yes yet");
        d.Answer(turn, true);
        Expect((await run("open", "address", "Notepad"))["failed"] == null && opened == 1 && pass is { IsOver: false, MayTouch: true });
        d.PauseTurn();
        c.Pause(true);
        Expect(pass!.Refusal != null, "the user has the mouse");
        c.Pause(false);
        d.ResumeTurn();
        Expect(pass.Refusal == null);
        d.TakeBack();
        Expect(pass.IsOver, "over at the same moment");
        Expect((await run("open", "address", "Notepad", "keep", true)).Flag("failed") == true && opened == 1);
        d.StopAll();
        c.StopAll();
    });
    [Fact] public void EndingLateStillClosesTheWindow() => Loop.Run(async () =>
    {
        var d = Of();
        var closed = 0;
        var (c, run) = Agents(d, new Fake { Told = s => { if (s == "close") closed++; } });
        var page = D("address", "https://a.example");
        var id = (await run("queue", "a", D("goal", "a", "where", "web"))).Id();
        await run("open", "a", page);
        d.End(id, JobState.Stopped, "Its turn ended."); // what doing nothing brings, but for an app, which then stays open
        Expect(closed == 0);
        Expect((await run("finish", "a", D("id", id))).Text("state") == "stopped");
        await Eventually("closed", () => closed > 0);
        // The same when it has looked at it once more since, which put that in line by itself.
        var late = (await run("queue", "h", D("goal", "h", "where", "web"))).Id();
        d.Stop(id);
        await run("open", "h", page);
        d.End(late, JobState.Stopped, "Its turn ended.");
        await run("look", "h", []);
        Expect(d.WorkOf("h")?.IsUnnamed == true);
        closed = 0;
        await run("finish", "h", D("id", late));
        await Eventually("closed too", () => closed > 0);
        Expect(d.WorkOf("h") == null);
        // No room for its window: no turn is spent on that.
        foreach (var w in new[] { "b", "c", "e", "f" }) { await run("open", w, page); d.End(d.Jobs[^1].Id, JobState.Stopped, "Its turn ended."); }
        var n = d.Jobs.Count;
        Expect(await Throws<Failure>(() => run("open", "g", page)));
        Expect(d.Jobs.Count == n && d.Active.Count == 0);
        d.StopAll();
        c.StopAll();
    });
    [Fact] public void ALongTasksAnswerStays() => Loop.Run(async () =>
    {
        var f = Temp();
        var w = new Work();
        var d = Of(w, f);
        var l = Mine(d, "long");
        await Eventually("begun", () => w.Go.ContainsKey(l));
        for (var i = 0; i < 201; i++) d.Stop(d.Add("x", "You", true, after: l).Id);
        w.End(l);
        await Eventually("ended", () => d.Job(l)?.IsOver ?? true);
        Expect(d.Job(l)?.Answer == "did long");
        File.Delete(f);
    });
    [Fact] public void AgentsSeeOnlyTheirSide() => Loop.Run(async () =>
    {
        var d = Of();
        var mine = Mine(d, "private");
        var on = true;
        var c = new Commands(d, () => on, (_, _, _) => throw new Failure("no"), NoLogin);
        Task<JsonObject> run(string command, params object[] a) => c.Run(command, O(a), "Claude");
        Expect(await Throws<Failure>(() => run("status", "id", mine)));
        Expect(await Throws<Failure>(() => run("stop", "id", mine)));
        Expect((await run("status"))["tasks"] is JsonArray { Count: 0 });
        var r = await run("do", "goal", "x", "wait", 0, "byUser", true);
        Expect(d.Job(r.Id())?.ByUser == false);
        // Each connection sees its own only.
        d.Stop(r.Id());
        int own = (await run("do", "goal", "y", "wait", 0, "session", "a")).Id(), turn = (await run("screen", "reason", "demo", "wait", 0, "session", "a")).Id();
        foreach (var (command, id) in new[] { ("status", own), ("stop", own), ("screen_status", turn), ("release_screen", turn) }) Expect(await Throws<Failure>(() => run(command, "id", id, "session", "b")), command);
        Expect((await run("status", "session", "a"))["tasks"] is JsonArray { Count: 1 });
        await run("close", "session", "a", "gone", true);
        Expect(d.Turns[^1].State == TurnState.Ended && d.Question == null, "nobody is left to use the screen");
        // Those that open nothing keep no place.
        d.StopAll();
        await Eventually("room", () => d.Active.Count == 0);
        for (var i = 0; i < 6; i++) { var o = await run("open", "address", "example.com", "session", $"n{i}", "wait", 0); Expect(o.Flag("failed") == true && o.Text("text")!.Contains("no"), $"{o}"); }
        Expect(c.Busy.Count == 0 && !d.Jobs.Any(j => j.IsUnnamed && !j.IsOver));
        foreach (var command in new[] { "answer", "permission", "settings", "yes" }) Expect(await Throws<Failure>(() => run(command, "id", 1)), command);
        Expect((await run("ping"))["busy"] != null);
        on = false;
        Expect(await Throws<Failure>(() => run("do", "goal", "x")));
        d.StopAll();
    });
    /// <summary>What agents get the user's attention for.</summary>
    [Fact] public void AnAgentCallsTheUser() => Loop.Run(async () =>
    {
        var d = new Desk(null, nothing);
        var c = new Commands(d, () => true, (_, _, _) => throw new Failure("no"), NoLogin);
        async Task<string?> need(string session, params object[] a) { var o = O(a); o["session"] = session; o["wait"] ??= 5; return (await c.Run("need", o, "Codex")).Text("state"); }
        async Task<Question> shown(Asks k) { await Eventually($"{k}", () => d.Question?.Kind == k); return d.Question!; }

        Expect(await need("a", "text", "Sign in to the console", "link", "https://console.example.com/in", "wait", 0.1) == "waiting");
        var q = await shown(Asks.Help);
        Expect(q is { Who: "Codex", Text: "Sign in to the console" } && q.Link?.Host == "console.example.com");
        Expect(await need("a", "text", "Sign in to the console", "wait", 0.1) == "waiting" && d.Questions.Count == 1, "calling again goes on waiting");

        // It may stay for long, so it holds up nothing.
        var risky = need("b", "text", "Deploy the site", "kind", "allow");
        var r = await shown(Asks.Approve);
        Expect(r.Text == "Deploy the site" && r.Detail.Contains("can’t check"));
        d.Answer(r.Id, false);
        Expect(await risky == "no");
        Expect(await Throws<Failure>(() => need("b", "text", "Deploy the site", "kind", "allow")), "not again at once");

        d.Answer((await shown(Asks.Help)).Id, true);
        Expect(await need("a", "text", "Sign in to the console") == "yes");
        foreach (var wrong in new[] { "http://example.com", "https://me@example.com", "file:///C:/", "x" }) Expect(await Throws<Failure>(() => need("c", "text", "x", "link", wrong)), wrong);

        // Gone with the agent, and with Stop.
        Expect(await need("d", "text", "x", "wait", 0.1) == "waiting");
        await c.Run("close", O("session", "d", "gone", true), "Codex");
        await Eventually("gone", () => d.Question == null);
        Expect(await need("e", "text", "x", "wait", 0.1) == "waiting");
        c.StopAll();
        await Eventually("gone too", () => d.Question == null);
    });
    /// <summary>After a crash one card says it, and nothing goes on by itself.</summary>
    [Fact] public void WhatWasStillGoingIsOffered() => Loop.Run(async () =>
    {
        var f = Temp();
        static Job job(int i, JobState state, double ago = 60, bool byUser = true, bool later = false) => new() { Id = i, Goal = $"wish {i}", From = byUser ? "You" : "Claude", ByUser = byUser, State = state, Started = later ? null : DateTime.UtcNow.AddSeconds(-ago), Later = later, Log = [$"step of {i}"] };
        File.WriteAllText(f, System.Text.Json.JsonSerializer.Serialize(new[] { job(1, JobState.Working), job(2, JobState.Done), job(3, JobState.Asking), job(4, JobState.Working, ago: 20_000), job(5, JobState.Working, byUser: false), job(6, JobState.Waiting, later: true) }));
        List<int> began = [];
        var d = new Desk(f, (j, _, _) => { began.Add(j.Id); return Task.FromResult(new Finish(JobState.Done, "x")); });
        Expect(d.CutOff.SequenceEqual([1, 3]) && d.Job(4)?.Cut == true && d.Job(6)?.State == JobState.Paused && d.Job(1)?.State == JobState.Stopped, string.Join(' ', d.CutOff));
        await Task.Delay(50);
        Expect(began.Count == 0);
        d.FurtherCutOff();
        await Eventually("both go on", () => began.Count == 2);
        Expect(d.CutOff.Count == 0 && began.Select(i => d.Job(i)?.Follows ?? 0).Order().SequenceEqual([1, 3]) && d.Job(1)?.Cut == false);
        Expect(new Desk(f, (_, _, _) => Task.FromResult(new Finish(JobState.Done, ""))).CutOff.All(i => i is not (1 or 3)), "once");
        File.Delete(f);
    });
}
