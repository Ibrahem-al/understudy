namespace Understudy.Tests;

/// <summary>Several tasks of the user's at once, pausing, and what the user says in between.</summary>
public sealed class LineTests : Checks
{
    /// <summary>Runs until told to end, and passes its gate the way the real one does before each click.</summary>
    private sealed class Work
    {
        public Dictionary<int, JobState> End { get; } = [];
        public Dictionary<int, int> Steps { get; } = [];
        public Dictionary<int, List<string>> Heard { get; } = [];
        public HashSet<int> Asks { get; } = [];
        public Desk Desk { get; set; } = null!;
        public int Of(int id) => Steps.GetValueOrDefault(id);
        public async Task<Finish> Run(Job j, Asking ask, CancellationToken stop)
        {
            while (!End.ContainsKey(j.Id))
            {
                try { await Desk.Gate(j.Id, stop); } catch (OperationCanceledException) { return new(JobState.Stopped, ""); }
                if (!Heard.TryGetValue(j.Id, out var h)) Heard[j.Id] = h = [];
                h.AddRange(Desk.ReadNews(j.Id));
                Steps[j.Id] = Of(j.Id) + 1;
                await Task.Delay(10, CancellationToken.None);
            }
            return new(End[j.Id], $"did {j.Wish}");
        }
    }
    private static (Desk, Work) Of() { var w = new Work(); w.Desk = new Desk(null, w.Run); return (w.Desk, w); }
    private static int Mine(Desk d, string goal, int? with = null, int? after = null, bool later = false) => d.Add(goal, "You", true, with: with, after: after, later: later).Id;

    /// <summary>What they ask for begins at once, however much is going on. Only so many can be open, and there the newest comes first.</summary>
    [Fact] public void AtOnceAndTheRestInLine() => Loop.Run(async () =>
    {
        var (d, w) = Of();
        int[] a = [.. Enumerable.Range(1, 6).Select(i => Mine(d, $"t{i}"))];
        var theirs = d.Add("x", "Codex", false).Id;
        Expect(d.Active.Select(j => j.Id).SequenceEqual(a) && d.Waiting.Select(j => j.Id).SequenceEqual([theirs]));
        int[] b = [.. Enumerable.Range(7, 3).Select(i => Mine(d, $"t{i}"))];
        Expect(d.Waiting.Select(j => j.Id).SequenceEqual([b[2], b[1], b[0], theirs]) && d.Job(b[2])?.Why == "6 tasks are open already");
        Expect(d.Move(b[0], int.MinValue) == 1 && d.Waiting.Select(j => j.Id).SequenceEqual([b[0], b[2], b[1], theirs]) && d.Move(a[0], 1) == null);
        Expect(d.Lines.Select(l => l.Id).SequenceEqual([.. a, b[0], b[2], b[1], theirs]) && !d.Lines[6].CanGoUp && !d.Lines[9].CanGoDown && d.Lines[6].IsInLine && !d.Lines[0].IsInLine);
        w.End[a[1]] = JobState.Done;
        await Eventually("the next one begins", () => d.Job(b[0])?.State == JobState.Working);
        Expect(d.Waiting.Select(j => j.Id).SequenceEqual([b[2], b[1], theirs]));
        d.Stop(b[2]);
        Expect(d.Job(b[2])?.Answer == "Stopped." && d.Waiting.Count == 2);
        d.StopAll();
        await Eventually("all gone", () => d.Active.Count == 0 && d.Lines.Count == 0);
        Expect(w.Of(theirs) == 0 && w.Of(b[1]) == 0, "stopping everything starts nothing");
    });

    // MARK: Who has an app

