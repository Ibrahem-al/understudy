using System.Text.Json;
using System.Text.Json.Serialization;

namespace Understudy;

/// <summary>Where an agent does its work.</summary>
[JsonConverter(typeof(JsonStringEnumConverter<Place>))]
public enum Place { Web, App, Studio, Screen }
public static class Places
{
    public static string Words(this Place p) => p switch { Place.Web => "a hidden web page", Place.App => "an app on your screen", Place.Studio => "Roblox Studio on your screen", _ => "your screen and cursor" };
    public static Place? Read(string? s) => s switch { "web" => Place.Web, "app" => Place.App, "studio" => Place.Studio, "screen" => Place.Screen, _ => null };
}

[JsonConverter(typeof(JsonStringEnumConverter<JobState>))]
public enum JobState { Waiting, Working, Asking, Paused, Done, Failed, Stopped }

/// <summary>One task. The user's own are done by the app's model. An agent's is only its place in line: when its turn comes, the agent does the work itself.</summary>
public sealed record Job
{
    public int Id { get; init; }
    public string From { get; init; } = "";
    public string Goal { get; init; } = "";
    public Place? Place { get; init; }
    /// <summary>Put in line by an agent's first step here, not by the agent in words of its own.</summary>
    [JsonIgnore] public bool IsUnnamed { get; init; }
    /// <summary>Typed by the user in this app. Never true for anything that came through the connection for agents.</summary>
    public bool ByUser { get; init; }
    public JobState State { get; init; } = JobState.Waiting;
    public string Answer { get; init; } = "";
    public string? Page { get; init; }
    public DateTime Created { get; init; } = DateTime.UtcNow;
    public DateTime? Started { get; init; }
    public DateTime? Ended { get; init; }
    public double Dollars { get; init; }
    public int Steps { get; init; }
    public List<string> Log { get; init; } = [];
    /// <summary>The task that has to be done first.</summary>
    public int? After { get; init; }
    /// <summary>The user has said "later" or "add it to the list": it comes after everything else of theirs. When nothing else of theirs was going on, it waits for their go.</summary>
    public bool Later { get; init; }
    /// <summary>Which connection an agent's task came from. Only that one can ask about it or stop it.</summary>
    public string? Owner { get; init; }
    /// <summary>What the user said about it later, oldest first.</summary>
    public List<string> Added { get; init; } = [];
    /// <summary>Its page was opened in the user's own browser, because they wanted to see it.</summary>
    public bool Opened { get; init; }
    /// <summary>The user said not to open its page (true), or to open it after all (false).</summary>
    public bool? Background { get; init; }
    /// <summary>It ended before it was finished, because of the time, its steps or something with Claude, and could go on.</summary>
    public bool Cut { get; init; }
    /// <summary>The task that this one goes on with.</summary>
    public int? Follows { get; init; }
    /// <summary>The sites and apps it has read, and of these the ones where that was the user's alone. A task that goes on with it begins with them.</summary>
    public List<string> Seen { get; init; } = [];
    public List<string> Read { get; init; } = [];
    /// <summary>What it does right now, and why it waits. In our own words, never a page's.</summary>
    [JsonIgnore] public string Doing { get; init; } = "";
    [JsonIgnore] public string Why { get; init; } = "";
    [JsonIgnore] public bool IsOver => State is JobState.Done or JobState.Failed or JobState.Stopped;
    /// <summary>What it is called where it shows: a change is part of what was asked for.</summary>
    [JsonIgnore] public string Title => string.Join(" · ", new[] { Goal }.Concat(Added));
    /// <summary>The goal with everything the user added.</summary>
    [JsonIgnore] public string Wish => string.Join('\n', new[] { Goal }.Concat(Added.Select(a => "Later the user added: " + a)));
}

/// <summary>A task as the list shows it. <c>IsInLine</c>: not begun yet.</summary>
public sealed record TaskLine(int Id, string Title, string Status, JobState State, bool ByUser, bool CanGoUp = false, bool CanGoDown = false, bool IsInLine = false);

/// <summary>What the user is asked. For their own tasks, in front of them: <c>SiteOnce</c> and <c>AppOnce</c> ask about mail and messages that they haven't named, on a site
/// and in an app. <c>YourTurn</c> waits until they have signed in, and <c>Prove</c> until a page believes that they are human.</summary>
public enum Asks { Approve, SiteOnce, AppOnce, YourTurn, Prove, Screen, Help }

/// <summary>Something only the user can decide.</summary>
public sealed record Question(int Id, Asks Kind, string Who, string Text, string Detail)
{
    /// <summary>The task that asks. None for an agent that works with its own clicks.</summary>
    public int? Job { get; init; }
    /// <summary>For help: the page where the user can do it.</summary>
    public Uri? Link { get; init; }
    /// <summary>The connection that asks, for an agent's own work, and since when.</summary>
    public string Owner { get; init; } = "";
    public DateTime At { get; init; } = DateTime.UtcNow;
    /// <summary>An agent's call for the user. It stays when the agent ends the piece of work it came from.</summary>
    public bool IsCall { get; init; }
    /// <summary>The hidden page with the button marked that a yes presses. Never kept in a file.</summary>
    public byte[]? Picture { get; init; }
}

public enum TurnState { Waiting, Granted, Ended }
/// <summary>A turn at the user's own screen.</summary>
public sealed record Turn(int Id, string Who, string Reason, double Minutes)
{
    public string Owner { get; init; } = "";
    /// <summary>The agent's entry in the line that it belongs to. Ends with it.</summary>
    public int? Job { get; init; }
    public TurnState State { get; init; } = TurnState.Waiting;
    public string Note { get; init; } = "";
    public DateTime? Until { get; init; }
    /// <summary>Given because the user was away, so it ends when they are back.</summary>
    public bool WhileAway { get; init; }
    /// <summary>The user moved the mouse or pressed a key.</summary>
    public bool IsPaused { get; init; }
}

public sealed record Finish(JobState State, string Answer, string? Page = null, bool IsOpen = false, bool IsCut = false, double Dollars = 0, int Steps = 0, List<string>? Log = null, List<string>? Seen = null, List<string>? Read = null);
public delegate Task<bool> Asking(Asks kind, string question, string detail);
/// <summary>Does a task of the user's. <paramref name="stop"/> is called off when they stop it.</summary>
public delegate Task<Finish> Worker(Job job, Asking ask, CancellationToken stop);

