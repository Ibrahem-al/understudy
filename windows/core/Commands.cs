using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary>What other agents can ask for, through the command line or MCP. Nothing here can approve a risky step or change a setting.</summary>
public sealed class Commands
{
    /// <summary>Windows an agent works in with its own clicks.</summary>
    private sealed class Held(string key, string who)
    {
        public string Key => key;
        public string Who => who;
        public Session Session { get; set; } = null!;
        /// <summary>For the user's screen, only as long as the agent's turn there lasts.</summary>
        public Pass Pass { get; } = new();
        /// <summary>The apps that it works in.</summary>
        public List<string> Apps { get; set; } = [];
        public DateTime Used { get; set; } = DateTime.UtcNow;
        public int Busy { get; set; }
        public bool IsClosed { get; set; }
        public Asked? Asking { get; set; }
    }
    /// <summary>A question about a step, which an agent asks again and again until it has the answer.</summary>
    private sealed class Asked(string what)
    {
        public string What => what;
        public CancellationTokenSource Stop { get; } = new();
        public Task<Result> Answer { get; set; } = new TaskCompletionSource<Result>().Task;
        public bool IsAnswered => Answer.IsCompleted;
        public DateTime At { get; set; } = DateTime.UtcNow;
    }

    private readonly Desk desk;
    private readonly Func<bool> allowed;
    private readonly Func<Target, Pass, CancellationToken, Task<ISurface>> opener;
    private readonly Func<Asking, Session.Login> login;
    private readonly Dictionary<string, Held> held = [];
    public Action Changed { get; set; } = () => { };

    /// <param name="opener">Opens a hidden page, or an app in an agent's turn at the user's screen.</param>
    public Commands(Desk desk, Func<bool> allowed, Func<Target, Pass, CancellationToken, Task<ISurface>> opener, Func<Asking, Session.Login>? login = null)
    {
        (this.desk, this.allowed, this.opener, this.login) = (desk, allowed, opener, login ?? (_ => (_, _, _) => Task.FromResult(false)));
        desk.IsAtWork = IsAtWork;
        desk.Lost = Lost;
        // At once: whoever ends a turn, nothing more is pressed.
        desk.TurnEnded = Ended;
    }

    /// <summary>Agents that used their windows in the last moments, for the pill.</summary>
    public List<(string Session, string Who)> Busy => [.. held.Values.Where(h => h.Busy > 0 || h.Used > DateTime.UtcNow.AddSeconds(-8)).Select(h => (h.Key, h.Who)).Order()];
    /// <summary>What the pill's Stop ends.</summary>
    public void StopBusy() { foreach (var (k, _) in Busy) Stop(k); foreach (var k in calls.Keys.ToList()) Forget(k); }
    public void Stop(string session) { if (held.Remove(session, out var h)) { End(h); Changed(); } }
    public void StopAll()
    {
        var all = held.Values.ToList();
        held.Clear();
        foreach (var k in calls.Keys.ToList()) Forget(k);
        all.ForEach(End);
        Changed();
    }
    /// <summary>The user touched the PC, or lets the agent go on. Apps that we work in on the screen stop between two events; other agents can only be told.</summary>
    public void Pause(bool isPaused) { foreach (var h in held.Values) if (isPaused) h.Pass.Pause(); else h.Pass.Resume(); }
    private void End(Held h)
    {
        h.IsClosed = true;
        h.Pass.End(); // at once, before anything else is pressed
        h.Asking?.Stop.Cancel();
        desk.Withdraw(h.Key, Asks.SiteOnce, Asks.AppOnce);
        h.Session.Close().Go();
    }

    private static string Text(JsonObject a, string k, int most = 4000)
    {
        var s = a.Text(k)?.Trim();
        if (string.IsNullOrEmpty(s)) throw new Failure($"{k} is missing");
        return s.Signs() <= most ? s : throw new Failure($"{k} is too long ({most} characters at most)");
    }
    private static double? Number(JsonObject a, string k)
    {
        var n = a.Real(k) ?? (double.TryParse(a.Text(k), System.Globalization.CultureInfo.InvariantCulture, out var d) ? d : null);
        return n is { } x && double.IsFinite(x) && Math.Abs(x) < 1e9 ? x : null;
    }
    private static int? Whole(JsonObject a, string k) => Number(a, k) is { } n ? (int)n : null;

