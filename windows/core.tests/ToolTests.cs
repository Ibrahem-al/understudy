using System.IO.Pipes;
using System.Text;

namespace Understudy.Tests;

/// <summary>The command, the tools for agents, and the pipe between them and the app.</summary>
public sealed class ToolTests : Checks
{
    private readonly List<(string Command, JsonObject Args, string Who)> calls = [];
    private Func<string, JsonObject, JsonObject?> answers = (_, _) => [];
    private int launched;
    private Client Of(string? agent = "Codex") => new((c, a, w) => { calls.Add((c, (JsonObject)a.DeepClone(), w)); return Task.FromResult(answers(c, a)); }, () => launched++, new(agent ?? "An agent", "42", agent != null), @"C:\Program Files\Understudy\understudy.exe");
    private async Task<(int Code, string Text, string Errors)> Cli(string[] a, string input = "")
    {
        StringWriter text = new() { NewLine = "\n" }, errors = new() { NewLine = "\n" };
        var code = await new Cli(Of(), text, errors, new StringReader(input)).Run(a);
        return (code, text.ToString(), errors.ToString());
    }

    [Fact] public async Task TheCommand()
    {
        answers = (c, a) => c switch
        {
            "queue" => O("id", 7, "state", "waiting"),
            "wait" => calls.Count(x => x.Command == "wait") < 3 ? O("id", 7, "state", "waiting") : O("id", 7, "state", "working", "turn", true),
            "open" => O("text", "Page \"Pens\""), "act" => O("text", "pressed", "failed", (string?)a["window"] == "2"),
            "ask_user" => calls.Count(x => x.Command == "ask_user") < 2 ? O("waiting", true) : O("state", "yes", "text", "The user said yes."),
            "need" => O("state", "no"), "status" => O("tasks", new[] { new { id = 7, state = "working", goal = "test", answer = "fine" } }),
            _ => O(),
        };
        var r = await Cli(["queue", "test the shop", "--where", "web"]);
        Expect(r == (0, "7\nit is your turn (7)\n", ""), $"{r}");
        Expect(calls[0].Args.ToJsonString() is var q && q.Contains("\"session\":\"cli-42\"") && calls[0].Who == "Codex" && calls.Count == 4, q);
        Expect((await Cli(["queue", "test"])) is (1, "", var e) && e.Contains("--where"));
        Expect((await Cli(["queue", "x", "--where", "web", "--no-wait"])) == (0, "7\n", ""));
        Expect((await Cli(["open", "https://a.example/", "--from", "Tester", "--session", "two"])).Text == "Page \"Pens\"\n" && calls[^1].Who == "Tester" && (string?)calls[^1].Args["session"] == "cli-42-two");
        Expect((await Cli(["act", """[{"do":"click","id":4}]"""])).Code == 0 && calls[^1].Args["actions"]!.ToJsonString() == """[{"do":"click","id":4}]""");
        Expect((await Cli(["act", "-", "--window", "2"], """[{"do":"click","id":4}]""")).Code == 1, "it failed");
        var file = Temp("actions");
        File.WriteAllText(file, "[]");
        Expect((await Cli(["act", "@" + file])).Code == 0);
        File.Delete(file);
        Expect((await Cli(["act", "{not json"])) is (1, _, var bad) && bad.Contains("JSON list"));
        Expect((await Cli(["ask", "Send it?", "--id", "4"])) == (0, "The user said yes.\n", ""));
        Expect((await Cli(["ask", "Send it?"])).Code == 1);
        Expect((await Cli(["need", "sign in to the shop", "--link", "https://shop.example/"])) == (1, "the user said not now\n", ""));
        Expect((await Cli(["status"])).Text == "7  working  test\n    fine\n");
        Expect((await Cli(["finish", "all good"])).Text.StartsWith("off the list"));
        Expect((await Cli([])).Text.Contains("queue \"WHAT\"") && (await Cli(["open", "x", "--help"])).Text.Contains("queue \"WHAT\""));
        Expect((await Cli(["fly"])).Code == 1 && (await Cli(["open", "x", "--fast"])).Errors.Contains("unknown option --fast"));
        Expect(launched == 0);
        Expect(Understudy.Cli.Help.Split('\n').All(l => l.Length < 160), "it fits into a console");
    }
    [Fact] public async Task TheAppIsStartedWhenItIsNeeded()
    {
        answers = (_, _) => launched == 0 ? null : O("text", "here");
        Expect((await Cli(["ping"])) is (1, "", var e) && e.Contains("isn't running") && launched == 0, "that only looks");
        Expect((await Cli(["open", "https://a.example/"])) == (0, "here\n", "") && launched == 1);
        Expect((await Cli(["start"])).Code == 0 && launched == 1 && (await Cli(["ping"])).Code == 0);
    }
    [Fact] public async Task TheTools()
    {
        answers = (c, a) => c switch
        {
            "queue" => O("id", 7, "state", "waiting", "note", "it comes after “x”"), "status" => O("id", 7, "state", "working", "turn", true), "open" => O("text", "Page \"Pens\""), "act" => throw new Failure("The user stopped this."),
            "look" => O("picture", "AAAA", "text", "[1 button]"), "need" => O("state", "yes"), _ => O(),
        };
        string call(int id, string name, object a) => O("jsonrpc", "2.0", "id", id, "method", "tools/call", "params", new { name, arguments = a }).ToJsonString();
        var lines = string.Join('\n', """{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code"}}}""", """{"jsonrpc":"2.0","method":"notifications/initialized"}""", "not json",
            """{"jsonrpc":"2.0","id":"list","method":"tools/list"}""", """{"jsonrpc":"2.0","id":9,"method":"resources/list"}""", call(1, "queue_task", new { task = "test the shop", where = "web" }), call(2, "task_status", new { id = 7 }), call(3, "open", new { address = "https://a.example/" }),
            call(4, "act", new { actions = new[] { new { @do = "click", id = 1 } } }), call(5, "look", new { }), call(6, "get_user", new { text = "sign in", kind = "do" }), call(7, "fly", new { })) + "\n";
        StringWriter o = new();
        await new Mcp(Of(null), new StringReader(lines), o).Run();
        var all = o.ToString().Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => (JsonObject)JsonNode.Parse(l)!).ToDictionary(m => m["id"]!.ToString());
        Expect(!o.ToString().Contains('\r') && all.Count == 10, o.ToString().Cut(400));
        string text(string id) => (string)all[id]["result"]!["content"]!.AsArray()[^1]!["text"]!;
        bool isError(string id) => all[id]["result"]!["isError"] != null;
        Expect((string?)all["0"]["result"]!["serverInfo"]!["name"] == "understudy" && calls.Where(c => c.Command != "ping").All(c => c.Who == "Claude"), "it goes by the name the agent gives");
        var names = all["list"]["result"]!["tools"]!.AsArray().Select(t => (string)t!["name"]!).ToList();
        Expect(names.SequenceEqual(["queue_task", "task_status", "finish_task", "stop_task", "open", "act", "look", "ask_user", "get_user", "close", "use_screen", "screen_status", "release_screen"]), string.Join(',', names));
        Expect((int)all["9"]["error"]!["code"]! == -32601);
        Expect(text("1").Contains("In line with id 7") && text("1").Contains("\"C:\\Program Files\\Understudy\\understudy.exe\" wait 7"), text("1"));
        Expect(text("2").Contains("It is your turn") && text("3") == "Page \"Pens\"" && isError("4") && text("4").Contains("The user stopped this") && isError("7"), text("2"));
        Expect((string?)all["5"]["result"]!["content"]![0]!["data"] == "AAAA" && text("6").Contains("Check it before you go on"));
        // Everything of one connection belongs together, and it is closed when the agent is gone.
        Expect(calls.Where(c => c.Command != "ping").Select(c => (string?)c.Args["session"]).Distinct().Count() == 1 && calls[^1] is { Command: "close" } last && last.Args.Flag("gone") == true, $"{calls[^1].Command}");
    }
    /// <summary>The same names and parameters as on the Mac. One more or less there has to come here too.</summary>
    [Fact] public void TheToolsAreTheOnesOfTheMac()
    {
        var mac = System.IO.Path.GetFullPath(System.IO.Path.Combine(AppContext.BaseDirectory, "../../../../../mac/app/Sources/Understudy/MCP.swift"));
        if (!File.Exists(mac)) return;
        var names = Rx.Make(@"\n\s*\(""([a-z_]+)"", ").Matches(File.ReadAllText(mac)).Select(m => m.Groups[1].Value).ToHashSet();
        var ours = Mcp.Tools.Select(t => (string)t!["name"]!).ToHashSet();
        Expect(names.Count > 5 && ours.IsSubsetOf(names), $"{string.Join(',', ours.Except(names))} | {string.Join(',', names)}");
    }

    /// <summary>The real pipe, which .NET has on every system.</summary>
    [Fact] public void ThePipe() => Loop.Run(async () =>
    {
        using var stop = new CancellationTokenSource();
        Expect(await Wire.Call("ping", [], "x") == null, "nobody is there");
        var thread = Environment.CurrentManagedThreadId;
        Wire.Serve(async (command, a, who) =>
        {
            Expect(Environment.CurrentManagedThreadId == thread, "on the thread that serves");
            await Task.Delay(command == "slow" ? 300 : 1);
            return command switch { "echo" => O("text", (string?)a["text"] ?? "", "who", who), "fails" => throw new Failure("not that"), "stops" => throw new OperationCanceledException(), "breaks" => throw new InvalidOperationException("secret"), _ => O("ok", true) };
        }, stop.Token);
        var text = string.Concat(Enumerable.Repeat("Grüße, 你好 \n\"x\" ", 20_000));
        var r = await Wire.Call("echo", O("text", text), "Codex");
        Expect((string?)r!["text"] == text && (string?)r["who"] == "Codex");
        async Task<string> problem(string c) { try { await Wire.Call(c, [], "x"); return ""; } catch (Failure e) { return e.Message; } }
        Expect(await problem("fails") == "not that" && (await problem("stops")).Contains("stopped this") && await problem("breaks") is var b && b.Contains("went wrong") && !b.Contains("secret"));
        // Many at once, also while some are slow.
        var all = await Task.WhenAll(Enumerable.Range(0, 24).Select(i => Task.Run(() => Wire.Call(i % 3 == 0 ? "slow" : "echo", O("text", $"{i}"), "x"))));
        Expect(all.Select((x, i) => i % 3 == 0 ? (bool)x!["ok"]! : (string?)x!["text"] == $"{i}").All(x => x));
        // One that says nonsense, or nothing, holds up nobody.
        foreach (var s in new[] { "nonsense\n", "[1]\n", "{}\n", "half" })
        {
            await using var pipe = new NamedPipeClientStream(".", Wire.Name, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.ConnectAsync(2000);
            await pipe.WriteAsync(Encoding.UTF8.GetBytes(s));
        }
        Expect(await Wire.Call("ping", [], "x") != null);
        // Somebody who isn't let in gets no answer.
        Wire.IsOurs = _ => false;
        Expect((await problem("ping")).Contains("closed the connection"));
        Wire.IsOurs = _ => true;
        // A second copy doesn't start beside one that answers. When nobody does, it waits until the one before has let go.
        Directory.CreateDirectory(Home.Folder);
        var held = new FileStream(Home.Path("lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        Expect(!await Wire.TakesOver() && !await Wire.TakesOver(0));
        stop.Cancel();
        await Task.Delay(300);
        Expect(!await Wire.TakesOver(0.2));
        var next = Wire.TakesOver();
        await Task.Delay(500);
        Expect(!next.IsCompleted);
        held.Dispose();
        Expect(await next);
    });
    [Fact] public void WhoAsks()
    {
        foreach (var (s, name) in new[] { (@"C:\Users\Émile\.local\bin\claude.exe", "Claude"), (@"""C:\Program Files\nodejs\node.exe"" C:\x\@openai\codex\bin\codex.js", "Codex"), (@"C:\x\Cursor.exe", "Cursor"), (@"C:\bin\agy.exe", "Antigravity"), (@"C:\Windows\explorer.exe", null), (@"C:\x\legacy.exe", null) })
            Expect(Caller.Agent(s) == name, $"{s} {Caller.Agent(s)}");
    }
}