/// <summary>The queue: which tasks run, what the user is asked, and whose turn it is at the screen. All of it on one thread.</summary>
public sealed class Desk
{
    public Action Changed { get; set; } = () => { };
    /// <summary>Called at once when a turn at the screen ends, before anybody is told.</summary>
    public Action<int> TurnEnded { get; set; } = _ => { };
    /// <summary>Whether an agent is in the middle of something in its turn: a step, a question, or the user's screen.</summary>
    public Func<string, bool> IsAtWork { get; set; } = _ => false;
    /// <summary>The user has stopped an agent's work (<c>byUser</c>), also work that was still waiting, or its turn is over because it did nothing.</summary>
    public Action<string, bool, bool> Lost { get; set; } = (_, _, _) => { };
    /// <summary>What an entry of an agent's says when the user has stopped it.</summary>
    public const string StoppedByUser = "Stopped by the user.";
    /// <summary>Agents whose turn it is, and when they last did something. One that does nothing for so long loses its turn: sooner when others wait.</summary>
    private readonly Dictionary<int, DateTime> quiet = [];
    private bool isChecking;
    public (double Others, double Alone) Patience { get; set; } = (180, 600);
    /// <summary>Whether the user's own mouse and keys are being listened to, which is surer than how long the PC has been idle.</summary>
    public Func<bool> IsWatched { get; set; } = () => false;
    private readonly List<Job> jobs = [];
    private readonly List<Question> questions = [];
    private readonly List<Turn> turns = [];
    public IReadOnlyList<Job> Jobs => jobs;
    public IReadOnlyList<Question> Questions => questions;
    public IReadOnlyList<Turn> Turns => turns;
    private readonly string? file;
    private readonly Worker worker;
    private readonly int atOnce;
    private readonly Func<double> away;
    private readonly Func<bool> locked;
    /// <summary>Tasks that have begun. An agent's only keeps its place here.</summary>
    private readonly Dictionary<int, CancellationTokenSource> running = [];
    private readonly Dictionary<int, TaskCompletionSource<bool>> answers = [];
    private int last;
    /// <summary>Tasks that haven't begun, in the order they will. Those that are paused, and what the user said that a task hasn't read yet.</summary>
    private readonly List<int> line = [];
    private readonly HashSet<int> paused = [];
    private readonly Dictionary<int, List<string>> news = [];
    /// <summary>What only one task at a time may use, with the task that has it.</summary>
    private readonly Dictionary<string, int> holds = [];
    private readonly Dictionary<int, string> wants = [];
    /// <summary>So many may be begun at all, with those that are paused or wait for an answer. Each has windows open, which take memory. The user's own start at once up to here.</summary>
    internal const int Begun = 6;
    /// <summary>Agents' tasks leave room for the user's own, also when all of theirs wait for an answer.</summary>
    internal const int BegunByAgents = 3;
    private CancellationTokenSource? clock;
    private double pace;

    /// <param name="away">The time in seconds since the user last touched the PC.</param>
    public Desk(string? file, Worker worker, int atOnce = 2, Func<double>? away = null, Func<bool>? locked = null)
    {
        (this.file, this.worker, this.atOnce, this.away, this.locked) = (file, worker, atOnce, away ?? (() => 0), locked ?? (() => false));
        if (file == null) return;
        List<Job>? old = null;
        try { old = JsonSerializer.Deserialize<List<Job>>(File.ReadAllText(file)); } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
        var left = (old ?? []).Where(j => j.ByUser && !j.IsOver).Select(j => j.Id).ToList();
        // What the user has put on their list for later is still there.
        jobs = [.. (old ?? []).Select(j => j.IsOver ? j : j is { ByUser: true, Later: true, Started: null } ? j with { State = JobState.Paused } : j with { State = JobState.Stopped, Answer = "The app was closed before this was finished.", Ended = j.Ended ?? j.Started ?? j.Created, Cut = j.ByUser })];
        last = jobs.Select(j => j.Id).DefaultIfEmpty().Max();
        line = [.. jobs.Where(j => !j.IsOver).Select(j => j.Id)];
        paused = [.. line];
        CutOff = [.. left.Where(i => Job(i) is { Cut: true } j && (DateTime.UtcNow - (j.Ended ?? j.Created)).TotalSeconds < 10_800)];
    }
    /// <summary>What they had asked for that was still going when the app was last closed, or crashed, and that they haven't gone on with yet. Nothing goes on by itself.</summary>
    public IReadOnlyList<int> CutOff { get; private set; } = [];
    public void FurtherCutOff() { foreach (var i in CutOff) Further(i); CutOff = []; }

    private int Number() => ++last;
    public Job? Job(int id) => jobs.FirstOrDefault(j => j.Id == id);
    private Job? Job(int? id) => id is { } i ? Job(i) : null;
    public List<Job> Active => [.. jobs.Where(j => running.ContainsKey(j.Id) && !j.IsOver)];
    /// <summary>Not begun yet, the next one first.</summary>
    public List<Job> Waiting => [.. line.Select(Job).OfType<Job>()];
    /// <summary>The user is asked one thing at a time, and first what their own tasks need. This order is the only one: the pill and the window both go by it.</summary>
    public Question? Question => Asking.FirstOrDefault();
    /// <summary>Everything that can be answered now, the next one first. About the screen only while nobody has it. A call for help can stay for long, so it comes last.</summary>
    public List<Question> Asking
    {
        get
        {
            int? rank(Question q)
            {
                var own = Job(q.Job)?.ByUser == true ? 0 : 10;
                return q.Kind switch
                {
                    Asks.Approve or Asks.SiteOnce or Asks.AppOnce => own,
                    Asks.YourTurn or Asks.Prove => own + 1,
                    Asks.Screen => Turn == null && !IsUserWatching ? own + 3 : null,
                    _ => own + 4,
                };
            }
            return [.. questions.Select(q => (Q: q, Rank: rank(q))).Where(x => x.Rank != null).OrderBy(x => x.Rank).Select(x => x.Q)];
        }
    }
    /// <summary>What shows in the pill. While a task of theirs waits for something that takes them a while, the next question that is only a yes or a no stands under it.</summary>
    public List<Question> Shown
    {
        get
        {
            var all = Asking;
            return all is [{ Kind: Asks.YourTurn or Asks.Prove } first, ..] && all.Skip(1).FirstOrDefault(q => q.Kind is Asks.Approve or Asks.SiteOnce or Asks.AppOnce) is { } next ? [first, next] : [.. all.Take(1)];
        }
    }
    public Turn? Turn => turns.FirstOrDefault(t => t.State == TurnState.Granted);
    public Turn? TurnOf(int id) => turns.FirstOrDefault(t => t.Id == id);

    // Tasks

