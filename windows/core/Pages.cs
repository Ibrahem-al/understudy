using System.Globalization;

namespace Understudy;

public enum Mark { None, Working, Asking, Waiting, Paused, Good, Bad }
public enum Do { Card, Pause, GoOn, First, Again, Agents, Away, Screen, Shortcut, AtLogin, Key, CheckKey, KeyPage, Day, Month, Connect, Everything, Look }
/// <summary>A button in the window.</summary>
public sealed record PageAct(string Title, Do Do, int Id = 0, string Text = "", Tag? Tag = null)
{
    public static PageAct Of(string title, Tap tap, int id = 0, string text = "") => new(title, Do.Card, Tag: new(tap, id, text));
    /// <summary>Agrees to something. Then no click that was on its way may count.</summary>
    public bool IsYes => Do == Do.GoOn;
    /// <summary>Allows more from now on.</summary>
    public bool Gives { get; init; }
}
public sealed record Row(string Id, string Title, string Text = "", Mark Mark = Mark.None)
{
    public IReadOnlyList<PageAct> Acts { get; init; } = [];
    /// <summary>One of several, side by side, and which one it is now.</summary>
    public IReadOnlyList<PageAct> Choice { get; init; } = [];
    public int Chosen { get; init; }
    /// <summary>A button that opens this list. A tick is at the one it is now.</summary>
    public (string Title, IReadOnlyList<PageAct> Acts, int? Now)? List { get; init; }
    /// <summary>All of it, when the row is opened, and what can be done with it then.</summary>
    public string Whole { get; init; } = "";
    public IReadOnlyList<PageAct> MoreActs { get; init; } = [];
    /// <summary>What can be typed here goes to this button. It shows as dots.</summary>
    public PageAct? Secret { get; init; }
    /// <summary>Everything that is to be seen of it. As long as it stays the same, the row isn't drawn again.</summary>
    public string Face => string.Join('\u0001', [Id, Title, Text, $"{Mark}", .. Acts, "choice", .. Choice, $"{Chosen}", List?.Title, .. List?.Acts ?? [], $"{List?.Now}", Whole, .. MoreActs, Secret]);
}
public sealed record Part(string Title, IReadOnlyList<Row> Rows);
/// <summary>What the window shows, as plain data: it is made anew whenever something changes, and only what differs is drawn again.</summary>
public sealed record Page(string Title)
{
    public PageAct? Act { get; init; }
    public IReadOnlyList<Card> Asks { get; init; } = [];
    public IReadOnlyList<Part> Parts { get; init; } = [];
    /// <summary>When there is nothing at all.</summary>
    public string None { get; init; } = "";
}

/// <summary>What the pages need to know about this PC.</summary>
/// <param name="Shortcut">Whether the shortcut works.</param>
/// <param name="Browser">The user's browser, and whether tasks can use it.</param>
/// <param name="HasPages">Whether pages out of sight can be opened.</param>
/// <param name="Command">understudy.exe, ready to be typed.</param>
public sealed record Ready(bool HasKey, bool Shortcut, string Browser, bool IsBrowserFine, bool HasPages, bool IsAbove, bool AtLogin, string Command);

/// <summary>The sections of the window.</summary>
public static class Pages
{
    private static string First(string s) => s.Trim().Split('\n')[0].Trim();
    private static string Large(string s) => s == "" ? s : char.ToUpperInvariant(s[0]) + s[1..];