    private JsonObject Describe(Job j)
    {
        var d = new JsonObject { ["id"] = j.Id, ["state"] = j.State.ToString().ToLowerInvariant(), ["goal"] = j.Goal, ["turn"] = desk.IsTurn(j.Id) };
        // Also for a session from before, which can only pass this on.
        if (j.State == JobState.Working) d["note"] = "it is your turn. Understudy's own assistant works only for the user, so do it yourself now, with open, act and look, and then end it with finish_task (or stop_task, if you don't have that one)";
        if (j.Answer != "") d["answer"] = j.Answer;
        if (j.State == JobState.Stopped && j.Answer == Desk.StoppedByUser) d["stopped_by_user"] = true;
        if (j.Page != null) d["page"] = j.Page;
        if (j.State == JobState.Asking) d["note"] = "waiting for the user's yes or no";
        if (!j.IsOver && desk.IsPaused(j.Id)) d["note"] = wary.Contains(j.Id) && j.Started == null ? "the user has stopped your work before, so they have to let this one begin, with Go on in the pill" : "the user has paused it";
        if (j.State == JobState.Waiting) { var n = Math.Max(desk.Waiting.FindIndex(w => w.Id == j.Id), 0); d["note"] = j.Why != "" ? j.Why : n == 0 ? "it is next, as soon as there is room" : $"{n} before it"; }
        return d;
    }
    private static JsonObject Describe(Turn t)
    {
        var d = new JsonObject { ["id"] = t.Id, ["state"] = t.State.ToString().ToLowerInvariant() };
        if (t.Note != "") d["note"] = t.Note;
        if (t.State == TurnState.Granted && t.Until is { } u) d["seconds_left"] = Math.Max(0, (int)(u - DateTime.UtcNow).TotalSeconds);
        if (t.IsPaused) (d["state"], d["note"]) = ("paused", "the user is using the PC themselves; don't touch anything until they let you go on");
        return d;
    }

    /// <summary>The task with this id, if it came from this side. The user's own tasks are nobody else's business.</summary>
    private Job Theirs(JsonObject a) => Whole(a, "id") is { } n && desk.Job(n) is { ByUser: false } j && j.Owner == Owner(a) ? j : throw new Failure("there is no such task");
    private int Turn(JsonObject a) => Whole(a, "id") is { } n && desk.TurnOf(n) is { } t && t.Owner == Owner(a) ? t.Id : throw new Failure("there is no such turn");
    /// <summary>Which connection this is. Agents tell theirs apart with it, so that they don't get into each other's work. All of them run as the same
    /// user, so it is no secret from a program that goes looking for it.</summary>
    private static string Owner(JsonObject a) => a.Text("session")?.Cut(100) ?? "";

    private static readonly string[] taken = [Home.Name.ToLowerInvariant(), "windowssecurity", "microsoft", "system", "talkback", "backstage", "theuser", "yourpc", "yourcomputer", "byvoice", "explorer", "credential", "security", "privacy", "password", "defender", "administrator", "macos", "apple", "keychain", "icloud"];
    /// <summary>The name an agent gives itself, made safe to show. It can't pass for the user or for this app.</summary>
    internal static string Name(string s, string? user = null)
    {
        // Only plain letters: others can look the same.
        var n = string.Concat(s.Where(c => char.IsAsciiLetterOrDigit(c) || " .-_()".Contains(c))).Trim().Cut(24);
        var l = string.Concat(n.ToLowerInvariant().Where(char.IsLetter));
        string[] own = [.. new[] { "you", "user", "pc", "me", "mac", "windows" }, .. Rx.Make(@"[^\p{L}]+").Split((user ?? Environment.UserName).ToLowerInvariant()).Where(x => x != "")];
        return l == "" || s.EnumerateRunes().Any(r => !r.IsAscii && Letters.IsLetter(r)) || taken.Any(l.Contains) || own.Contains(l) || l == string.Concat(own.Skip(6)) ? "An agent" : n;
    }