    /// <summary>What the user asks for begins at once, before agents' work, and side by side with what they asked for earlier: where both need the same thing, such as one app,
    /// the earlier one steps aside and goes on by itself afterwards. Only their own words put it off: <paramref name="after"/> a task that has to be done first, or <paramref name="later"/>
    /// than everything else of theirs. <paramref name="with"/> is the task they asked for in the same breath, which goes first where only one can.</summary>
    public Job Add(string goal, string from, bool byUser, int? after = null, int? with = null, bool later = false, bool? background = null, string? owner = null, Place? place = null, bool isUnnamed = false, bool isPaused = false, List<string>? added = null, int? follows = null)
    {
        var j = new Job { Id = Number(), Goal = goal, From = from, ByUser = byUser, After = after, Owner = owner, Place = place, IsUnnamed = isUnnamed, Added = added ?? [], Follows = follows };
        if (isPaused) { j = j with { State = JobState.Paused }; paused.Add(j.Id); } // it begins when the user lets it
        if (byUser)
        {
            // What they said last counts, and that is known when it goes on with something.
            j = j with { Background = added != null ? background : background == true || Words.Background(goal) == true ? true : null };
            if (later)
            {
                j = j with { Later = true };
                if (!jobs.Any(o => o.ByUser && !o.IsOver && !IsKept(o.Id))) { j = j with { State = JobState.Paused }; paused.Add(j.Id); }
            }
            Rank(j.Id, with);
        }
        jobs.Add(j);
        // The user's own go before those of agents.
        var ofAgents = line.FindIndex(i => Job(i)?.ByUser == false);
        line.Insert(!byUser ? line.Count : !later && after == null ? 0 : ofAgents >= 0 ? ofAgents : line.Count, j.Id);
        Next();
        Save();
        return Job(j.Id)!;
    }

    /// <summary>The same once more, with everything they had changed about it.</summary>
    public Job? Again(int id) => Job(id) is { ByUser: true, IsOver: true } j ? Add(j.Goal, "You", true, background: j.Background, added: j.Added) : null;
    /// <summary>Goes on with one that ended before it was finished. The new one is told what was done already.</summary>
    public Job? Further(int id)
    {
        if (Job(id) is not { ByUser: true, IsOver: true, Cut: true } j) return null;
        Edit(id, o => o with { Cut = false });
        return Add(j.Goal, j.From, true, background: j.Background, added: j.Added, follows: id);
    }
    /// <summary>"Go on", when the last thing of theirs that ended wasn't finished.</summary>
    public int? LastCut => jobs.Where(j => j.ByUser && j.IsOver).OrderBy(j => j.Ended ?? j.Created).ThenBy(j => j.Id).LastOrDefault() is { Cut: true } j && (DateTime.UtcNow - (j.Ended ?? j.Created)).TotalSeconds < 10_800 ? j.Id : null;
    /// <summary>The tasks that this one goes on with, the first one first.</summary>
    public List<Job> Before(int id) => Job(id)?.Follows is { } o && o < id && Job(o) is { } j ? [.. Before(o), j] : [];

    /// <summary>Gives a task that hasn't begun another place in line, counted from 1. Returns the place it got.</summary>
    public int? Move(int id, int to)
    {
        if (!line.Remove(id)) return null;
        var at = Math.Min(Math.Max(to, 1) - 1, line.Count);
        line.Insert(at, id);
        Next();
        return at + 1;
    }
    /// <summary>"Do that one first": a task of the user's that hasn't begun is done now, whatever they had said about it before.</summary>
    public void Now(int id)
    {
        if (!line.Contains(id) || Job(id)?.ByUser != true) return;
        line.Remove(id);
        line.Insert(0, id);
        paused.Remove(id);
        Edit(id, j => j with { Later = false, After = null, State = JobState.Waiting });
        Rank(id);
        Next();
        Save();
    }
    /// <summary>Whether it lies on the user's list until they say go.</summary>
    public bool IsKept(int id) => paused.Contains(id) && line.Contains(id) && Job(id)?.Later == true;

    /// <summary>The page of a task of the user's own that is over was opened for them.</summary>
    public void WasOpened(int id) { Edit(id, j => j with { Opened = true }); Save(); Changed(); }

    /// <summary>Another task, for <paramref name="j"/>. What the user asked for is none of the agents' business, and the other way round it isn't ours to say.</summary>
    private static string Name(Job o, Job j) => o.ByUser == j.ByUser && (j.ByUser || o.Owner == j.Owner) ? Words.Quote(o.Goal) : "another task";
    /// <summary>Why a task can't begin yet although there is room, or null.</summary>
    private string? Blocked(Job j)
    {
        if (Job(j.After) is { IsOver: false } a) return $"it comes after {Name(a, j)}";
        if (j.Later && line.IndexOf(j.Id) is >= 0 and var i)
        {
            // Everything of theirs that is before it. Not what waits for this one, and not what they keep for later themselves.
            bool needs(Job o) { for (var n = 0; n < 50 && Job(o.After) is { } b; n++) { if (b.Id == j.Id) return true; o = b; } return false; }
            if (jobs.FirstOrDefault(o => o.ByUser && !o.IsOver && o.Id != j.Id && !IsKept(o.Id) && (!o.Later || running.ContainsKey(o.Id) || line.IndexOf(o.Id) is >= 0 and var k && k < i) && !needs(o)) is { } first) return $"it comes after {Name(first, j)}";
        }
        // An agent that waits for the user holds up nobody. How many can do that is limited where they ask.
        var theirs = running.Keys.Select(Job).OfType<Job>().Where(o => !o.ByUser).ToList();
        var asking = theirs.Count(o => o.State == JobState.Asking);
        if (running.Count - asking >= Begun) return $"{Begun} tasks are open already";
        if (j.ByUser) return null;
        // It has one pair of hands, and its windows belong to one piece of work.
        if (!string.IsNullOrEmpty(j.Owner) && theirs.FirstOrDefault(o => o.Owner == j.Owner) is { } before) return $"it comes after {Name(before, j)}";
        if (j.Place == Place.Screen && theirs.Any(o => o.Place == Place.Screen)) return "another agent is waiting for the screen or using it";
        if (theirs.Count - asking >= BegunByAgents) return $"{BegunByAgents} agents have work open already";
        return null;
    }
    private void Next()
    {
        // One whose turn depends on another that didn't work out will never run.
        while (Waiting.FirstOrDefault(j => Job(j.After) is { IsOver: true } a && a.State != JobState.Done) is { } lost) Over(lost.Id, JobState.Stopped, "The task before it didn't work.");
        foreach (var j in Waiting)
        {
            var why = Blocked(j);
            var busy = jobs.Count(o => o.State == JobState.Working);
            Edit(j.Id, o => o with { Why = why ?? "" });
            // The user's own never wait for a place.
            if (why == null && !paused.Contains(j.Id) && (j.ByUser || busy < atOnce)) Start(j.Id);
        }
        Changed();
    }
    /// <summary>Ends a task that isn't running.</summary>
    private void Over(int id, JobState s, string answer)
    {
        line.Remove(id);
        if (Job(id)?.ByUser == false) running.Remove(id);
        Forget(id);
        Edit(id, j => j with { State = s, Answer = answer, Ended = DateTime.UtcNow, Why = "", Doing = "" });
        Save();
    }
    private void Forget(int id)
    {
        paused.Remove(id);
        news.Remove(id); wants.Remove(id); quiet.Remove(id); pictures.Remove(id);
        ranks.Remove(id); inStep.Remove(id); CameBack.Remove(id); aside.Remove(id);
        fronts.Remove(id);
        GiveHands(id);
        foreach (var k in holds.Where(h => h.Value == id).Select(h => h.Key).ToList()) holds.Remove(k);
    }