    public static Page Home(this Engine e, bool hasShortcut = true)
    {
        var desk = e.Desk;
        var lines = desk.Lines;
        var others = e.Commands.Busy.Where(b => !desk.Jobs.Any(j => !j.ByUser && j.Owner == b.Session && !j.IsOver))
            .Select(b => new Row($"agent {b.Session}", $"{b.Who} is using a hidden window", Mark: Mark.Working) { Acts = [PageAct.Of("Stop", Tap.StopAgent, text: b.Session)] }).ToList();
        var old = desk.Jobs.Where(j => j.IsOver && !j.IsUnnamed).TakeLast(40).Reverse().ToList();
        bool isToday(Job j) => (j.Ended ?? j.Created).ToLocalTime().Date == DateTime.Now.Date;
        var asks = desk.Asking.Select(e.Ask).ToList();
        var n = asks.Count;
        return new(n switch { 0 => lines.Count + others.Count == 0 ? "Nothing is going on" : "Nothing needs you", 1 => "One thing needs you", _ => $"{n} things need you" })
        {
            Act = lines.Count + others.Count > 1 ? PageAct.Of("Stop all", Tap.StopAll) : null, Asks = asks,
            Parts = [new("Now", [.. lines.Where(l => !l.IsInLine).Select(Line), .. others]), new("In line", [.. lines.Where(l => l.IsInLine).Select(Line)]), new("Earlier today", [.. old.Where(isToday).Select(Over)]), new("Before", [.. old.Where(j => !isToday(j)).Select(Over)])],
            None = $"{(hasShortcut ? $"Press {Shortcuts.Shown(e.Settings.Shortcut)}" : "Click the sign beside the clock")} and type what you need. What you ask for, and what agents do for you, shows here.",
        };
    }
    internal static Row Line(TaskLine l)
    {
        List<PageAct> acts = [];
        if (l is { ByUser: true, State: JobState.Waiting, IsInLine: true }) acts.Add(new("Do it now", Do.First, l.Id)); else if (l is { CanGoUp: true, ByUser: false }) acts.Add(new("Do next", Do.First, l.Id));
        if (l.State != JobState.Asking) acts.Add(l.State == JobState.Paused ? new("Go on", Do.GoOn, l.Id) : new("Pause", Do.Pause, l.Id));
        return new($"task {l.Id}", First(l.Title), Large(l.Status), l.State switch { JobState.Working => Mark.Working, JobState.Asking => Mark.Asking, JobState.Paused => Mark.Paused, _ => Mark.Waiting }) { Acts = [.. acts, PageAct.Of("Stop", Tap.Stop, l.Id)] };
    }
    /// <summary>A task that is over. An agent's words are never without its name.</summary>
    internal static Row Over(Job j)
    {
        string answer = j.Answer.Trim(), first = First(answer), who = j.ByUser ? "" : $"{j.From}: ";
        List<PageAct> more = [PageAct.Of("Copy", Tap.Copy, j.Id)];
        if (j.ByUser) more.Add(new("Do it again", Do.Again, j.Id));
        List<PageAct> acts = OnlyNamed.PageOf(j) != null ? [PageAct.Of(j.Opened ? "Open again" : "Open page", Tap.Page, j.Id)] : [];
        if (j is { ByUser: true, Cut: true }) acts.Insert(0, PageAct.Of("Go on", Tap.Further, j.Id));
        return new($"task {j.Id}", First(j.Title), who + j.State switch { JobState.Stopped => "Stopped.", JobState.Failed => first.StartsWith("It didn") ? first : $"Didn’t work. {first}".Trim(), _ => first == "" ? "Done." : first }, j.State == JobState.Done ? Mark.Good : Mark.Bad)
        {
            Acts = acts,
            Whole = answer == "" ? "" : who + answer, MoreActs = answer == "" ? [] : more,
        };
    }

    public static Page Access(this Engine e)
    {
        var s = e.Settings;
        var until = e.Desk.OpenUntil is { } u && u > DateTime.UtcNow ? u : (DateTime?)null;
        const string title = "Your screen and cursor";
        List<Row> pc = [];
        if (e.Desk.Turn is { } t) pc.Add(new("screen", title, $"{t.Who} is using them now. Moving the mouse takes them back at once.") { Acts = [PageAct.Of("Take back", Tap.TakeBack)] });
        else
        {
            PageAct times(string words, int minutes) => new($"Allow for {words}", Do.Screen, minutes) { Gives = true };
            pc.Add(new("screen", title, until == null ? "Moving the mouse takes them back at once." : "Agents may use them without asking. Risky steps still ask.")
            { List = s.AgentsMayUse ? (until is { } to ? $"Until {to.ToLocalTime():t}" : "Ask each time", [new("Ask each time", Do.Screen), times("15 minutes", 15), times("1 hour", 60), times("8 hours", 480)], until == null ? 0 : null) : null });
        }
        // It belongs right beside "Ask each time".
        if (s.AgentsMayUse) pc.Add(new("away", "When you’re away for 5 minutes", "Agents may use them until you’re back, unless a video plays or it’s locked.") { Choice = [new("Allow", Do.Away, 1) { Gives = true }, new("Wait for me", Do.Away)], Chosen = s.WhileAway ? 0 : 1 });
        return new("What it may use")
        {
            Act = new("Take everything back", Do.Everything),
            Parts =
            [
                new("Your PC", pc),
                new("Your own tasks", s.Front ? [new("mine", "What you ask for", "Begins at once, in front of you, in your browser or app. Sending, paying, deleting and installing still ask.")] : []),
                new("Agents",
                [
                    new("agents", "Agents on this PC", "They do their work themselves, and ask before risky steps.") { Choice = [new("Allow", Do.Agents, 1) { Gives = true }, new("Off", Do.Agents)], Chosen = s.AgentsMayUse ? 0 : 1 },
                    new("connect", "Connect another agent", "Copies a command to run once in the Terminal.") { List = ("Copy command", [new("For Claude Code", Do.Connect, Text: "claude"), new("For Codex", Do.Connect, Text: "codex")], null) },
                ]),
            ],
        };
    }
    /// <summary>The command that tells an agent about this app.</summary>
    public static string Connect(string agent, string command) => $"{agent} mcp add {(agent == "claude" ? "--scope user " : "")}understudy -- {command} mcp";