    public async Task<JsonObject> Run(string command, JsonObject a, string name)
    {
        if (command == "ping") return new() { ["busy"] = desk.Jobs.Count(j => !j.IsOver) + held.Count + calls.Values.Count(c => c.Ended == null) + (desk.Turn == null ? 0 : 1) };
        var who = Name(name);
        if (!allowed()) throw new Failure("The user has switched this off for agents.");
        var wait = Math.Clamp(Number(a, "wait") ?? 45, 0, 600);
        var owner = Owner(a);
        switch (command)
        {
            case "queue" or "do": // the second one is from sessions that still know a tool for handing work over
            {
                var goal = Words.Clean(Text(a, "goal").Cut(300));
                var place = Places.Read(a.Text("where"));
                if (desk.Waiting.Count(j => !j.ByUser) >= 50) throw new Failure("50 tasks are waiting already");
                if (desk.Waiting.Count(j => !j.ByUser && j.Owner == owner) >= 10) throw new Failure("You have ten pieces of work in line already");
                SayStopped(owner);
                Job j;
                // What it has begun without saying what it is about.
                if (desk.WorkOf(owner) is { IsUnnamed: true } now) { desk.Rename(now.Id, goal, place); j = desk.Job(now.Id) ?? now; } else j = Add(goal, who, owner, place);
                j = await desk.WaitTurn(j.Id, wait) ?? j;
                desk.Touch(j.Id);
                return Describe(j);
            }
            case "status":
            {
                if (a["id"] == null) return new() { ["tasks"] = new JsonArray([.. desk.Jobs.Where(j => !j.ByUser && j.Owner == owner).TakeLast(20).Select(Describe)]) };
                var j = Theirs(a);
                var now = await desk.WaitTurn(j.Id, Number(a, "wait") == null ? 0 : wait) ?? j;
                desk.Touch(j.Id);
                if (now.IsOver) Told(owner);
                return Describe(now);
            }
            case "wait":
            {
                // For a command that waits in the background, which may be started by another of the agent's shells. So it says nothing but whether it is its turn.
                if (Whole(a, "id") is not { } n || desk.Job(n) is not { ByUser: false } j) throw new Failure("there is no such task");
                var d = Describe(await desk.WaitTurn(j.Id, wait) ?? j);
                foreach (var k in d.Select(x => x.Key).Where(k => k is not ("id" or "state" or "turn" or "stopped_by_user")).ToList()) d.Remove(k);
                return d;
            }
            case "finish":
            {
                if ((a["id"] == null ? desk.WorkOf(owner) ?? desk.Jobs.LastOrDefault(x => !x.ByUser && owner != "" && x.Owner == owner) : Theirs(a)) is not { } j) throw new Failure("you have no work in line");
                await Tidy(owner, j);
                if (desk.Job(j.Id) is not { IsOver: false }) { Told(owner); return Describe(desk.Job(j.Id) ?? j); }
                var result = Words.Clean((a.Text("result") ?? "").Cut(1000));
                desk.End(j.Id, a.Flag("failed") == true ? JobState.Failed : JobState.Done, result == "" ? "Finished." : result);
                return Describe(desk.Job(j.Id) ?? j);
            }
            case "stop":
            {
                var j = Theirs(a);
                await Tidy(owner, j);
                Told(owner);
                desk.End(j.Id, JobState.Stopped, "Ended by the agent.");
                return Describe(desk.Job(j.Id) ?? j);
            }
            case "screen":
            {
                var reason = Text(a, "reason", 200);
                // One without a session can't be told apart from others, so it has no place in the line.
                if (owner != "" && await WaitForTurn(owner, who, "Work on your screen", Place.Screen, wait) is { } no) return no;
                var t = desk.AskForScreen(who, reason, Number(a, "minutes") ?? 2, owner, Now(owner)?.Id);
                Lapse(owner, () => desk.TurnOf(t.Id)?.State == TurnState.Waiting ? asked.GetValueOrDefault(t.Id, DateTime.UtcNow) : null, () => desk.EndTurn(t.Id, "nobody waits for it any more"));
                return Describe(await Granted(t, wait));
            }
            case "screen_status": return Describe(await Granted(desk.TurnOf(Turn(a))!, Number(a, "wait") == null ? 0 : wait));
            case "release_screen": desk.EndTurn(Turn(a), "done"); return new() { ["state"] = "ended" };
            case "need": return await Need(a, who, wait);
            case "open" or "act" or "look" or "ask_user" or "close":
                try { return await Exact(command, a, who, wait); } catch (OperationCanceledException) { Told(owner); throw; }
            default: throw new Failure($"there is no command \"{command.Cut(40)}\"");
        }
    }