    private void Edit(int id, Func<Job, Job> f) { var i = jobs.FindIndex(j => j.Id == id); if (i >= 0) jobs[i] = f(jobs[i]); }

    private void Start(int id)
    {
        line.Remove(id);
        Edit(id, o => o with { State = JobState.Working, Started = DateTime.UtcNow, Why = "" });
        if (Job(id) is not { } j) return;
        running[id] = new CancellationTokenSource();
        // Nothing of ours works on an agent's task. This only keeps its place.
        if (!j.ByUser) { quiet[id] = DateTime.UtcNow; CheckQuiet(); return; }
        // From this moment on, or an agent could get the screen just before it says so itself.
        if (IsFront(j)) { fronts.Add(id); PutTurnAside(); }
        Run(j, running[id].Token).Go();
    }
    private async Task Run(Job j, CancellationToken stop)
    {
        await Task.Yield();
        Finish f;
        try { f = await worker(j, (kind, q, d) => Ask(kind, Home.Name, q, d, j.Id, stop: stop), stop); }
        catch (OperationCanceledException) { f = new Finish(JobState.Stopped, "Stopped."); }
        catch (Exception e) { Later.Trouble(e); f = new Finish(JobState.Failed, $"Something went wrong: {e.Message}"); }
        End(j.Id, f);
    }
    /// <summary>Stopped by the user, or the connection that wanted this is gone.</summary>
    private void Check(int id, CancellationToken stop) { stop.ThrowIfCancellationRequested(); if (running.TryGetValue(id, out var r)) r.Token.ThrowIfCancellationRequested(); }

    /// <summary>A question that a task waits for. Its place is free meanwhile.</summary>
    public async Task<bool> Ask(Asks kind, string who, string text, string detail, int? id, Uri? link = null, string owner = "", bool isCall = false, Func<Task<bool>>? until = null, CancellationToken stop = default)
    {
        if (id is not { } i) return await AskAlone(kind, who, text, detail, null, link, owner, isCall, until, stop);
        // It does nothing meanwhile, so another task of the user's needn't wait for it.
        bool isStep = inStep.Remove(i, out var step), had = GiveHands(i);
        Edit(i, j => j.IsOver ? j : j with { State = JobState.Asking });
        bool yes;
        try { yes = await AskAlone(kind, who, text, detail, i, link, owner, isCall, until, stop); }
        finally { GoOn(i); if (isStep && running.ContainsKey(i)) inStep[i] = step; }
        if (had) await TakeHands(i, stop: stop);
        return yes;
    }

    // An agent's turn

    /// <summary>What this agent has in line and hasn't finished, the one whose turn it is first.</summary>
    public Job? WorkOf(string owner)
    {
        if (owner == "") return null;
        var own = jobs.Where(j => !j.ByUser && j.Owner == owner && !j.IsOver).ToList();
        return own.FirstOrDefault(j => running.ContainsKey(j.Id)) ?? Waiting.FirstOrDefault(j => own.Any(o => o.Id == j.Id));
    }
    /// <summary>Also while it waits for an answer.</summary>
    public bool IsPaused(int id) => paused.Contains(id);
    public bool IsTurn(int id) => running.ContainsKey(id) && Job(id) is { ByUser: false, IsOver: false };
    /// <summary>The agent has done something.</summary>
    public void Touch(int id) { if (quiet.ContainsKey(id)) quiet[id] = DateTime.UtcNow; }
    /// <summary>It says now what it is about.</summary>
    public void Rename(int id, string goal, Place? place) { Edit(id, j => j with { Goal = goal, Place = place ?? j.Place, IsUnnamed = false }); Save(); Changed(); }
    /// <summary>Its work is done, or it has gone.</summary>
    public void End(int id, JobState s, string answer)
    {
        if (Job(id) is not { ByUser: false, IsOver: false }) return;
        // Its turn at the screen too, asked for or running.
        foreach (var t in turns.Where(t => t.Job == id && t.State != TurnState.Ended).ToList()) EndTurn(t.Id, s == JobState.Stopped ? answer : "done");
        foreach (var q in questions.Where(q => q.Job == id).Reverse().ToList()) if (q.IsCall && s != JobState.Stopped) questions[questions.IndexOf(q)] = q with { Job = null }; else Drop(q.Id);
        Over(id, s, answer);
        Next();
    }
    /// <summary>Looks for agents that do nothing, only while one has a turn.</summary>
    private async void CheckQuiet()
    {
        if (isChecking) return;
        isChecking = true;
        try { while (quiet.Count > 0) { await Task.Delay(TimeSpan.FromSeconds(Math.Min(15, Patience.Others / 4))); EndQuiet(); } }
        finally { isChecking = false; }
    }
    private void EndQuiet()
    {
        foreach (var (id, since) in quiet.ToList())
        {
            if (Job(id) is not { } j) { quiet.Remove(id); continue; }
            if (paused.Contains(id) || j.State == JobState.Asking || IsAtWork(j.Owner ?? "")) { quiet[id] = DateTime.UtcNow; continue; }
            var isWanted = Waiting.Any(o => !o.ByUser && !paused.Contains(o.Id) && Job(o.After)?.IsOver != false);
            var limit = isWanted ? Patience.Others : Patience.Alone;
            if ((DateTime.UtcNow - since).TotalSeconds < limit) continue;
            End(id, JobState.Stopped, $"Its turn ended because the agent did nothing for {Length(limit / 60)}.");
            Lost(j.Owner ?? "", false, true);
        }
    }

    private void End(int id, Finish f)
    {
        running.Remove(id);
        var isLate = news.ContainsKey(id);
        Forget(id);
        Edit(id, j => (j.IsOver ? j : j with { State = f.State, Answer = f.Answer + (isLate ? " What you added at the end came too late for this." : "") }) with
        {
            Doing = "", Why = "", Page = f.Page, Opened = f.IsOpen, Dollars = f.Dollars, Steps = f.Steps, Log = f.Log ?? [], Seen = f.Seen ?? [], Read = f.Read ?? [], Ended = DateTime.UtcNow,
        });
        if (f.IsCut) Edit(id, j => j.State == JobState.Failed ? j with { Cut = true } : j);
        Save();
        Next();
        HandOut(); // an agent may have waited for the screen, and the user's next task goes first
    }

    public void Stop(int id)
    {
        if (Job(id) is not { IsOver: false } j) return;
        if (!j.ByUser)
        {
            var had = running.ContainsKey(id);
            End(id, JobState.Stopped, StoppedByUser);
            Lost(j.Owner ?? "", true, had);
            return;
        }
        if (!running.TryGetValue(id, out var r)) { Over(id, JobState.Stopped, "Stopped."); Next(); return; }
        Edit(id, o => o with { State = JobState.Stopped, Answer = "Stopped.", Ended = DateTime.UtcNow });
        r.Cancel();
        Save();
        Changed();
    }