    public static readonly int[] Days = [1, 2, 5, 10, 20, 50], Months = [10, 25, 50, 100, 150, 200, 300];
    public static Page Options(this Engine e, Ready r)
    {
        var s = e.Settings;
        Row limit(string id, string title, string text, Do what, int[] all, double now)
        {
            // One that was written into the file by hand stands there too.
            var some = all.Select(n => (double)n).Append(now).Distinct().Order().ToList();
            return new(id, title, text) { List = (Purse.Dollars(now), [.. some.Select(n => new PageAct(Purse.Dollars(n), what, Text: n.ToString("R", CultureInfo.InvariantCulture)) { Gives = n > now })], some.IndexOf(now)) };
        }
        return new("Settings")
        {
            Parts =
            [
                new("Claude", [e.KeyRow(r)]),
                new("How you call it", [new("key", "Shortcut", r.Shortcut ? "Opens the box, wherever you are." : "Another app has this shortcut. Choose another one.") { List = (Shortcuts.Shown(s.Shortcut), [.. Shortcuts.Choices.Select(k => new PageAct(Shortcuts.Shown(k), Do.Shortcut, Text: k))], Array.IndexOf(Shortcuts.Choices, s.Shortcut) is >= 0 and var i ? i : null) }]),
                new("This PC", [new("login", "Open when you sign in", "It waits out of sight and uses next to no power.") { Choice = [new("On", Do.AtLogin, 1), new("Off", Do.AtLogin)], Chosen = r.AtLogin ? 0 : 1 }]),
                new("What it costs",
                [
                    new("spent", string.Create(CultureInfo.InvariantCulture, $"${e.Purse.ThisMonth:0.00} so far this month, ${e.Purse.SpentToday:0.00} of it today"), "Only your own tasks cost something. What agents do themselves is free here."),
                    limit("day", "At most in a day", "Then your tasks stop until tomorrow.", Do.Day, Days, s.DayLimit),
                    limit("month", "At most in a month", "Then they stop until the next one.", Do.Month, Months, s.MonthLimit),
                ]),
            ],
        };
    }
    private static Row KeyRow(this Engine e, Ready r)
    {
        const string title = "Anthropic API key";
        if (!r.HasKey) return new("claude", title, e.KeyProblem != "" ? e.KeyProblem : "Without one Understudy only opens sites and apps by name, closes tabs, and sets the volume. You make it at platform.claude.com.", Mark.Asking) { Secret = new("Save", Do.Key, 1) { Gives = true }, Acts = [new("Make one", Do.KeyPage)] };
        var text = e.KeyWorks switch
        {
            true => "In the Windows Credential Manager, and Anthropic accepts it.",
            false => "Anthropic doesn’t accept this key. Remove it and paste another one.",
            null => e.KeyProblem != "" ? e.KeyProblem : "In the Windows Credential Manager. Your tasks are paid with it.",
        };
        return new("claude", title, text, e.KeyWorks == false ? Mark.Bad : Mark.Good) { Acts = [new("Check", Do.CheckKey), new("Remove", Do.Key)] };
    }

