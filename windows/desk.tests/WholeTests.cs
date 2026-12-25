using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;
using Understudy.Windows;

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
        using var agent = Process.Start(Command("mcp"))!;
        try
        {
            var n = 0;
            async Task<JsonObject> ask(string method, JsonObject p)
            {
                await agent.StandardInput.WriteAsync(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = ++n, ["method"] = method, ["params"] = p }.ToJsonString() + "\n");
                await agent.StandardInput.FlushAsync();
                while (await agent.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(90)) is { } l) if (JsonNode.Parse(l) is JsonObject o && o["id"]?.GetValue<int>() == n) return o;
                throw new Failure("the server has ended: " + await agent.StandardError.ReadToEndAsync());
            }
            async Task<string> use(string tool, JsonObject a) => (await ask("tools/call", new() { ["name"] = tool, ["arguments"] = a }))["result"]!["content"]!.AsArray().Select(c => c!["text"]?.GetValue<string>() ?? $"<{c["type"]}>").Aggregate((x, y) => x + "\n" + y);
            var hello = await ask("initialize", new() { ["protocolVersion"] = "2025-06-18", ["capabilities"] = new JsonObject(), ["clientInfo"] = new JsonObject { ["name"] = "claude-code", ["version"] = "1" } });
            Expect(hello["result"]!["serverInfo"]!["name"]!.GetValue<string>() == "understudy", hello.ToJsonString());
            var tools = (await ask("tools/list", []))["result"]!["tools"]!.AsArray().Select(t => t!["name"]!.GetValue<string>()).ToList();
            Expect(tools.Contains("queue_task") && tools.Contains("use_screen") && tools.Contains("act"), string.Join(' ', tools));
            var text = await use("queue_task", new() { ["task"] = "try the practice page", ["where"] = "web" });
            Expect(text.Contains("your turn"), text);
            text = await use("open", new() { ["address"] = "https://practice.example/page.html" });
            Expect(text.Contains("Practice page") && text.Contains("Press me"), text);
            var id = int.Parse(Rx.Make(@"\[(\d+) button ""Press me").Match(text).Groups[1].Value);
            text = await use("act", new() { ["actions"] = new JsonArray(new JsonObject { ["do"] = "click", ["id"] = id }) });
            Expect(text.Contains("1: pressed"), text);
            Expect((await use("look", [])).Contains("<image>"));
            await Shot("whole-agent.png");
            // Its hidden page is nowhere on the screen, and it never gets the user's screen without a yes.
            text = await use("open", new() { ["address"] = "Notepad" });
            Expect(!text.Contains("[1 "), text);
            Expect((await use("finish_task", new() { ["result"] = "it works", ["success"] = true })).Contains("off the list"));
            agent.StandardInput.Close();
            Expect(await Task.WhenAny(agent.WaitForExitAsync(), Task.Delay(10000)) is var _ && agent.HasExited, "it doesn't end with its agent");
        }
        finally { if (!agent.HasExited) agent.Kill(); await End(app); }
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