    private const string app = "app Drawing";
    /// <summary>Works in one app in front of the user, one step after the other, as the real one does.</summary>
    private (Desk, Work) Screen(string? file = null, int step = 20, bool inApp = false)
    {
        var w = new Work();
        var d = w.Desk = new Desk(file, async (j, ask, stop) =>
        {
            var d = w.Desk;
            try
            {
                await d.Take(app, j.Id, stop);
                while (!w.End.ContainsKey(j.Id))
                {
                    await d.Gate(j.Id, stop);
                    if (w.Asks.Remove(j.Id)) { await ask(Asks.Approve, "Send it?", ""); continue; }
                    d.Step(j.Id, true, inApp);
                    if (inApp) Expect(d.Holder(app) == j.Id);
                    await Task.Delay(step, stop);
                    d.Step(j.Id, false);
                    w.Steps[j.Id] = w.Of(j.Id) + 1;
                }
            }
            catch (OperationCanceledException) { return new(JobState.Stopped, ""); }
            return new(w.End[j.Id], $"did {j.Wish}");
        });
        d.IsFront = _ => true;
        return (d, w);
    }
    /// <summary>A new one is on at once. The one before steps aside between two steps and goes on by itself.</summary>
    [Fact] public void TheNewestIsInFrontAndTheOthersGoOn() => Loop.Run(async () =>
    {
        var (d, w) = Screen();
        var a = Mine(d, "a");
        await Eventually("works", () => w.Of(a) > 1);
        var back = 0;
        d.CameBack[a] = () => { back++; return Task.CompletedTask; };
        var b = Mine(d, "b");
        await Eventually("the new one has the screen", () => d.Holder(app) == b && w.Of(b) > 1);
        Expect(d.IsAside(a) && d.Job(a) is { State: JobState.Waiting, Why: "it goes on after “b”" } && d.Lines[0].Status == "waiting: it goes on after “b”" && back == 0);
        var n = w.Of(a);
        var c = Mine(d, "c");
        await Eventually("and the next", () => d.Holder(app) == c);
        Expect(d.IsAside(a) && d.IsAside(b) && w.Of(a) == n);
        w.End[c] = JobState.Done;
        await Eventually("the newer one first", () => d.Holder(app) == b && !d.IsAside(b));
        Expect(d.IsAside(a) && w.Of(a) == n);
        w.End[b] = JobState.Done;
        await Eventually("and then the first", () => d.Holder(app) == a && w.Of(a) > n);
        Expect(back == 1 && d.Job(a) is { State: JobState.Working, Why: "" } && !d.IsAside(a));
        w.End[a] = JobState.Done;
        await Eventually("over", () => d.Job(a)?.State == JobState.Done);
        Expect(!d.IsUserWatching);
    });
    /// <summary>One that they have paused is nothing that an agent waits for.</summary>
    [Fact] public void APausedOneHoldsNobodyUp() => Loop.Run(async () =>
    {
        var (d, w) = Screen();
        var a = Mine(d, "a");
        await Eventually("works", () => w.Of(a) > 1);
        var b = Mine(d, "b");
        await Eventually("aside", () => d.IsAside(a) && w.Of(b) > 1);
        d.GiveScreen(60);
        var t = d.AskForScreen("Codex", "x", 1);
        w.End[b] = JobState.Done;
        d.Pause(a);
        await Eventually("the agent's turn", () => d.TurnOf(t.Id)?.State == TurnState.Granted && !d.IsUserWatching);
        d.StopAll();
    });
    /// <summary>Two things in one breath: the first one stays in front until it is done, unless they ask for something new.</summary>
    [Fact] public void SaidInOneBreath() => Loop.Run(async () =>
    {
        var (d, w) = Screen();
        int a = Mine(d, "a"), b = Mine(d, "b", with: a), c = Mine(d, "c", with: b);
        await Eventually("in their order", () => w.Of(a) > 1 && d.Job(b)?.State == JobState.Waiting && d.Job(c)?.State == JobState.Waiting);
        Expect(d.Job(b)?.Why == "it comes after “a”" && w.Of(b) == 0 && w.Of(c) == 0);
        var e = Mine(d, "e");
        await Eventually("the new one", () => d.Holder(app) == e);
        w.End[e] = JobState.Done;
        await Eventually("back to the first", () => d.Holder(app) == a);
        w.End[a] = JobState.Done;
        await Eventually("then the second", () => d.Holder(app) == b && w.Of(b) > 1);
        Expect(w.Of(c) == 0);
        d.StopAll();
    });
    /// <summary>A step in an app has the user's own mouse, so it is finished first. A page that loads for long is not waited for.</summary>
    [Fact] public void AStepIsFinishedFirst() => Loop.Run(async () =>
    {
        foreach (var inApp in new[] { true, false })
        {
            var (d, w) = Screen(step: 2500, inApp: inApp);
            var a = Mine(d, "a");
            await Eventually("works", () => d.Holder(app) == a);
            await Task.Delay(100);
            var began = Awake.Now;
            var b = Mine(d, "b");
            await Eventually("has it", () => d.Holder(app) == b, 400);
            var took = Awake.Now - began;
            Expect(inApp ? took > 1.6 && w.Of(a) == 1 : took is > 1.3 and < 2.2 && w.Of(a) == 0, $"{inApp} {took}");
            d.StopAll();
        }
    });
    /// <summary>One that waits for an answer, or that they have paused, is in nobody's way. With the answer it is the one they want now.</summary>
    [Fact] public void WhatWaitsForThemHoldsUpNothing() => Loop.Run(async () =>
    {
        var (d, w) = Screen();
        var a = Mine(d, "a");
        await Eventually("works", () => w.Of(a) > 1);
        w.Asks.Add(a);
        await Eventually("asks", () => d.Question != null);
        var b = Mine(d, "b");
        await Eventually("works meanwhile", () => w.Of(b) > 1);
        Expect(d.Job(a)?.State == JobState.Asking && d.Question != null);
        d.Answer(d.Question!.Id, true);
        await Eventually("goes on", () => d.Holder(app) == a && d.IsAside(b));
        d.Pause(a);
        await Eventually("gives it back", () => d.Holder(app) == b && d.Job(b)?.State == JobState.Working);
        Expect(d.Job(a)?.State == JobState.Paused);
        d.Resume(a);
        await Eventually("they want this one now", () => d.Holder(app) == a);
        d.Stop(a);
        await Eventually("and the other to its end", () => d.Holder(app) == b);
        d.StopAll();
    });

