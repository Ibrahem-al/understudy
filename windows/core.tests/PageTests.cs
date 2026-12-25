namespace Understudy.Tests;

/// <summary>What the window says, and what its buttons do.</summary>
public sealed class PageTests : Checks
{
    private readonly PretendPlatform pc = new();
    private readonly string folder = System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us-pages-{Guid.NewGuid()}");
    private static readonly Ready fine = new(true, true, "Google Chrome", true, true, false, false, @"C:\Programs\understudy.exe");
    public override void Dispose() { try { Directory.Delete(folder, true); } catch (DirectoryNotFoundException) { } base.Dispose(); }
    private static IEnumerable<Row> Rows(Page p) => p.Parts.SelectMany(x => x.Rows);
    private static Row The(Page p, string id) => Rows(p).First(r => r.Id == id);
    private Engine Of() => new(pc, folder, (_, _) => new PretendClaude(PretendClaude.Call(("done", """{"success":true,"answer":"Nine o'clock.\nPlatform 4."}"""))) { Takes = 0.2 }.Client());

    [Fact] public void TheTasks() => Loop.Run(async () =>
    {
        var e = Of();
        Expect(e.Home() is { Title: "Nothing is going on", Act: null } h && !Rows(h).Any() && h.None.StartsWith("Press Ctrl+Alt+Space and type"));
        var id = e.Typed("when does the train leave?");
        Expect(e.Home() is var now && now.Title == "Nothing needs you" && now.Parts[0].Rows.Single() is { Mark: Mark.Working } r && r.Acts.Select(a => a.Title).SequenceEqual(["Pause", "Stop"]), string.Join('|', Rows(now)));
        Expect(e.Press(The(now, $"task {id}").Acts[0]) && The(e.Home(), $"task {id}") is { Mark: Mark.Paused, Acts: [{ Title: "Go on", IsYes: true }, _] });
        Expect(e.Press(The(e.Home(), $"task {id}").Acts[0]));
        await Eventually("it is over", () => e.Desk.Job(id)!.IsOver);
        var over = The(e.Home(), $"task {id}");
        Expect(over is { Mark: Mark.Good, Text: "Nine o'clock.", Whole: "Nine o'clock.\nPlatform 4." } && over.MoreActs.Any(a => a.Title == "Do it again"), over.Face);
        e.Desk.Add("tidy up", "Claude", false, owner: "c");
        Expect(Rows(e.Home()).Any(x => x.Text.StartsWith("Claude: ") || x.Text.StartsWith("Its turn")), string.Join('|', Rows(e.Home()).Select(x => x.Text)));
        e.ShutDown();
    });
    [Fact] public void WhatItMayUse() => Loop.Run(async () =>
    {
        await Task.Yield();
        var e = Of();
        var screen = The(e.Access(), "screen").List!.Value;
        Expect(screen is { Title: "Ask each time", Now: 0 } && screen.Acts.Skip(1).All(a => a.Gives) && !screen.Acts[0].Gives);
        Expect(e.Press(screen.Acts[2]) && e.Desk.IsScreenOpen && The(e.Access(), "screen").List!.Value is { Now: null } open && open.Title.StartsWith("Until "));
        Expect(e.Press(screen.Acts[0]) && !e.Desk.IsScreenOpen);
        Expect(The(e.Access(), "away") is { Chosen: 0 } away && e.Press(away.Choice[1]) && !e.Settings.WhileAway && The(e.Access(), "away").Chosen == 1);
        // Only allowing needs the user's own hand. Taking back never does.
        Expect(The(e.Access(), "agents") is { Chosen: 0 } agents && agents.Choice[0].Gives && !agents.Choice[1].Gives && e.Press(agents.Choice[1]) && !e.Settings.AgentsMayUse);
        Expect(The(e.Access(), "screen").List == null && Rows(e.Access()).All(r => r.Id != "away"));
        Expect(e.Press(e.Access().Act!));
        Expect(Pages.Connect("claude", "\"C:\\a b\\understudy.exe\"") == "claude mcp add --scope user understudy -- \"C:\\a b\\understudy.exe\" mcp" && Pages.Connect("codex", "u.exe") == "codex mcp add understudy -- u.exe mcp");
        e.ShutDown();
    });
    [Fact] public void TheSettings() => Loop.Run(async () =>
    {
        await Task.Yield();
        var e = Of();
        Expect(The(e.Options(fine), "claude") is { Secret: null, Mark: Mark.Good });
        Expect(The(e.Options(fine with { HasKey = false }), "claude") is { Secret: { Gives: true, Do: Do.Key } });
        var day = The(e.Options(fine), "day").List!.Value;
        Expect(day.Title == "$10" && day.Acts.Where(a => a.Gives).Select(a => a.Title).SequenceEqual(["$20", "$50"]), string.Join(' ', day.Acts.Select(a => a.Title)));
        Expect(e.Press(day.Acts[1]) && e.Settings.DayLimit == 2 && The(e.Options(fine), "day").List!.Value.Title == "$2");
        e.Settings = e.Settings with { MonthLimit = 33.5 };
        Expect(The(e.Options(fine), "month").List!.Value is { Title: "$33.50" } month && month.Acts[month.Now!.Value].Title == "$33.50");
        e.Purse.Add(2.5);
        Expect(The(e.Options(fine), "spent").Title == "$2.50 so far this month, $2.50 of it today" && await Throws<Failure>(() => { e.Purse.Check(); return Task.CompletedTask; }));
        // What belongs to this PC is the app's.
        Expect(!e.Press(The(e.Options(fine), "login").Choice[0]) && !e.Press(The(e.Options(fine), "key").List!.Value.Acts[0]));
        e.ShutDown();
    });
    [Fact] public void TheKey() => Loop.Run(async () =>
    {
        var answer = 200;
        var e = new Engine(pc, folder, (_, _) => new PretendClaude(new PretendClaude.Says(answer, "{}")).Client());
        // One that can't be a key isn't saved, and neither is one that Anthropic doesn't take.
        List<string> kept = [];
        var key = "sk-" + "ant-" + new string('x', 24);
        Expect(await e.TakeKey("hello", k => { kept.Add(k); return true; }) == null && The(e.Options(fine with { HasKey = false }), "claude").Text.StartsWith("That doesn’t look like"));
        answer = 401;
        Expect(await e.TakeKey(key, k => { kept.Add(k); return true; }) == null && The(e.Options(fine with { HasKey = false }), "claude").Text.StartsWith("Anthropic doesn’t accept") && kept.Count == 0);
        await e.CheckKey();
        Expect(The(e.Options(fine), "claude") is { Mark: Mark.Bad } && The(e.Check(fine), "claude").Mark == Mark.Bad);
        // Nobody can say now, so it is saved all the same.
        answer = 529;
        Expect(await e.TakeKey(key, k => { kept.Add(k); return true; }) == key && e.KeyWorks == null && kept.SequenceEqual([key]));
        await e.CheckKey();
        Expect(The(e.Options(fine), "claude") is { Mark: Mark.Good } unsure && unsure.Text.Contains("529"));
        answer = 200;
        Expect(await e.TakeKey(" " + key + " ", _ => false) == null && await e.TakeKey(key, _ => true) == key && e.KeyWorks == true && The(e.Options(fine), "claude").Text.Contains("accepts"));
        e.ForgetKey();
        Expect(The(e.Options(fine with { HasKey = false }), "claude").Text.StartsWith("Without one"));
        e.ShutDown();
    });
    [Fact] public void WhatItNeeds() => Loop.Run(async () =>
    {
        await Task.Yield();
        var e = Of();
        Expect(e.Check(fine).Title == "Ready");
        var p = e.Check(fine with { HasKey = false, Browser = "Brave", IsBrowserFine = false, IsAbove = true });
        Expect(p.Title == "Almost ready" && Rows(p).Count(r => r.Mark == Mark.Asking) == 3 && The(p, "browser").Title.Contains("Edge, not Brave"), string.Join('|', Rows(p)));
        e.ShutDown();
    });
    [Fact] public void KeysThatOpenTheBox()
    {
        Expect(Shortcuts.Shown("ctrl+alt+space") == "Ctrl+Alt+Space" && Shortcuts.Shown(Shortcuts.TakeBack) == "Ctrl+Alt+Esc");
        foreach (var s in Shortcuts.Choices.Append(Shortcuts.TakeBack)) Expect(Shortcuts.Keys(s) is { } k && (k.Mods & 7) is not (0 or 4), s);
        foreach (var s in new[] { "a", "space", "shift+a", "ctrl+c", "", "alt+space" }) Expect(Shortcuts.Keys(s) == null, s);
        Expect(Shortcuts.Choices[0] == new Settings().Shortcut);
    }
}