    /// <summary>Everything that isn't over: what runs first, then the line in its order.</summary>
    public List<TaskLine> Lines
    {
        get
        {
            string status(Job j, int? place) => (j.ByUser ? "" : $"{j.From}{(j.State == JobState.Waiting && j.Place is { } p ? $", for {p.Words()}" : "")}: ") + j.State switch
            {
                JobState.Paused => place == null ? "paused" : j.Later ? "kept for later" : "paused, not begun",
                JobState.Asking => "waiting for your answer",
                JobState.Waiting => j.Why != "" ? $"waiting: {j.Why}" : place is { } n ? n == 0 ? "next in line" : $"number {n + 1} in line" : "waiting",
                _ => j.Doing != "" ? j.Doing : j.ByUser ? "starting" : "its turn",
            };
            var all = Waiting;
            return [.. jobs.Where(j => !j.IsOver && !line.Contains(j.Id)).Select(j => new TaskLine(j.Id, j.Title, status(j, null), j.State, j.ByUser)),
                    .. all.Select((j, i) => new TaskLine(j.Id, j.Title, status(j, i), j.State, j.ByUser, i > 0, i + 1 < all.Count, true))];
        }
    }

    // While it runs

    /// <summary>What goes with the next question of this task.</summary>
    public void Picture(byte[]? d, int id) { if (d == null) pictures.Remove(id); else pictures[id] = d; }
    private readonly Dictionary<int, byte[]> pictures = [];

    /// <summary>After a question or a pause.</summary>
    private void GoOn(int id)
    {
        Touch(id);
        Edit(id, j => j.State is JobState.Asking or JobState.Paused or JobState.Waiting
            ? j with { State = paused.Contains(id) ? JobState.Paused : questions.Any(q => q.Job == id) ? JobState.Asking : aside.ContainsKey(id) || wants.ContainsKey(id) || stalled.Contains(id) ? JobState.Waiting : JobState.Working } : j);
    }

    /// <summary>It stops before its next click and keeps its windows. One that hasn't begun keeps its place in line. All of them before anything else begins, or a place that gets
    /// free would start the next one.</summary>
    public void Pause(params int[] ids)
    {
        foreach (var id in ids.Where(i => Job(i) is { IsOver: false }))
        {
            paused.Add(id);
            Edit(id, j => j.State == JobState.Asking ? j : j with { State = JobState.Paused });
        }
        HandOut(); // an agent may have waited for one that is paused now
        Next();
    }
    /// <summary>Of several of the user's, the first is the one they see first.</summary>
    public void Resume(params int[] ids)
    {
        foreach (var id in ids.Reverse())
        {
            if (IsKept(id)) { Now(id); continue; }
            if (!paused.Remove(id)) continue;
            if (line.Contains(id)) Edit(id, j => j with { State = JobState.Waiting }); else GoOn(id);
            if (Job(id)?.ByUser == true) Rank(id);
        }
        PutTurnAside();
        Next();
    }

    /// <summary>Something the user adds to a task or changes about it. False when it is over. Never counts as an answer: an open question was about the old wish and is taken back.</summary>
    public bool Tell(int id, string text)
    {
        if (Job(id) is not { IsOver: false }) return false;
        Edit(id, j => j with { Added = [.. j.Added, text], Background = Words.Background(text) ?? j.Background });
        if (running.ContainsKey(id)) { if (news.TryGetValue(id, out var n)) n.Add(text); else news[id] = [text]; }
        foreach (var q in questions.Where(q => q.Job == id).ToList()) Drop(q.Id, new Withdrawn());
        Save();
        Changed();
        return true;
    }
    public bool HasNews(int id) => news.ContainsKey(id);
    /// <summary>Whether the user has said something that the task hasn't read, other than to open its page.</summary>
    public bool HasOtherNews(int id) => news.TryGetValue(id, out var n) && n.Any(s => Words.Background(s) != false);
    /// <summary>What the user said since the last time.</summary>
    public List<string> ReadNews(int id) => news.Remove(id, out var n) ? n : [];

    /// <summary>Between two steps: waits while the task is paused, and while a newer one of the user's works in its app or its tab. Throws when it was stopped.</summary>
    public async Task Gate(int id, CancellationToken stop = default)
    {
        Check(id, stop);
        if (!paused.Contains(id) && !aside.ContainsKey(id)) return;
        // It can't take the hands from here, so nobody leaves them to it.
        reaching.Remove(id);
        bool isStep = inStep.Remove(id, out var step), had = GiveHands(id), wasAside = aside.ContainsKey(id);
        try
        {
            while (true)
            {
                while (paused.Contains(id)) { await Task.Delay(250, stop); Check(id, stop); }
                if (!aside.TryGetValue(id, out var keys) || keys.Min(StringComparer.Ordinal) is not { } key) break;
                await Win(key, id, stop);
            }
            if (wasAside && CameBack.TryGetValue(id, out var back)) await back();
            if (had) await TakeHands(id, stop: stop);
        }
        finally { if (isStep && running.ContainsKey(id)) inStep[id] = step; }
    }

    // Side by side in front of the user

    /// <summary>Whether a task of the user's works in front of them.</summary>
    public Func<Job, bool> IsFront { get; set; } = _ => false;
    /// <summary>Those that do. Meanwhile no agent gets the screen, and the other way round.</summary>
    private readonly HashSet<int> fronts = [];
    public bool IsUserWatching => fronts.Any(i => !paused.Contains(i));
    /// <summary>It works in front of the user from here on, or in the background.</summary>
    public void InFront(int id, bool isOn = true)
    {
        if (!running.ContainsKey(id)) return;
        if (isOn) { fronts.Add(id); PutTurnAside(); return; }
        if (!fronts.Remove(id)) return;
        aside.Remove(id);
        foreach (var k in holds.Where(h => h.Value == id).Select(h => h.Key).ToList()) holds.Remove(k);
        GiveHands(id);
        GoOn(id);
        HandOut();
        Changed();
    }
    /// <summary>The user's tasks that are at work in front of them right now. One that is paused or waits for an answer isn't.</summary>
    public List<int> AtWork => [.. fronts.Where(id => running.ContainsKey(id) && !paused.Contains(id) && !questions.Any(q => q.Job == id)).Order()];

