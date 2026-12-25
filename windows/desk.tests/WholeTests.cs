using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows.Automation;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;
using Understudy.Windows;
using Windows.Win32;

namespace Understudy.Tests;

/// <summary>Stands in for Claude's server, on this machine only.</summary>
internal sealed class Stand : IAsyncDisposable
{
    private readonly WebApplication app;
    private readonly HttpClient to;
    public PretendClaude Claude { get; }
    public string Address { get; private set; } = "";
    private Stand(PretendClaude claude, WebApplication app) => (Claude, this.app, to) = (claude, app, new HttpClient(claude));
    public static async Task<Stand> Open(params PretendClaude.Answer[] answers)
    {
        var b = WebApplication.CreateSlimBuilder();
        b.Logging.ClearProviders();
        b.WebHost.UseKestrelCore().ConfigureKestrel(k => k.Listen(IPAddress.Loopback, 0));
        var s = new Stand(new PretendClaude(answers), b.Build());
        s.app.Run(async c =>
        {
            if (c.Request.Path != "/v1/messages") { c.Response.StatusCode = 404; return; }
            using var body = new MemoryStream();
            await c.Request.Body.CopyToAsync(body);
            using var r = await s.to.PostAsync("http://nobody.example/", new ByteArrayContent(body.ToArray()));
            c.Response.StatusCode = (int)r.StatusCode;
            await c.Response.Body.WriteAsync(await r.Content.ReadAsByteArrayAsync());
        });
        await s.app.StartAsync();
        s.Address = s.app.Urls.First();
        return s;
    }
    public async ValueTask DisposeAsync() { await app.DisposeAsync(); to.Dispose(); }
}

/// <summary>An agent that has started the tools for agents, as Claude Code does.</summary>
internal sealed class Connected(Process server) : IDisposable
{
    private int n;
    public Process Server => server;
    public async Task<JsonObject> Ask(string method, JsonObject p)
    {
        await server.StandardInput.WriteAsync(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = ++n, ["method"] = method, ["params"] = p }.ToJsonString() + "\n");
        await server.StandardInput.FlushAsync();
        while (await server.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(90)) is { } l) if (JsonNode.Parse(l) is JsonObject o && o["id"]?.GetValue<int>() == n) return o;
        throw new Failure("the server has ended: " + await server.StandardError.ReadToEndAsync());
    }
    public Task<JsonObject> Hello() => Ask("initialize", new() { ["protocolVersion"] = "2025-06-18", ["capabilities"] = new JsonObject(), ["clientInfo"] = new JsonObject { ["name"] = "claude-code", ["version"] = "1" } });
    public async Task<string> Use(string tool, JsonObject a) => (await Ask("tools/call", new() { ["name"] = tool, ["arguments"] = a }))["result"]!["content"]!.AsArray().Select(c => c!["text"]?.GetValue<string>() ?? $"<{c["type"]}>").Aggregate((x, y) => x + "\n" + y);
    public void Dispose() { if (!server.HasExited) server.Kill(); server.Dispose(); }
}