    // MARK: Its turn

    /// <summary>Those whose work the user has stopped and who haven't heard of it yet, and those who have. What these put in line next waits for the user.</summary>
    private readonly HashSet<string> stopped = [], warned = [];
    /// <summary>Entries that wait for the user for this reason.</summary>
    private HashSet<int> wary = [];
    private const string isStopped = "The user has stopped your work here. Don't start it again unless they ask";
    /// <summary>It is told of it now, in some other way.</summary>
    private void Told(string owner) { if (stopped.Remove(owner)) warned.Add(owner); }
    private void SayStopped(string owner) { if (!stopped.Contains(owner)) return; Told(owner); throw new Failure(isStopped); }
    private Job Add(string goal, string who, string owner, Place? place, bool isUnnamed = false)
    {
        // Also those it puts in line after that, as long as the user hasn't let the first one begin.
        var isWary = warned.Remove(owner) || wary.Any(i => desk.Job(i) is { State: JobState.Paused, Started: null } o && o.Owner == owner);
        var j = desk.Add(goal, who, false, owner: owner, place: place, isUnnamed: isUnnamed, isPaused: isWary);
        wary = [.. wary.Where(i => desk.Job(i)?.State == JobState.Paused)];
        if (isWary) wary.Add(j.Id);
        return j;
    }
    /// <summary>The entry this agent works on right now.</summary>
    private Job? Now(string owner) => desk.WorkOf(owner) is { } j && desk.IsTurn(j.Id) ? j : null;
    /// <summary>Closes what an agent has open when it ends this piece of work, unless another one of its own has the turn.</summary>
    private async Task Tidy(string owner, Job j)
    {
        if (!held.TryGetValue(owner, out var h) || Now(owner) is { } now && now.Id != j.Id && !now.IsUnnamed) return;
        if (j.IsUnnamed) desk.Rename(j.Id, j.Goal, j.Place); // so that closing its window doesn't end it without the result
        held.Remove(owner);
        End(h);
        await h.Session.Close();
        // What it had begun since without a word about it has ended with that window.
        if (Now(owner) is { IsUnnamed: true } other) desk.End(other.Id, JobState.Done, "Finished.");
        Changed();
    }
    private void Ended(int id)
    {
        if (desk.TurnOf(id) is not { } t) return;
        if (held.TryGetValue(t.Owner, out var h)) h.Pass.End();
        // It said nothing about its work but this.
        else if (t.Job is { } i && desk.Job(i) is { IsUnnamed: true }) desk.End(i, JobState.Done, "Finished.");
    }
    private bool IsAtWork(string owner) => held.TryGetValue(owner, out var h) && (h.Busy > 0 || h.Asking is { IsAnswered: false }) || calls.TryGetValue(owner, out var c) && c.Ended == null || desk.Turns.Any(t => t.Owner == owner && t.State != TurnState.Ended);
    private void Lost(string owner, bool byUser, bool hadTurn)
    {
        // One that hadn't begun has nothing to do with the work that goes on. The agent hears of it when it asks for that one.
        if (byUser) (hadTurn || Now(owner) == null ? stopped : warned).Add(owner);
        if (!hadTurn) return;
        if (byUser) Forget(owner);
        foreach (var t in desk.Turns.Where(t => t.Owner == owner && t.State != TurnState.Ended).ToList()) desk.EndTurn(t.Id, byUser ? "the user stopped it" : "the agent did nothing");
        Stop(owner);
    }
    /// <summary>Lets an agent go on only in its turn. One that has said nothing about its work is put in line with what it does first. What to answer instead, or null.</summary>
    private async Task<JsonObject?> WaitForTurn(string key, string who, string what, Place place, double wait)
    {
        SayStopped(key);
        var j = desk.WorkOf(key) ?? Add(what, who, key, place, true);
        var now = await desk.WaitTurn(j.Id, wait) ?? throw new Failure("there is no such task");
        SayStopped(key);
        if (now.IsOver) throw new Failure($"Your work is off the list: {now.Answer} Put it in line again if it isn't done");
        if (!desk.IsTurn(j.Id) || desk.IsPaused(j.Id))
        {
            var note = Describe(now).Text("note");
            return new() { ["text"] = desk.IsPaused(j.Id) ? $"Nothing was done, because {note} (number {j.Id})." : $"It isn't your turn yet, so nothing was done. Your work is in line as number {j.Id}{(note != null ? ": " + note : "")}.", ["waiting"] = true, ["id"] = j.Id, ["failed"] = true };
        }
        desk.Touch(j.Id);
        return null;
    }
    private static (string, Place) Subject(string address) => Session.TargetOf(address) switch
    {
        Target.Page p => ($"Work on {Words.Clean(Links.Host(p.At))}", Place.Web),
        Target.App a => ($"Work in {Rules.Title(Words.Clean(a.Path)).Cut(60)}", Rules.IsStudio(a.Path) ? Place.Studio : Place.App),
        _ => ("Work in a hidden window", Place.Web),
    };