    /// <summary>For what only one can use, the newest goes first, and one that they have answered or let go on counts as new.</summary>
    private readonly Dictionary<int, double> ranks = [];
    private double count;
    /// <summary>What they asked for in one breath is one request and has one number. A newer request has a higher one. It stays when a task is over.</summary>
    private readonly Dictionary<int, int> requests = [];
    public int Request(int id) => requests.GetValueOrDefault(id);
    /// <summary>The newest of them.</summary>
    internal int LastRequest => requests.Values.DefaultIfEmpty().Max();
    /// <summary>Of two tasks the one that the user wants to see first: the newer request, and in one request what they said first.</summary>
    public bool IsAhead(int a, int b) => Request(a) != Request(b) ? Request(a) > Request(b) : a < b;
    private void Rank(int id, int? behind = null, bool isRequest = true)
    {
        if (isRequest && behind is { } b && requests.TryGetValue(b, out var same)) requests[id] = same;
        if (Job(behind) is { IsOver: false } o && ranks.TryGetValue(o.Id, out var r)) { ranks[id] = ranks.Values.Where(x => x <= r && x > r - 0.4).DefaultIfEmpty(r).Min() - 0.001; return; }
        count++;
        ranks[id] = count;
        if (isRequest && (behind == null || !requests.ContainsKey(id))) requests[id] = (int)count;
    }
    /// <summary>What a task had, such as an app, and gave to a newer one, until it has it again.</summary>
    private readonly Dictionary<int, HashSet<string>> aside = [];
    /// <summary>Whether it waits until another one of theirs is done.</summary>
    public bool IsAside(int id) => aside.ContainsKey(id) || stalled.Contains(id);
    /// <summary>Whether it can't get on because another one has what it needs, or had it taken away by one.</summary>
    internal bool Waits(int id) => aside.ContainsKey(id) || wants.ContainsKey(id);
    public int? Holder(string key) => holds.TryGetValue(key, out var h) ? h : null;
    /// <summary>The tasks that are in the middle of a step right now. True for one in the user's own app, which has to be finished before anybody else begins there.</summary>
    private readonly Dictionary<int, bool> inStep = [];
    public void Step(int id, bool isOn, bool inApp = false) { if (isOn && running.ContainsKey(id)) inStep[id] = inApp; else inStep.Remove(id); }
    /// <summary>Called when a task has back what it gave to a newer one, before its next step.</summary>
    public Dictionary<int, Func<Task>> CameBack { get; } = [];

    /// <summary>Waits until this task has what only one can work in: an app of the user's, or a tab. The newest of their tasks goes first, and an older one steps aside between
    /// two steps of its own.</summary>
    public async Task Take(string key, int id, CancellationToken stop = default)
    {
        await Gate(id, stop);
        if (Holder(key) != id) await Win(key, id, stop);
    }
    private async Task Win(string key, int id, CancellationToken stop)
    {
        // While it waits it is in nobody's way itself, or two could wait for each other.
        var isStep = inStep.Remove(id, out var step);
        wants[id] = key;
        try
        {
            double rank(int i) => ranks.GetValueOrDefault(i);
            bool canUse(int i) => !paused.Contains(i) && !questions.Any(q => q.Job == i);
            var began = DateTime.UtcNow;
            (int Id, DateTime At)? asked = null;
            while (true)
            {
                Check(id, stop);
                int? other = null;
                if (paused.Contains(id)) other = Holder(key) ?? id;
                else if (Holder(key) is { } h && h != id && running.ContainsKey(h))
                {
                    other = h;
                    if (rank(id) > rank(h) || !canUse(h))
                    {
                        if (asked?.Id != h) asked = (h, DateTime.UtcNow);
                        if (!aside.TryGetValue(h, out var set)) aside[h] = set = [];
                        if (set.Add(key) && Job(h) is { } j)
                        {
                            var why = $"it goes on after {(Job(id) is { } me ? Name(me, j) : "another task")}";
                            Edit(h, o => o with { State = o.State == JobState.Working ? JobState.Waiting : o.State, Why = why });
                            Changed();
                        }
                        // What it does in a page of its own hurts nobody, and isn't waited for long.
                        if (!inStep.TryGetValue(h, out var inApp) || !inApp && (DateTime.UtcNow - asked!.Value.At).TotalSeconds > 1.5) { holds.Remove(key); continue; }
                    }
                }
                else other = wants.Where(w => w.Value == key && w.Key != id && canUse(w.Key) && rank(w.Key) > rank(id)).Select(w => (int?)w.Key).MaxBy(k => rank(k!.Value));
                if (other is not { } o2) break;
                if (o2 != id && Job(id) is { State: JobState.Working or JobState.Waiting } mine && Job(o2) is { } theirs)
                {
                    var why = $"it {(aside.ContainsKey(id) ? "goes on" : "comes")} after {Name(theirs, mine)}";
                    if (mine.State != JobState.Waiting || mine.Why != why) { Edit(id, j => j with { State = JobState.Waiting, Why = why }); Next(); }
                }
                await Task.Delay((DateTime.UtcNow - began).TotalSeconds < 5 ? 50 : 250, stop);
            }
            holds[key] = id;
            wants.Remove(id);
            if (aside.TryGetValue(id, out var left)) { left.Remove(key); if (left.Count == 0) aside.Remove(id); }
            Edit(id, j => j with { Why = "" });
            GoOn(id);
            Changed();
        }
        finally { wants.Remove(id); if (isStep && running.ContainsKey(id)) inStep[id] = step; }
    }

    /// <summary>The task that brings something to the front, or clicks and types there, at this moment. Two at once would land in each other's windows.</summary>
    private int? hands;
    /// <summary>Those that would take them now if they were free, and those that have waited for them for so long that the user should know.</summary>
    private readonly HashSet<int> reaching = [], stalled = [];
    /// <param name="unless">Names a task that has to be done before.</param>
    public async Task TakeHands(int id, Func<int?>? unless = null, CancellationToken stop = default)
    {
        if (hands == id) return;
        var isStep = inStep.Remove(id, out var step);
        var began = DateTime.UtcNow;
        try
        {
            while (true)
            {
                await Gate(id, stop);
                var other = unless?.Invoke();
                if (other == null) { if (ReachHands(id)) return; } else reaching.Remove(id);
                if (other is { } o && (DateTime.UtcNow - began).TotalSeconds > 1 && stalled.Add(id) && Job(id) is { } j && Job(o) is { } first)
                {
                    var why = $"it goes on after {Name(first, j)}";
                    Edit(id, x => x with { State = x.State == JobState.Working ? JobState.Waiting : x.State, Why = why });
                    Changed();
                }
                await Task.Delay(other == null ? 25 : 150, stop);
            }
        }
        finally
        {
            reaching.Remove(id);
            if (isStep && running.ContainsKey(id)) inStep[id] = step;
            if (stalled.Remove(id)) { Edit(id, j => j with { Why = "" }); GoOn(id); Changed(); }
        }
    }
    /// <summary>Only if nobody else has them or was asked for something newer.</summary>
    private bool ReachHands(int id)
    {
        if (hands is { } h && h != id && running.ContainsKey(h)) { reaching.Add(id); return false; }
        if (reaching.Any(i => i != id && ranks.GetValueOrDefault(i) > ranks.GetValueOrDefault(id))) { reaching.Add(id); return false; }
        hands = id;
        return true;
    }
    /// <summary>Has them at once, or not at all.</summary>
    public bool TryHands(int id)
    {
        if (paused.Contains(id) || aside.ContainsKey(id)) return false;
        try { return hands == id || ReachHands(id); } finally { reaching.Remove(id); }
    }
    internal bool HasHands(int id) => hands == id;
    public bool GiveHands(int id) { if (hands != id) return false; hands = null; return true; }