/// <summary>The programs themselves, as they are installed: the app, the command and the tools for agents.</summary>
public class WholeTests : Real
{
    private static readonly string folder = AppContext.BaseDirectory, home = Environment.GetEnvironmentVariable("UNDERSTUDY_HOME")!;
    private static ProcessStartInfo Command(params string[] args) => new(Path.Combine(folder, "understudy.exe"), args) { RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, StandardInputEncoding = new UTF8Encoding(false), CreateNoWindow = true };
    private static async Task<(int Code, string Text)> Run(params string[] args)
    {
        using var p = Process.Start(Command(args))!;
        p.StandardInput.Close();
        var (a, b) = (p.StandardOutput.ReadToEndAsync(), p.StandardError.ReadToEndAsync());
        await p.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(60));
        return (p.ExitCode, (await a + await b).Trim());
    }
    /// <summary>A copy of the app with nothing in it yet.</summary>
    private static async Task<Process> App(Stand? claude = null, bool hasHand = false, bool isSeen = false)
    {
        if (Directory.Exists(home)) foreach (var f in new[] { "tasks.json", "settings.json", "spending.json" }) File.Delete(Path.Combine(home, f));
        var i = new ProcessStartInfo(Path.Combine(folder, "UnderstudyApp.exe"), isSeen ? ["--window"] : []) { UseShellExecute = false };
        if (claude != null) i.Environment["UNDERSTUDY_TEST_API"] = claude.Address;
        if (hasHand) i.Environment["UNDERSTUDY_TEST_HAND"] = "1";
        var p = Process.Start(i)!;
        // The one before may still be on its way out.
        return await Until(async () => { try { return await Wire.Call("ping", [], "test") != null; } catch (Failure) { return false; } }, 30) ? p : throw new Failure($"the app doesn't answer. {(p.HasExited ? $"It has ended with {p.ExitCode}" : "")}");
    }
    private static async Task End(Process p)
    {
        if (!p.HasExited) p.Kill();
        await p.WaitForExitAsync();
        p.Dispose();
        if (Path.Combine(home, "log.txt") is var log && File.Exists(log)) { var s = File.ReadAllText(log); File.Delete(log); throw new Failure("the app has written about trouble:\n" + s); }
    }
    private static async Task Shot(string name) { await Task.Delay(500); Shots.Screen(name, new(0, 0, PresentationWidth, PresentationHeight)); }
    private static double PresentationWidth => System.Windows.SystemParameters.PrimaryScreenWidth;
    private static double PresentationHeight => System.Windows.SystemParameters.PrimaryScreenHeight;

    [Fact] public void TheCommand() => Go(async () =>
    {
        Door.Install();
        var (code, text) = await Run("ping");
        Expect(code != 0, text);
        // The setup may go on when nothing runs, and not when something is there that doesn't answer.
        Expect(await Run("idle") is (0, _));
        using (var stop = new CancellationTokenSource())
        {
            Wire.Serve((_, _, _) => Task.FromResult(new System.Text.Json.Nodes.JsonObject()), stop.Token);
            (code, text) = await Run("idle");
            Expect(code == 2 && text.Contains("something else"), $"{code} {text}");
            stop.Cancel();
        }
        await Task.Delay(300);
        (code, text) = await Run("help");
        Expect(code == 0 && text.Contains("queue \"WHAT\""), text);
        // It starts the app by itself when an agent needs it.
        var app = Path.GetFileNameWithoutExtension(Door.App);
        try
        {
            (code, text) = await Run("queue", "look at the weather, Grüße", "--where", "web", "--from", "Claude");
            Expect(code == 0, $"{code} {text}");
            Expect(await Wire.Call("ping", [], "test") is { } r && r["busy"]!.GetValue<int>() >= 1);
            (code, text) = await Run("status");
            Expect(code == 0 && text.Contains("look at the weather, Grüße"), text);
            Expect((await Run("idle")).Code == 1);
            // A second one doesn't start, and says so by ending at once.
            using var second = Process.Start(new ProcessStartInfo(Door.App) { UseShellExecute = false })!;
            Expect(await Task.WhenAny(second.WaitForExitAsync(), Task.Delay(15000)) is var _ && second.HasExited, "two of them run");
            (code, text) = await Run("finish", "sunny");
            Expect(code == 0, text);
            (code, text) = await Run("idle");
            Expect(code == 0, text);
            // Asked to by the setup, it ends as with its own menu.
            using var running = Process.GetProcessesByName(app).Single();
            Expect((await Run("quit")).Code == 0 && await Until(() => Task.FromResult(running.HasExited)) && (await Run("ping")).Code == 1);
            Expect((await Run("quit")).Code == 0);
        }
        finally { foreach (var p in Process.GetProcessesByName(app)) await End(p); }
    });
    [WebFact] public void AnAgent() => Go(async () =>
    {
        Door.Install();
        await Site.Run();
        var app = await App();
        using var agent = new Connected(Process.Start(Command("mcp"))!);
        try
        {
            var hello = await agent.Hello();
            Expect(hello["result"]!["serverInfo"]!["name"]!.GetValue<string>() == "understudy", hello.ToJsonString());
            var tools = (await agent.Ask("tools/list", []))["result"]!["tools"]!.AsArray().Select(t => t!["name"]!.GetValue<string>()).ToList();
            Expect(tools.Contains("queue_task") && tools.Contains("use_screen") && tools.Contains("act"), string.Join(' ', tools));
            var text = await agent.Use("queue_task", new() { ["task"] = "try the practice page", ["where"] = "web" });
            Expect(text.Contains("your turn"), text);
            text = await agent.Use("open", new() { ["address"] = "https://practice.example/page.html" });
            Expect(text.Contains("Practice page") && text.Contains("Press me"), text);
            var id = int.Parse(Rx.Make(@"\[(\d+) button ""Press me").Match(text).Groups[1].Value);
            text = await agent.Use("act", new() { ["actions"] = new JsonArray(new JsonObject { ["do"] = "click", ["id"] = id }) });
            Expect(text.Contains("1: pressed"), text);
            Expect((await agent.Use("look", [])).Contains("<image>"));
            await Shot("whole-agent.png");
            // Its hidden page is nowhere on the screen, and it never gets the user's screen without a yes.
            text = await agent.Use("open", new() { ["address"] = "Notepad" });
            Expect(!text.Contains("[1 "), text);
            Expect((await agent.Use("finish_task", new() { ["result"] = "it works", ["success"] = true })).Contains("off the list"));
            agent.Server.StandardInput.Close();
            Expect(await Task.WhenAny(agent.Server.WaitForExitAsync(), Task.Delay(10000)) is var _ && agent.Server.HasExited, "it doesn't end with its agent");
        }
        finally { await End(app); }
    });
    /// <summary>Where something with this name shows in the windows of the app.</summary>
    private static Task<Box?> Place(Process app, string name) => Task.Run(() =>
    {
        foreach (var h in Win.All().Where(h => Win.Pid(h) == app.Id))
            try { if (AutomationElement.FromHandle((nint)h).FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.NameProperty, name)) is { } e && e.Current.BoundingRectangle is { IsEmpty: false } r) return new Box(r.X, r.Y, r.Width, r.Height); }
            catch (ElementNotAvailableException) { }
        return (Box?)null;
    });
    /// <summary>Presses it as the user would. Only a test copy takes that from a program.</summary>
    private async Task Press(Process app, string name)
    {
        Expect(await Until(async () => await Place(app, name) != null, 15), $"there is no {name}");
        await Task.Delay(1500); // it doesn't take a press at once, or one could hit it by accident
        if (await Place(app, name) is { } b) Send.Click(b.MidX, b.MidY, 1, false);
    }
    /// <summary>An agent gets the user's screen after their yes, uses an app there, and it is over as soon as they take it back.</summary>
    [Fact] public void AnAgentOnTheUsersScreen() => Go(async () =>
    {
        Door.Install();
        var app = await App(hasHand: true);
        using var agent = new Connected(Process.Start(Command("mcp"))!);
        try
        {
            await agent.Hello();
            var asked = agent.Use("use_screen", new() { ["reason"] = "try the practice app", ["minutes"] = 3 });
            Expect(await Until(async () => await Place(app, "Allow") != null, 15));
            await Shot("whole-asks.png");
            Expect(!asked.IsCompleted);
            await Press(app, "Allow");
            var text = await asked;
            Expect(text.Contains("The screen is yours"), text);
            var turn = int.Parse(Rx.Make(@"\(id (\d+)\)").Match(text).Groups[1].Value);
            text = await agent.Use("open", new() { ["address"] = Practice.Exe });
            Expect(text.Contains("button \"Press me"), text);
            var id = int.Parse(Rx.Make(@"\[(\d+) button ""Press me").Match(text).Groups[1].Value);
            text = await agent.Use("act", new() { ["actions"] = new JsonArray(new JsonObject { ["do"] = "click", ["id"] = id }) });
            Expect(text.Contains(": pressed"), text);
            await Shot("whole-turn.png");
            // The menu of the sign beside the clock. Its own message, because where the sign lies is up to Windows.
            PInvoke.PostMessage(PInvoke.FindWindowEx(default, default, null, Setup.Ears), 0x8001, 0, (nint)PInvoke.WM_CONTEXTMENU);
            Expect(await Until(async () => await Place(app, "Take my screen back") != null, 5), "the menu");
            await Shot("whole-menu.png");
            await Send.Press("escape", 0, () => { });
            await Task.Delay(300);
            text = await agent.Use("screen_status", new() { ["id"] = turn });
            Expect(text.Contains("The screen is yours"), text);
            await Send.Press("ctrl+alt+escape", 0, () => { });
            await Task.Delay(500);
            text = await agent.Use("screen_status", new() { ["id"] = turn });
            Expect(text.Contains("The turn has ended"), text);
            text = await agent.Use("act", new() { ["actions"] = new JsonArray(new JsonObject { ["do"] = "click", ["id"] = id }) });
            Expect(!text.Contains(": pressed"), text);
        }
        finally { await End(app); foreach (var p in Process.GetProcessesByName("Practice")) p.Kill(); }
    });
    /// <summary>From the shortcut to the page in front of the user, with a stand-in for Claude.</summary>
    [WebFact] public void ATaskOfTheUsersOwn() => Go(async () =>
    {
        Door.Install();
        await Site.Run();
        await using var claude = await Stand.Open(PretendClaude.Call(("open", """{"target":"https://practice.example/page.html"}""")), PretendClaude.Call(("done", """{"success":true,"answer":"The practice page is open, and nobody has pressed anything there yet."}""")));
        var app = await App(claude, hasHand: true);
        try
        {
            await Send.Press("ctrl+alt+space", 0, () => { });
            Expect(await Until(() => Task.FromResult(Win.Title(Win.Front) == "New task")), $"the box isn't there but {Win.Title(Win.Front)}");
            await Send.Type("look on practice.example whether anybody has pressed something", _ => { });
            await Shot("whole-typed.png");
            await Send.Press("enter", 0, () => { });
            Expect(await Until(() => Task.FromResult(File.Exists(Path.Combine(home, "tasks.json")) && File.ReadAllText(Path.Combine(home, "tasks.json")).Contains("nobody has pressed anything")), 40), File.Exists(Path.Combine(home, "tasks.json")) ? File.ReadAllText(Path.Combine(home, "tasks.json")) : "no task");
            await Shot("whole-done.png");
            Expect(claude.Claude.Sent.Any(s => s.Contains("Press me")), string.Join('\n', claude.Claude.Sent.Select(s => s.Cut(200))));
            Expect(Win.Title(Win.Front).Contains("Practice page"), Win.Title(Win.Front));
        }
        finally { await End(app); foreach (var p in Process.GetProcessesByName("msedge").Concat(Process.GetProcessesByName("chrome"))) try { p.Kill(); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { } }
    });
    /// <summary>What a program types into the box starts nothing.</summary>
    [Fact] public void AProgramCanNotAsk() => Go(async () =>
    {
        Door.Install();
        var app = await App(isSeen: true);
        try
        {
            Expect(await Until(() => Task.FromResult(Win.Title(Win.Front) == "Understudy"), 10), Win.Title(Win.Front));
            await Shot("whole-window.png");
            await Send.Press("ctrl+alt+space", 0, () => { });
            Expect(await Until(() => Task.FromResult(Win.Title(Win.Front) == "New task")), $"the box isn't there but {Win.Title(Win.Front)}");
            await Send.Type("open youtube", _ => { });
            await Send.Press("enter", 0, () => { });
            await Task.Delay(1500);
            Expect(!File.Exists(Path.Combine(home, "tasks.json")) || !File.ReadAllText(Path.Combine(home, "tasks.json")).Contains("youtube"));
            await Shot("whole-refused.png");
        }
        finally { await End(app); }
    });
}