    // MARK: Later

    [Fact] public void LaterComesAfterEverythingElse() => Loop.Run(async () =>
    {
        var f = Temp();
        var (d, w) = Screen(f);
        int a = Mine(d, "a"), l = Mine(d, "l", later: true), m = Mine(d, "m", later: true);
        Expect(d.Job(l) is { State: JobState.Waiting, Why: "it comes after “a”" } && !d.IsKept(l) && d.Waiting.Select(j => j.Id).SequenceEqual([l, m]));
        var b = Mine(d, "b");
        await Eventually("at once", () => d.Holder(app) == b);
        w.End[b] = JobState.Done;
        await Eventually("the first goes on", () => d.Holder(app) == a);
        Expect(d.Job(l)?.Started == null);
        w.End[a] = JobState.Done;
        await Eventually("now it is its turn, and by itself", () => d.Holder(app) == l);
        Expect(d.Job(m) is { Started: null, Why: "it comes after “l”" });
        w.End[l] = JobState.Done;
        await Eventually("one after the other", () => d.Holder(app) == m);
        w.End[m] = JobState.Done;
        await Eventually("all done", () => d.Job(m)?.State == JobState.Done);
        // With nothing else going on it waits until they say go, and holds up nothing meanwhile.
        int k = Mine(d, "k", later: true), n = Mine(d, "n", later: true);
        Expect(d.IsKept(k) && d.IsKept(n) && d.Job(k)?.Started == null && d.Lines.Select(x => x.Status).SequenceEqual(["kept for later", "kept for later"]));
        var e = Mine(d, "e");
        await Eventually("at once", () => d.Holder(app) == e);
        w.End[e] = JobState.Done;
        await Eventually("done", () => d.Job(e)?.State == JobState.Done);
        await Task.Delay(150);
        Expect(d.IsKept(k) && d.IsKept(n));
        // Still there after a restart, where everything else that wasn't finished is over.
        d.Add("x", "Codex", false);
        var (d2, w2) = Screen(f);
        Expect(d2.IsKept(k) && d2.IsKept(n) && d2.Lines.Count == 2);
        // "Do what is on my list."
        Expect(d.BeginKept().SequenceEqual([k, n]));
        await Eventually("the first", () => d.Holder(app) == k);
        Expect(d.Job(n)?.Why == "it comes after “k”");
        w.End[k] = JobState.Done;
        await Eventually("then the other", () => d.Holder(app) == n);
        d.StopAll();
        w2.End[n] = JobState.Done;
        d2.Resume(n);
        await d2.Wait(n, 3);
        Expect(d2.Job(n)?.State == JobState.Done && d2.IsKept(k), "one alone, by its button");
        File.Delete(f);
    });
    [Fact] public void NowTakesALaterBack() => Loop.Run(async () =>
    {
        var (d, w) = Screen();
        int a = Mine(d, "a"), l = Mine(d, "l", later: true);
        await Eventually("works", () => w.Of(a) > 1);
        d.Now(l);
        await Eventually("at once", () => d.Holder(app) == l && d.IsAside(a));
        Expect(d.Job(l)?.Later == false);
        d.StopAll();
    });
    [Fact] public void OneAfterTheOther() => Loop.Run(async () =>
    {
        var (d, w) = Of();
        var a = Mine(d, "book it");
        int b = Mine(d, "tell her", after: a), c = Mine(d, "and him", after: b);
        Expect(d.Job(b) is { State: JobState.Waiting, Why: "it comes after “book it”" });
        w.End[a] = JobState.Done;
        await Eventually("it follows", () => d.Job(b)?.State == JobState.Working);
        w.End[b] = JobState.Failed;
        await Eventually("nothing follows a failure", () => d.Job(c)?.State == JobState.Stopped);
        Expect(d.Job(c)?.Answer == "The task before it didn't work." && w.Of(c) == 0);
    });
    [Fact] public void APauseHoldsTheNextStep() => Loop.Run(async () =>
    {
        var (d, w) = Of();
        var a = Mine(d, "a");
        await Eventually("runs", () => w.Of(a) > 2);
        d.Pause(a);
        await Task.Delay(150);
        var n = w.Of(a);
        Expect(d.Job(a)?.State == JobState.Paused);
        d.Tell(a, "only the blue ones");
        await Task.Delay(150);
        Expect(w.Of(a) == n && d.HasNews(a) && d.Job(a)?.Wish == "a\nLater the user added: only the blue ones");
        // Its place is free meanwhile.
        int[] more = [Mine(d, "b"), Mine(d, "b"), Mine(d, "b")];
        Expect(more.All(i => d.Job(i)?.State == JobState.Working));
        d.Resume(a);
        await Eventually("goes on and reads it", () => w.Heard[a].SequenceEqual(["only the blue ones"]) && d.Job(a)?.State == JobState.Working);
        w.End[a] = JobState.Done;
        await Eventually("over", () => d.Job(a)?.State == JobState.Done);
        Expect(!d.Tell(a, "too late"));
        for (var i = 0; i < 3; i++) Mine(d, "b");
        int l = Mine(d, "c"), last = Mine(d, "d");
        Expect(d.Waiting.Select(j => j.Id).SequenceEqual([last, l]), "six are open");
        d.Pause(last);
        d.Stop(more[0]);
        await Eventually("a paused one is passed over", () => d.Job(l)?.State == JobState.Working && d.Job(more[0])?.State == JobState.Stopped);
        Expect(d.Job(last)?.State == JobState.Paused && w.Of(last) == 0);
        // All at once: no place gets free in between for one that is only waiting.
        int[] some = [.. Enumerable.Range(0, 4).Select(_ => Mine(d, "e"))], unbegun = [.. some.Where(i => w.Of(i) == 0 && d.Job(i)?.Started == null)];
        d.Pause([.. d.Jobs.Where(j => !j.IsOver).Select(j => j.Id)]);
        Expect(unbegun.Length > 0 && unbegun.All(i => d.Job(i) is { Started: null, State: JobState.Paused }));
        d.Stop(some);
        d.Resume([.. d.Jobs.Where(j => j.Id != last && j.State == JobState.Paused).Select(j => j.Id)]);
        d.Resume(last);
        d.Stop(more[1]);
        await Eventually("until it may", () => d.Job(last)?.State == JobState.Working);
        d.StopAll();
    });
    /// <summary>A changed task may not go on with a yes to the old one.</summary>
    [Fact] public void NewWordsTakeAQuestionBack() => Loop.Run(async () =>
    {
        List<string> ended = [];
        var d = new Desk(null, async (_, ask, _) =>
        {
            try { ended.Add(await ask(Asks.Approve, "Send it on Monday?", "") ? "yes" : "no"); } catch (Withdrawn) { ended.Add("withdrawn"); } catch (OperationCanceledException) { ended.Add("stopped"); }
            return new(JobState.Done, "");
        });
        var a = Mine(d, "send it");
        await Eventually("asks", () => d.Question != null);
        Expect(d.Job(a)?.State == JobState.Asking);
        d.Tell(a, "make it Tuesday");
        await Eventually("taken back", () => ended.SequenceEqual(["withdrawn"]));
        Expect(d.Question == null);
    });
    [Fact] public void OneThingServesOneTaskAtATime() => Loop.Run(async () =>
    {
        List<int> got = [];
        HashSet<int> go = [];
        Desk? desk = null;
        var d = desk = new Desk(null, async (j, _, stop) =>
        {
            try { await desk!.Hold("login a.com", "login", j.Id, stop); got.Add(j.Id); while (!go.Contains(j.Id)) await Task.Delay(10, stop); } catch (OperationCanceledException) { return new(JobState.Stopped, ""); }
            return new(JobState.Done, "");
        });
        int a = Mine(d, "one"), b = Mine(d, "two");
        await Eventually("one has it", () => got.SequenceEqual([a]) && d.Job(b)?.State == JobState.Waiting);
        Expect(d.Job(b)?.Why == "“one” is using the same login" && d.Lines[^1].Status == "waiting: “one” is using the same login");
        go.Add(a);
        await Eventually("then the other", () => got.SequenceEqual([a, b]) && d.Job(b)?.State == JobState.Working);
        go.Add(b);
        await Eventually("both done", () => d.Job(b)?.State == JobState.Done);
    });
    [Fact] public void TheUserGivesTheScreenAheadAndTakesItBack() => Loop.Run(() =>
    {
        var d = new Desk(null, (_, _, _) => Task.FromResult(new Finish(JobState.Done, "")));
        Expect(d.AskForScreen("Codex", "a", 1).State == TurnState.Waiting);
        d.GiveScreen(15);
        Expect(d.Turn?.Reason == "a" && d.Question == null && d.IsScreenOpen, "whoever waits gets it");
        d.PauseTurn();
        Expect(d.Turn?.IsPaused == true);
        d.ResumeTurn();
        Expect(d.Turn?.IsPaused == false);
        var b = d.AskForScreen("Claude", "b", 1);
        Expect(b.State == TurnState.Waiting, "one at a time");
        d.EndTurn(d.Turn!.Id, "done");
        Expect(d.Turn?.Id == b.Id);
        d.TakeBack();
        Expect(d.Turn == null && !d.IsScreenOpen && d.Turns[^1].Note == "the user took their screen back");
        Expect(d.AskForScreen("Codex", "c", 1).State == TurnState.Waiting && d.Question?.Text == "c", "and has to ask again");
        return Task.CompletedTask;
    });
    /// <summary>Said later, it counts for this task only, and the last word counts.</summary>
    [Fact] public void TheLastWordCounts() => Loop.Run(() =>
    {
        var d = new Desk(null, async (_, _, stop) => { try { await Task.Delay(30_000, stop); } catch (OperationCanceledException) { } return new(JobState.Done, ""); });
        int a = Mine(d, "find a video"), b = Mine(d, "find another");
        Expect(d.Job(a)?.Background == null);
        d.Tell(a, "do that in the background");
        Expect(d.Job(a)?.Background == true && d.Job(b)?.Background == null);
        d.Tell(a, "the one with the dog");
        Expect(d.Job(a)?.Background == true);
        d.ReadNews(a);
        d.Tell(a, "no, open it");
        Expect(d.Job(a)?.Background == false && d.HasNews(a) && !d.HasOtherNews(a));
        d.Tell(a, "stop, not that one");
        Expect(d.Job(a)?.Background == false && d.HasOtherNews(a), "it hasn't read that yet");
        d.StopAll();
        return Task.CompletedTask;
    });
    [Fact] public void TheUsersHand()
    {
        var j = new Hand();
        Expect(j.Hear(Hand.Kind.Move, 1, 2) == Hand.Verdict.Nothing && j.Hear(Hand.Kind.Move, 1.1, 2) == Hand.Verdict.Nothing && j.Hear(Hand.Kind.Move, 1.2, 3) == Hand.Verdict.Touched);
        var still = new Hand();
        for (var i = 0; i < 20; i++) Expect(still.Hear(Hand.Kind.Move, i, 2) == Hand.Verdict.Nothing, "a hand that only rests there");
        Expect(still.Hear(Hand.Kind.Press, 30) == Hand.Verdict.Touched && still.Hear(Hand.Kind.Escape, 31) == Hand.Verdict.Touched && still.Hear(Hand.Kind.Escape, 31.6) == Hand.Verdict.Ended && still.Hear(Hand.Kind.Escape, 40) == Hand.Verdict.Touched);
    }
}