    /// <summary>An agent's turn at the screen that waits while the user's own tasks work in front of them.</summary>
    private (int Id, DateTime Since, bool WasPaused)? turnAside;
    public bool IsTurnAside => turnAside != null;
    /// <summary>The agent with a turn has to stop at once (true), or may go on.</summary>
    public Action<bool> TurnMoved { get; set; } = _ => { };
    private void PutTurnAside()
    {
        if (turnAside != null || !IsUserWatching || Turn is not { } t) return;
        turnAside = (t.Id, DateTime.UtcNow, t.IsPaused);
        EditTurn(x => x with { IsPaused = true });
        TurnMoved(true);
    }
    /// <summary>The user's tasks need the screen no more, so the agent whose turn it was goes on. That time wasn't its own.</summary>
    private void BringTurnBack()
    {
        if (turnAside is not { } a || IsUserWatching) return;
        turnAside = null;
        if (Turn?.Id != a.Id) return;
        EditTurn(t => t with { Until = t.Until + (DateTime.UtcNow - a.Since) });
        if (!a.WasPaused) TurnMoved(false);
    }
    public void Doing(int id, string what)
    {
        if (Job(id) is not { IsOver: false } j || j.Doing == what) return;
        Edit(id, o => o with { Doing = what });
        Changed();
    }

    /// <summary>Waits until no other task uses this. <paramref name="what"/> says what it is, such as "file".</summary>
    public async Task Hold(string key, string what, int id, CancellationToken stop = default)
    {
        // One that is paused doesn't take it either.
        await Gate(id, stop);
        try
        {
            while (Holder(key) is { } other && other != id && Job(other) is { } o && running.ContainsKey(other) && Job(id) is { } j)
            {
                // Two that each have what the other wants would wait for ever.
                int? h = other;
                while (h is { } x && wants.TryGetValue(x, out var k)) { h = Holder(k); if (h == id) throw new Failure($"another task is using the same {what} and is waiting for this one"); }
                wants[id] = key;
                // Its place is free while it waits. Said once, so nothing is drawn again and again.
                var why = $"{Name(o, j)} is using the same {what}";
                if (j.State == JobState.Working || j.State == JobState.Waiting && j.Why != why) { Edit(id, x => x with { State = JobState.Waiting, Why = why }); Next(); }
                await Task.Delay(250, stop);
                await Gate(id, stop);
            }
            holds[key] = id;
        }
        finally { wants.Remove(id); }
        if (Job(id)?.State == JobState.Waiting) { Edit(id, j => j with { Why = "" }); GoOn(id); Changed(); }
    }

    /// <summary>Those that wait go first, or they would take the places of those that end.</summary>
    public void Stop(IReadOnlyCollection<int> ids) { foreach (var i in line.AsEnumerable().Reverse().Where(ids.Contains).Concat(ids).ToList()) if (Job(i) is { IsOver: false }) Stop(i); }

    /// <summary>The Stop button: everything ends, also what was still waiting.</summary>
    public void StopAll()
    {
        Stop([.. jobs.Where(j => !j.IsOver).Select(j => j.Id)]);
        TakeBack("the user stopped it");
        foreach (var t in turns.Where(t => t.State != TurnState.Ended).ToList()) EndTurn(t.Id, "the user stopped it");
        foreach (var q in questions.ToList()) Answer(q.Id, false);
    }
    /// <summary>The app closes. Nothing goes on, but in the file it stays as it is now: next time what wasn't finished has "Go on", and what is kept for later is still there.</summary>
    public void ShutDown()
    {
        Save();
        isClosed = true;
        StopAll();
    }
    private bool isClosed;

    /// <summary>Nothing of an agent's goes on, and none has the screen.</summary>
    public void StopAgents()
    {
        Stop([.. jobs.Where(j => !j.ByUser && !j.IsOver).Select(j => j.Id)]);
        OpenUntil = null;
        foreach (var t in turns.Where(t => t.State != TurnState.Ended).ToList()) EndTurn(t.Id, "the user has switched this off for agents");
    }

    /// <summary>Waits until it is this task's turn, or it is over.</summary>
    public async Task<Job?> WaitTurn(int id, double seconds, CancellationToken stop = default)
    {
        var end = DateTime.UtcNow.AddSeconds(seconds);
        while (Job(id) is { IsOver: false } && (!running.ContainsKey(id) || paused.Contains(id)) && DateTime.UtcNow < end && !stop.IsCancellationRequested) await Task.Delay(250, CancellationToken.None);
        return Job(id);
    }
    public async Task<Job?> Wait(int id, double seconds, CancellationToken stop = default)
    {
        var end = DateTime.UtcNow.AddSeconds(seconds);
        while (Job(id) is { } j && (!j.IsOver || running.ContainsKey(id)) && DateTime.UtcNow < end && !stop.IsCancellationRequested) await Task.Delay(100, CancellationToken.None);
        return Job(id);
    }

    private void Save()
    {
        if (file == null || isClosed) return;
        // What isn't over stays, however much has come since.
        var needed = jobs.Where(j => !j.IsOver).Select(j => j.After).OfType<int>().ToHashSet(); // whether that one worked out is still asked
        var old = jobs.Where(j => j.IsOver).OrderBy(j => j.Ended ?? j.Created).SkipLast(200).Select(j => j.Id).Except(needed).ToHashSet();
        if (old.Count > 0) jobs.RemoveAll(j => old.Contains(j.Id));
        Home.Write(file, JsonSerializer.Serialize(jobs.Where(j => !j.IsUnnamed), JsonParts.Plain));
    }

    // Questions

    internal double LooksEvery { get; set; } = 1;

    /// <summary><paramref name="until"/> is looked at every second: when what the question is about has happened, that is the yes.</summary>
    public async Task<bool> AskAlone(Asks kind, string who, string text, string detail, int? job = null, Uri? link = null, string owner = "", bool isCall = false, Func<Task<bool>>? until = null, CancellationToken stop = default)
    {
        stop.ThrowIfCancellationRequested();
        byte[]? picture = null;
        if (job is { } j) pictures.Remove(j, out picture);
        var q = new Question(Number(), kind, who, Words.Clean(text), Words.Clean(detail)) { Job = job, Link = link, Owner = owner, IsCall = isCall, Picture = kind == Asks.Approve && !isCall ? picture : null };
        var c = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        answers[q.Id] = c;
        questions.Add(q);
        Next(); // this task's place is free while the user thinks
        using var over = new CancellationTokenSource();
        if (until != null) Look(q.Id, until, over.Token).Go();
        try { return await c.Task.WaitAsync(stop); }
        catch (OperationCanceledException) { Drop(q.Id); throw; }
        finally { over.Cancel(); }
    }
    private async Task Look(int id, Func<Task<bool>> isDone, CancellationToken over)
    {
        while (true)
        {
            await Task.Delay(TimeSpan.FromSeconds(LooksEvery), over);
            if (!await isDone() || over.IsCancellationRequested) continue;
            Answer(id, true);
            return;
        }
    }

    private void Drop(int id, Exception? why = null)
    {
        questions.RemoveAll(q => q.Id == id);
        if (answers.Remove(id, out var c)) c.TrySetException(why ?? new Stopped());
        Changed();
    }