    // MARK: What only the user can do

    /// <summary>An agent's call for the user, one at a time for each agent. It is about the agent's own work, so a yes counts for nothing in here.</summary>
    private sealed class Call(string what, string link)
    {
        public string What => what;
        public string Link => link;
        public CancellationTokenSource Stop { get; } = new();
        public Task<bool> Answer { get; set; } = new TaskCompletionSource<bool>().Task;
        public DateTime? Ended { get; set; }
        public DateTime Asked { get; set; } = DateTime.UtcNow;
    }
    private readonly Dictionary<string, Call> calls = [];
    private readonly Dictionary<string, DateTime> refused = [];

    private async Task<JsonObject> Need(JsonObject a, string who, double wait)
    {
        string key = Text(a, "session", 100), text = Text(a, "text", 400), address = a.Text("link") ?? "";
        var isStep = a.Text("kind") == "allow";
        var what = $"{isStep} {text}";
        if (calls.TryGetValue(key, out var old))
        {
            var isSame = old.What == what && (address == "" || address == old.Link);
            // An answer counts only for what was on the pill.
            if (old.Ended is { } e && (!isSame || DateTime.UtcNow - e > TimeSpan.FromMinutes(10))) calls.Remove(key);
            else if (!isSame) throw new Failure("The user hasn't answered your last call yet. Call again with exactly the same text to keep waiting for that one");
        }
        if (!calls.TryGetValue(key, out var c))
        {
            // Somebody who has just said no doesn't want to be asked again at once.
            if (refused.TryGetValue(key, out var no) && DateTime.UtcNow - no < TimeSpan.FromMinutes(5)) throw new Failure("The user said not now, less than five minutes ago. Go on without it, or tell them in your conversation");
            if (calls.Values.Count(x => x.Ended == null) >= 6) throw new Failure("Six agents are waiting for the user already. Try again later");
            Uri? link = null;
            if (address != "" && ((link = Links.Parse(address)) is not { Scheme: "https", UserInfo: "" } || !Links.Host(link).Contains('.'))) throw new Failure("link must be a full https address");
            calls[key] = c = new Call(what, address);
            c.Answer = desk.Ask(isStep ? Asks.Approve : Asks.Help, who, text, isStep ? $"tells {who} to go ahead. It uses tools of its own, so {Home.Name} can’t check what it does" : "", Now(key)?.Id, isStep ? null : link, key, true, stop: c.Stop.Token);
            var it = c;
            Lapse(key, () => calls.GetValueOrDefault(key) == it && it.Ended == null ? it.Asked : null, it.Stop.Cancel);
            async Task end() { try { await it.Answer; } catch (Exception e) when (e is OperationCanceledException or Failure or Withdrawn) { } it.Ended = DateTime.UtcNow; }
            end().Go();
        }
        c.Asked = DateTime.MaxValue;
        try
        {
            if (!await IsDone(c.Answer, wait)) return new() { ["state"] = "waiting" };
            var yes = await c.Answer;
            if (calls.GetValueOrDefault(key) == c) { calls.Remove(key); if (!yes) refused[key] = DateTime.UtcNow; }
            return new() { ["state"] = yes ? "yes" : "no" };
        }
        catch (Exception e) when (e is OperationCanceledException or Withdrawn)
        {
            if (calls.GetValueOrDefault(key) == c) calls.Remove(key);
            SayStopped(key);
            throw new Failure("The call was taken back");
        }
        finally { c.Asked = DateTime.UtcNow; }
    }
    private static async Task<bool> IsDone(Task t, double seconds) => t.IsCompleted || await Task.WhenAny(t, Task.Delay(TimeSpan.FromSeconds(seconds))) == t;
    private void Forget(string key) { if (calls.Remove(key, out var c)) c.Stop.Cancel(); }
    /// <summary>A command waits by asking again and again. One that has stopped doing that was ended, and nobody is left to hear the answer. Tools of an agent say
    /// when they go, and may come back for an answer much later, so their questions stay. <paramref name="since"/> is when it last asked, or null when there is an answer.</summary>
    private async void Lapse(string key, Func<DateTime?> since, Action end)
    {
        if (!key.StartsWith("cli-")) return;
        while (since() is { } d)
        {
            if (DateTime.UtcNow - d > TimeSpan.FromSeconds(Patience)) { end(); return; }
            await Task.Delay(TimeSpan.FromSeconds(Patience / 4));
        }
    }
    /// <summary>Seconds after which a command's question lapses.</summary>
    internal double Patience { get; set; } = 300;
    /// <summary>When somebody last waited for an answer about the screen.</summary>
    private readonly Dictionary<int, DateTime> asked = [];
    private async Task<Turn> Granted(Turn t, double seconds)
    {
        asked[t.Id] = DateTime.MaxValue;
        try
        {
            var end = Awake.Now + seconds;
            while (desk.TurnOf(t.Id)?.State == TurnState.Waiting && Awake.Now < end) await Task.Delay(100);
            return desk.TurnOf(t.Id) ?? t with { State = TurnState.Ended, Note = "it is over" }; // cleared away meanwhile
        }
        finally { if (desk.TurnOf(t.Id)?.State == TurnState.Waiting) asked[t.Id] = DateTime.UtcNow; else asked.Remove(t.Id); }
    }

