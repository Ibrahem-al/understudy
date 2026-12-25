using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace Understudy.Tests;

/// <summary>What Claude sends, and what becomes of a task when that goes wrong on the way.</summary>
public class ClaudeTests : Checks
{
    private static readonly string start = PretendClaude.Start, end = PretendClaude.End, good = PretendClaude.Good;
    private static PretendClaude.Says says(int code, string text, string? after = null) => new(code, text, after);
    private static PretendClaude.Fails fails(HttpRequestError why = HttpRequestError.ConnectionError) => new(why);
    private int asked;
    private async Task<(Reply Reply, string Waits, double Spent)> Ask(double pace, params PretendClaude.Answer[] a)
    {
        var p = new PretendClaude(a);
        var c = p.Client(100, pace);
        List<string> waits = [];
        try { var r = await c.Send(Model.Haiku, "s", null, [], default, w => waits.Add(w?.ToString() ?? "on")); return (r, string.Join(' ', waits), c.Purse.Spent); }
        finally { asked = p.Asked; }
    }
    private async Task<string> Problem(double pace, params PretendClaude.Answer[] a) { try { await Ask(pace, a); return ""; } catch (Exception e) { return e.ToString(); } }
    private static string? Target(Reply r) => r.Blocks[0].Object("input").Text("target");
    private static bool Near(double a, double b) => Math.Abs(a - b) < 1e-9;