    /// <summary>Whoever asked this is gone or was stopped, so an answer would only be for the next one.</summary>
    public void Withdraw(string owner, params Asks[] kinds)
    {
        if (kinds.Length == 0) kinds = [Asks.Approve, Asks.SiteOnce, Asks.AppOnce, Asks.Help];
        foreach (var q in questions.Where(q => owner != "" && q.Owner == owner && kinds.Contains(q.Kind)).ToList()) Drop(q.Id);
    }

    public void Answer(int id, bool yes)
    {
        if (questions.FirstOrDefault(q => q.Id == id) is not { } q) return;
        questions.Remove(q);
        // At once, so the pill goes from the question straight back to showing that the task is working.
        if (Job(q.Job) is { State: JobState.Asking } j) { GoOn(j.Id); if (j.ByUser && running.ContainsKey(j.Id)) Rank(j.Id, isRequest: false); }
        if (answers.Remove(q.Id, out var c)) c.TrySetResult(yes);
        if (q.Kind == Asks.Screen) { if (yes) Grant(id, false); else EndTurn(id, "the user said no"); }
        Changed();
    }

    // The user's screen

    /// <summary>Until when the user lets agents have the screen without asking each time.</summary>
    public DateTime? OpenUntil { get; private set; }
    public bool IsScreenOpen => OpenUntil > DateTime.UtcNow;
    /// <summary>Only from the app's own menu.</summary>
    public void GiveScreen(double minutes)
    {
        OpenUntil = DateTime.UtcNow.AddMinutes(minutes);
        HandOut();
        Pacing();
        Changed();
    }
    /// <summary>Ends whatever uses the screen now, and what was given ahead.</summary>
    public void TakeBack(string note = "the user took their screen back")
    {
        OpenUntil = null;
        if (Turn is { } t) EndTurn(t.Id, note); else { Pacing(); Changed(); }
    }
    private void HandOut()
    {
        BringTurnBack();
        if (!IsScreenOpen || Turn != null || IsUserWatching || locked() || turns.FirstOrDefault(t => t.State == TurnState.Waiting) is not { } next) return;
        questions.RemoveAll(q => q.Id == next.Id);
        Grant(next.Id, false);
    }

    public Turn AskForScreen(string who, string reason, double minutes, string owner = "", int? job = null)
    {
        if (turns.Count > 50) turns.RemoveAll(x => x.State == TurnState.Ended);
        var t = new Turn(Number(), who, Words.Clean(reason), Math.Min(Math.Max(minutes, 0.2), 30)) { Owner = owner, Job = job };
        turns.Add(t);
        // Its place in the line is free while the user thinks.
        if (job is { } i) Edit(i, j => j.IsOver ? j : j with { State = JobState.Asking });
        questions.Add(new Question(t.Id, Asks.Screen, who, t.Reason, $"for up to {Length(t.Minutes)}") { Job = job });
        HandOut();
        Pacing();
        Next();
        return TurnOf(t.Id)!;
    }

    internal static string Length(double m) => m < 1 ? $"{(int)Math.Round(m * 60)} seconds" : m < 1.5 ? "1 minute" : $"{(int)Math.Round(m, MidpointRounding.AwayFromZero)} minutes";

    private void Grant(int id, bool isAway)
    {
        var i = turns.FindIndex(t => t.Id == id && t.State == TurnState.Waiting);
        if (i < 0 || Turn != null) return;
        turns[i] = turns[i] with { State = TurnState.Granted, WhileAway = isAway, Until = DateTime.UtcNow.AddMinutes(turns[i].Minutes) };
        questions.RemoveAll(q => q.Id == id);
        if (turns[i].Job is { } j) GoOn(j);
        Pacing();
    }

    public void EndTurn(int id, string note)
    {
        var i = turns.FindIndex(t => t.Id == id);
        if (i < 0 || turns[i].State == TurnState.Ended) return;
        turns[i] = turns[i] with { State = TurnState.Ended, Note = note, IsPaused = false };
        questions.RemoveAll(q => q.Id == id);
        if (turns[i].Job is { } j) GoOn(j);
        if (turnAside?.Id == id) turnAside = null;
        TurnEnded(id);
        HandOut();
        Pacing();
        Changed();
    }

    /// <summary>The user touched the PC during a turn: the agent stops at once, and goes on only when they say so.</summary>
    public void PauseTurn() => EditTurn(t => t with { IsPaused = true });
    public void ResumeTurn() { if (turnAside is { } a) turnAside = (a.Id, a.Since, false); else EditTurn(t => t with { IsPaused = false }); }
    private void EditTurn(Func<Turn, Turn> f) { var i = turns.FindIndex(t => t.State == TurnState.Granted); if (i >= 0) { turns[i] = f(turns[i]); Changed(); } }

    /// <summary>Runs only while somebody wants or has the screen, or may have it.</summary>
    private void Pacing()
    {
        var p = Turn is { } t ? t.WhileAway ? 0.25 : 1 : turns.Any(x => x.State == TurnState.Waiting) || OpenUntil != null ? 10 : 0;
        if (p == pace) return;
        pace = p;
        clock?.Cancel();
        clock = null;
        if (p > 0) Clock(p, (clock = new CancellationTokenSource()).Token).Go();
    }
    private async Task Clock(double every, CancellationToken over) { while (true) { await Task.Delay(TimeSpan.FromSeconds(every), over); over.ThrowIfCancellationRequested(); Tick(); } }

    /// <summary>Whether agents may use the screen while the user is away.</summary>
    public Func<bool> MayWhileAway { get; set; } = () => true;
    /// <summary>Whether something plays, or an app keeps the display awake for them. Somebody who watches a video touches nothing and is there all the same.</summary>
    public Func<bool> IsPlaying { get; set; } = () => false;
    public void Tick()
    {
        if (OpenUntil is { } o) { if (o < DateTime.UtcNow) { OpenUntil = null; Pacing(); Changed(); } else if (Turn == null && turns.Any(t => t.State == TurnState.Waiting)) { HandOut(); Changed(); } }
        if (Turn is { } now)
        {
            if (now.Until < DateTime.UtcNow && turnAside == null) EndTurn(now.Id, "the time is up");
            else if (now.WhileAway && !IsWatched() && away() < 1) EndTurn(now.Id, "the user is back");
            else if (now.WhileAway && !MayWhileAway()) EndTurn(now.Id, "the user wants to be asked first");
            else if (locked()) EndTurn(now.Id, "the PC was locked");
        }
        // Away for five minutes: the screen may be used, but never a locked one. Risky steps still wait for the user.
        if (Turn == null && MayWhileAway() && !IsUserWatching && away() >= 300 && !locked() && turns.FirstOrDefault(t => t.State == TurnState.Waiting) is { } next && !IsPlaying())
        {
            questions.RemoveAll(q => q.Id == next.Id);
            Grant(next.Id, true);
            Changed();
        }
    }
}