    /// <summary>What has to be there, and what to do when it isn't.</summary>
    public static Page Check(this Engine e, Ready r)
    {
        static Row row(string id, bool isFine, string title, string text, params PageAct[] acts) => new(id, title, text, isFine ? Mark.Good : Mark.Asking) { Acts = isFine ? [] : acts };
        List<Row> all =
        [
            e.KeyRow(r),
            row("shortcut", r.Shortcut, r.Shortcut ? $"{Shortcuts.Shown(e.Settings.Shortcut)} opens the box" : $"{Shortcuts.Shown(e.Settings.Shortcut)} belongs to another app", r.Shortcut ? "Type what you want and press Enter." : "Choose another shortcut in Settings. The sign beside the clock opens the box too.", new PageAct("Settings", Do.Look, Text: "settings")),
            row("browser", r.IsBrowserFine, r.IsBrowserFine ? $"Your tasks use {r.Browser}" : $"Your tasks use Microsoft Edge, not {r.Browser}", r.IsBrowserFine ? "Your own one, where you’re signed in." : "Only Edge, Chrome and Firefox can be used. To change it, choose one of them as your browser in Windows."),
            row("pages", r.HasPages, "Web pages out of sight", r.HasPages ? "Agents’ pages, and yours “in the background”. They’re signed in nowhere." : "The WebView2 Runtime is missing. Get it from Microsoft: developer.microsoft.com/microsoft-edge/webview2"),
        ];
        if (r.IsAbove) all.Add(row("above", false, "It runs as administrator", "It doesn’t need that, and shouldn’t have it. Quit it and start it from the Start menu."));
        return new(all.All(x => x.Mark == Mark.Good) ? "Ready" : "Almost ready") { Parts = [new("What it needs", all), new("What it can’t use", [new("never", "Windows that run as administrator", "Nor the questions that Windows itself asks on a dark screen. No other program may use those. You do that part.")])] };
    }

    /// <summary>What a button in the window does, as far as it is about tasks and what is allowed. False: it is about this PC, and the app does it.</summary>
    public static bool Press(this Engine e, PageAct a)
    {
        double number() => double.TryParse(a.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && double.IsFinite(d) && d >= 0 ? d : throw new ArgumentException(a.Text);
        switch (a.Do)
        {
            case Do.Card when a.Tag is { Tap: not (Tap.Copy or Tap.Dismiss or Tap.Unfold or Tap.Settings) } t: e.Press(t); break;
            case Do.Pause: e.Desk.Pause(a.Id); break;
            case Do.GoOn: e.Desk.Resume(a.Id); break;
            case Do.First: if (e.Desk.Job(a.Id)?.ByUser == true) e.Desk.Now(a.Id); else e.Desk.Move(a.Id, 1); break;
            case Do.Again: e.Desk.Again(a.Id); break;
            case Do.Agents: e.SwitchAgents(a.Id == 1); break;
            case Do.Away: e.Settings = e.Settings with { WhileAway = a.Id == 1 }; break;
            case Do.Screen: if (a.Id > 0) e.Desk.GiveScreen(a.Id); else e.TakeBack(); break;
            case Do.Day: e.Settings = e.Settings with { DayLimit = number() }; break;
            case Do.Month: e.Settings = e.Settings with { MonthLimit = number() }; break;
            // Everything stops, and what was allowed is asked for again.
            case Do.Everything: e.StopAll(); e.TakeBack(); break;
            default: return false;
        }
        e.Desk.Changed();
        return true;
    }
}

/// <summary>Keys that open the box from everywhere.</summary>
public static class Shortcuts
{
    /// <summary>Windows itself has Alt+Space, and Windows+Space changes the keyboard's language.</summary>
    public static readonly string[] Choices = ["ctrl+alt+space", "ctrl+shift+space", "ctrl+alt+shift+space", "ctrl+alt+enter"];
    public const string TakeBack = "ctrl+alt+escape";
    public static string Shown(string s) => string.Join("+", s.Split('+').Select(p => p == "escape" ? "Esc" : p == "" ? "" : char.ToUpperInvariant(p[0]) + p[1..]));
    /// <summary>The settings are only a file: nothing in it may take a key that is used for typing. Null for one that isn't offered.</summary>
    public static (uint Mods, uint Key)? Keys(string s)
    {
        if (!Choices.Contains(s) && s != TakeBack) return null;
        var p = s.Split('+');
        uint mods = 0x4000; // not again and again while they are held
        foreach (var m in p[..^1]) mods |= m switch { "alt" => 1u, "ctrl" => 2u, "shift" => 4u, _ => 0u };
        return (mods, p[^1] switch { "space" => 0x20u, "enter" => 0x0Du, _ => 0x1Bu });
    }
}