    [Fact] public async Task AGoodAnswer()
    {
        var (r, waits, spent) = await Ask(200, says(200, good));
        Expect(r.Stop == "tool_use" && Target(r) == "example.com" && waits == "" && r.Held == 0);
        Expect(Near(spent, 0.6) && Near(r.Dollars, 0.6) && asked == 1, $"{spent}");
    }
    /// <summary>Asked before a key is saved, and when the user wants to know.</summary>
    [Fact] public async Task WhetherTheKeyWorks()
    {
        static Task<bool> works(PretendClaude.Answer a) => new PretendClaude(a).Client(0, 1).IsAccepted();
        Expect(await works(says(200, "{}")) && !await works(says(401, "{}")) && !await works(says(403, "{}")));
        // Neither yes nor no.
        foreach (var a in new PretendClaude.Answer[] { fails(), says(529, "busy") }) { var isSaid = true; try { await works(a); } catch (Exception e) when (e is Failure or HttpRequestException) { isSaid = false; } Expect(!isSaid); }
        var good = "sk-" + "ant-" + new string('x', 24);
        Expect(Claude.Cleaned($"  {good}\r\n") == good);
        foreach (var bad in new[] { "", good[..15], good + " x", "x" + good, good + "\n" + good, good + "ä" }) Expect(Claude.Cleaned(bad) == null, bad);
    }
    [Fact] public async Task WithoutInternetItWaits()
    {
        // One that is over at once is nothing to talk about.
        Expect((await Ask(200, fails(), says(200, good))).Waits == "");
        var (r, waits, _) = await Ask(200, fails(HttpRequestError.NameResolutionError), fails(), fails(), says(200, good));
        Expect(r.Stop == "tool_use" && waits == "Offline on" && r.Held > 0 && asked == 4, waits);
        Expect(await Problem(6000, fails()) == "there has been no internet for 15 minutes");
        // It breaks off in the middle. What was said until then costs something too.
        var half = await Ask(200, new PretendClaude.Breaks(start + PretendClaude.Tool("{\"tar")), says(200, good));
        Expect(half.Reply.Blocks.Count == 1 && Near(half.Spent, 0.7), $"{half.Spent}");
    }
    [Fact] public async Task ABusyServerIsAskedAgain()
    {
        var over = """data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}""" + "\n\n";
        var (r, waits, _) = await Ask(200, says(529, "{}"), says(200, start + over), says(429, "{}", "2"), says(200, good));
        Expect(r.Stop == "tool_use" && waits == "Busy on", waits);
        Expect(await Problem(3000, says(503, "")) == "Claude has been too busy for some minutes");
    }
    [Fact] public async Task ABrokenAnswerIsAskedForAgain()
    {
        foreach (var bad in new[] { start + "data: {\"type\":\"conte\n\n", start + PretendClaude.Tool("{\"target\":"), start + PretendClaude.Tool("{\"target\":") + end, "" })
        {
            var (r, waits, _) = await Ask(200, says(200, bad), says(200, good));
            Expect(Target(r) == "example.com" && r.Blocks.Count == 1 && waits == "" && asked == 2, bad);
        }
        Expect(await Problem(200, says(200, start)) == "Claude’s answers keep breaking off" && asked == 4);
    }
    /// <summary>The user reads it, so nothing of what a server wrote is in it, and nothing is asked twice.</summary>
    [Fact] public async Task ANoIsSaidInPlainWords()
    {
        foreach (var (code, text, say) in new[] { (400, """{"error":{"message":"messages.3: bad"}}""", "something went wrong at Claude (error 400)"), (400, "Your credit balance is too low", "the Claude credit is used up"), (429, "Your credit balance is too low", "the Claude credit is used up"),
                                                  (401, "x", "Claude did not accept the key"), (400, "prompt is too long: 210000 tokens", "it has become too long for Claude. Give me the rest as a new task") })
            Expect(await Problem(200, says(code, text)) == say && asked == 1, say);
        var inside = await Problem(200, says(200, start + """data: {"type":"error","error":{"type":"invalid_request_error","message":"no {x}"}}""" + "\n\n"));
        Expect(inside == "something went wrong at Claude" && asked == 1, inside);
        Expect(await Problem(200, fails(HttpRequestError.SecureConnectionError)) == "Claude can’t be reached over this network");
    }
    [Fact] public async Task StopEndsTheWaitingAtOnce()
    {
        using var stop = new CancellationTokenSource();
        var t = new PretendClaude(fails()).Client(1, 1).Send(Model.Haiku, "s", null, [], stop.Token);
        await Task.Delay(800);
        var clock = System.Diagnostics.Stopwatch.StartNew();
        stop.Cancel();
        Expect(await Throws<OperationCanceledException>(async () => await t));
        Expect(clock.Elapsed.TotalSeconds < 0.3);
    }
    /// <summary>The key goes to nobody but Anthropic, and a test never gets it.</summary>
    [Fact] public async Task TheKeyGoesNowhereElse()
    {
        var p = new PretendClaude(says(200, good));
        await p.Client().Send(Model.Sonnet, "s", null, []);
        var r = p.Requests.Single();
        Expect(r.RequestUri!.AbsoluteUri == "https://api.anthropic.com/v1/messages" && r.Headers.GetValues("x-api-key").Single() == "a-key" && !p.Sent.Single().Contains("a-key"));
        var q = new PretendClaude(says(302, "", null), says(200, good));
        Expect(await Say(() => q.Client().Send(Model.Sonnet, "s", null, [])) == "something went wrong at Claude (error 302)" && q.Asked == 1);
        var t = new PretendClaude(says(200, good));
        await new Claude("a-key", new Purse(1000), t, new Uri("http://127.0.0.1:9/")).Send(Model.Haiku, "s", null, []);
        Expect(t.Requests.Single().Headers.GetValues("x-api-key").Single() == "a-test" && t.Requests.Single().RequestUri!.Host == "127.0.0.1");
        foreach (var bad in new[] { null, "", "  ", "two words", "kéy" }) Expect(Try(() => new Claude(bad, new Purse(1))) is Failure, $"{bad}");
    }
    private static async Task<string> Say(Func<Task> f) { try { await f(); return ""; } catch (Exception e) { return e.ToString(); } }
    private static Exception? Try(Action f) { try { f(); return null; } catch (Exception e) { return e; } }

    [Fact] public void SpendingStopsAtTheLimits()
    {
        var file = Path.Combine(Path.GetTempPath(), $"understudy-purse-{Guid.NewGuid():N}.json");
        try
        {
            var p = new Purse(file, 5, 1);
            p.Add(0.6);
            p.Check();
            p.Add(0.5);
            Expect(Try(p.Check) is Failure { Message: "you’ve set it to spend at most $1 a day, and that’s used up. You can change that in Settings, under “What it costs”" });
            var again = new Purse(file, 5, 1); // after a restart
            Expect(Near(again.ThisMonth, 1.1) && Near(again.SpentToday, 1.1) && Try(again.Check) is Failure);
            Expect(Try(new Purse(file, 1, 5).Check) is Failure { Message: var why } && why.Contains("at most $1 a month") && Try(new Purse(file, 5, 5).Check) == null);
            // Another limit counts at once, both ways.
            again.Limit(5, 2);
            Expect(Try(again.Check) == null);
            again.Limit(1, 2);
            Expect(Try(again.Check) is Failure && Purse.Dollars(10) == "$10" && Purse.Dollars(2.5) == "$2.50");
        }
        finally { File.Delete(file); }
    }
}