    // MARK: Exact clicks

    /// <summary>A turn at the user's screen lets this agent's own windows there be used, and only as long as it lasts.</summary>
    private bool HasScreen(Held h)
    {
        if (desk.Turn is not { } t || t.Owner != h.Key) return false;
        if (h.Pass.IsOver) { h.Pass.Begin(); h.Pass.Hands(true); }
        if (t.IsPaused) h.Pass.Pause();
        return true;
    }
    private Held Begin(string key, string who)
    {
        var h = new Held(key, who);
        async Task check()
        {
            if (h.IsClosed) throw new Stopped();
            if (Now(key) is { } j) await desk.Gate(j.Id);
            if (h.IsClosed) throw new Stopped();
        }
        Task<bool> ask(Asks kind, string q, string d) => h.IsClosed ? throw new Stopped() : desk.Ask(kind, who, q, d, desk.WorkOf(key)?.Id, owner: key, stop: h.Asking?.Stop.Token ?? default);
        async Task<ISurface> open(Target t, CancellationToken stop)
        {
            if (t is Target.App && !HasScreen(h)) throw new Failure("an app can only be used on the user's screen here. Ask for a turn with use_screen, and open it in that turn");
            return await opener(t, h.Pass, stop);
        }
        h.Session = new Session(false, open, (q, d) => ask(Asks.Approve, q, d), check: check, login: login((k, q, d) => ask(k, q, d))) { Pictured = d => { if (desk.WorkOf(key) is { } j) desk.Picture(d, j.Id); } };
        return held[key] = h;
    }
    private async Task<JsonObject> Exact(string command, JsonObject a, string who, double wait)
    {
        var key = Text(a, "session", 100);
        var window = Whole(a, "window");
        Sweep();
        if (a["gone"] != null)
        {
            Forget(key);
            desk.Withdraw(key);
            // Nobody is left to use the screen, or to give it back.
            stopped.Remove(key);
            warned.Remove(key);
            foreach (var j in desk.Jobs.Where(j => !j.ByUser && j.Owner == key && !j.IsOver).ToList()) desk.End(j.Id, JobState.Stopped, "The agent has gone.");
            foreach (var t in desk.Turns.Where(t => t.Owner == key && t.State != TurnState.Ended).ToList()) desk.EndTurn(t.Id, "the agent is gone");
            if (!held.ContainsKey(key)) return new() { ["text"] = "Closed." };
        }
        if (command != "close")
        {
            if (command != "open" && !held.ContainsKey(key) && !stopped.Contains(key)) throw new Failure("No window is open. Use open first.");
            // Before its turn, or one that can't use it would keep it.
            if (command == "open" && !held.ContainsKey(key) && held.Count >= 4) throw new Failure(isFull);
            var (what, place) = Subject(command == "open" ? a.Text("address") ?? "" : held.GetValueOrDefault(key)?.Apps.FirstOrDefault() ?? "");
            if (await WaitForTurn(key, who, what, place, wait) is { } no) return no;
        }
        if (!held.TryGetValue(key, out var h))
        {
            if (command != "open") throw new Failure("No window is open. Use open first.");
            if (held.Count >= 4)
            {
                if (Now(key) is { IsUnnamed: true } j) desk.End(j.Id, JobState.Stopped, "There was no room for its window.");
                throw new Failure(isFull);
            }
            h = Begin(key, who);
        }
        var s = h.Session;
        // An answer that the agent didn't come back for must not hold up what it does next. After a yes that is the step itself. A no it has to hear
        // first, or the user would soon be asked the same again.
        if (h.Asking is { IsAnswered: true } && command is "open" or "act" && await Uncollected(h) is { } late) return late;
        HasScreen(h);
        h.Busy++;
        Changed();
        try
        {
            Result r;
            switch (command)
            {
                case "open":
                    if (a.Flag("account") == true) throw new Failure("no login of the user can be used here yet. If the task needs one, say so and finish: they have to do that part themselves");
                    r = await s.Open(Text(a, "address", 2000), [.. a.Texts("files").Select(f => Agent.Whole(f))], a.Flag("keep") ?? false, a.Text("why") ?? "");
                    break;
                case "act":
                    if (h.Asking != null) throw new Failure("The user hasn't answered your question yet. Call ask_user with the same question to keep waiting.");
                    r = await s.Do(a["actions"] is JsonArray list ? [.. list.Select(Agent.From)] : [], window);
                    break;
                case "look": r = await s.Look(window); break;
                case "ask_user":
                {
                    var q = Text(a, "question", 500);
                    var id = Whole(a, "id");
                    var step = a.Object("action");
                    var what = $"{window ?? 0} {id ?? 0} {(step != null ? new JsonObject(step.OrderBy(x => x.Key, StringComparer.Ordinal).Select(x => KeyValuePair.Create(x.Key, x.Value?.DeepClone()))).ToJsonString() : "")} {q}";
                    if (h.Asking is { IsAnswered: true } && h.Asking.What != what && await Uncollected(h) is { } unheard) return unheard;
                    if (h.Asking is { } old && old.What != what) throw new Failure("The user hasn't answered your last question yet. Call ask_user with exactly the same question and step to keep waiting.");
                    if (h.Asking is not { } mine)
                    {
                        h.Asking = mine = new Asked(what);
                        mine.Answer = s.AskUser(q, id, step != null ? Agent.From(step) : null, window);
                        Lapse(key, () => h.Asking == mine && !mine.IsAnswered ? mine.At : null, mine.Stop.Cancel);
                    }
                    mine.At = DateTime.MaxValue;
                    try
                    {
                        if (!await IsDone(mine.Answer, wait)) return new() { ["text"] = "The user hasn't answered yet. Call ask_user again with the same question to keep waiting.", ["waiting"] = true };
                        r = await mine.Answer;
                        h.Asking = null;
                    }
                    catch (Exception e) when (e is OperationCanceledException or Failure)
                    {
                        if (h.Asking == mine) h.Asking = null;
                        if (e is Failure) throw;
                        SayStopped(key);
                        throw new Failure("The question was taken back. Ask again if it is still needed");
                    }
                    finally { mine.At = DateTime.UtcNow; }
                    break;
                }
                default:
                    r = window is { } w ? await s.Close(w) : new("Closed.");
                    if (window == null && !r.Failed || s.IsEmpty) { held.Remove(key); End(h); await s.Close(); }
                    break;
            }
            h.Apps = await s.Apps();
            // Only the place: what a page or an agent says about it has no business in the user's list.
            if (held.ContainsKey(key) && Now(key) is { } at && await s.Place() is { Length: > 0 } p) desk.Doing(at.Id, $"working in {Words.Clean(p.Cut(60))}");
            var d = new JsonObject { ["text"] = r.Text };
            if (r.Failed) d["failed"] = true;
            if (r.Yes is { } y) d["state"] = y ? "yes" : "no";
            if (r.Picture is { } picture) d["picture"] = Convert.ToBase64String(picture);
            return d;
        }
        finally
        {
            h.Busy--;
            h.Used = DateTime.UtcNow;
            if (Now(key) is { } j) desk.Touch(j.Id);
            // One that opened nothing would keep a place.
            if (s.IsEmpty && h.Busy == 0 && h.Asking == null && held.GetValueOrDefault(key) == h) { h.IsClosed = true; held.Remove(key); }
            if (!held.ContainsKey(key) && Now(key) is { IsUnnamed: true } done) desk.End(done.Id, JobState.Done, "Finished.");
            Changed();
            Afterwards(9, () => Changed()).Go(); // then the pill goes away
            Afterwards(rest + 1, Sweep).Go();
        }
    }
    private static async Task Afterwards(double seconds, Action what) { await Task.Delay(TimeSpan.FromSeconds(seconds)); what(); }
    private const string isFull = "Four agents have windows open already. Try again later.";
    /// <summary>Clears away an answer that nobody came back for. What to tell the agent instead of doing anything, if it was a no.</summary>
    private static async Task<JsonObject?> Uncollected(Held h)
    {
        Result? answer = null;
        try { if (h.Asking is { } q) answer = await q.Answer; } catch (Exception e) when (e is OperationCanceledException or Failure) { }
        h.Asking = null;
        return answer?.Yes == false ? new() { ["text"] = "Nothing was done now, because the user has answered your question meanwhile. " + answer.Text, ["failed"] = true, ["state"] = "no" } : null;
    }
    private const double rest = 600;
    /// <summary>Pages nobody used for ten minutes are closed, so a forgotten one takes no memory.</summary>
    private void Sweep()
    {
        foreach (var h in held.Values.Where(h => h.Busy == 0 && h.Asking?.IsAnswered != false && !(desk.WorkOf(h.Key) is { Started: not null } j && desk.IsPaused(j.Id)) && DateTime.UtcNow - h.Used > TimeSpan.FromSeconds(rest)).ToList()) { held.Remove(h.Key); End(h); }
    }
}
