using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace Understudy.Tests;

/// <summary>Answers in place of Claude, one after the other, and the last one again and again. Nothing leaves the PC.</summary>
public sealed class PretendClaude(params PretendClaude.Answer[] answers) : HttpMessageHandler
{
    public record Answer;
    public sealed record Fails(HttpRequestError Why = HttpRequestError.ConnectionError) : Answer;
    public sealed record Says(int Code, string Text, string? After = null) : Answer;
    /// <summary>What has come until then is read, and then the connection is gone.</summary>
    public sealed record Breaks(string Text) : Answer;
    private readonly Queue<Answer> left = new(answers);
    public int Asked { get; private set; }
    /// <summary>Seconds until it answers.</summary>
    public double Takes { get; init; }
    public List<string> Sent { get; } = [];
    public List<HttpRequestMessage> Requests { get; } = [];

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken stop)
    {
        Asked++;
        Requests.Add(r);
        if (r.Content != null) Sent.Add(await r.Content.ReadAsStringAsync(stop));
        if (Takes > 0) await Task.Delay(TimeSpan.FromSeconds(Takes), stop);
        switch (left.Count > 1 ? left.Dequeue() : left.Peek())
        {
            case Fails f: throw new HttpRequestException(f.Why, "no connection");
            case Says s:
                var m = new HttpResponseMessage((HttpStatusCode)s.Code) { Content = new StringContent(s.Text) };
                if (s.After != null) m.Headers.TryAddWithoutValidation("retry-after", s.After);
                return m;
            case Breaks b: return new(HttpStatusCode.OK) { Content = new StreamContent(new Broken(Encoding.UTF8.GetBytes(b.Text))) };
            default: throw new InvalidOperationException();
        }
    }
    private sealed class Broken(byte[] some) : MemoryStream(some)
    {
        public override ValueTask<int> ReadAsync(Memory<byte> to, CancellationToken stop = default) => Position < Length ? base.ReadAsync(to, stop) : throw new IOException("the connection was lost");
    }

    public static string Line(JsonObject o) => "data: " + o.ToJsonString() + "\n\n";
    public const string Start = """data: {"type":"message_start","message":{"usage":{"input_tokens":1000000,"output_tokens":0}}}""" + "\n\n";
    public const string End = """data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":1000000}}""" + "\n\n" + """data: {"type":"message_stop"}""" + "\n\n";
    public static string Tool(string input, string name = "open", int index = 0) =>
        Line(new() { ["type"] = "content_block_start", ["index"] = index, ["content_block"] = new JsonObject { ["type"] = "tool_use", ["id"] = "t" + index, ["name"] = name, ["input"] = new JsonObject() } })
        + Line(new() { ["type"] = "content_block_delta", ["index"] = index, ["delta"] = new JsonObject { ["type"] = "input_json_delta", ["partial_json"] = input } });
    public static readonly string Good = Start + Tool("""{"target":"example.com"}""") + End;
    /// <summary>One answer that calls these tools.</summary>
    public static Says Call(params (string Name, string Input)[] tools) => new(200, Start + string.Concat(tools.Select((t, i) => Tool(t.Input, t.Name, i))) + End);
    public Claude Client(double limit = 1000, double pace = 200) => new("a-key", new Purse(limit), this, pace: pace);
}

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
            Expect(Try(p.Check) is Failure { Message: "today's spending limit of $1 is reached" });
            var again = new Purse(file, 5, 1); // after a restart
            Expect(Near(again.ThisMonth, 1.1) && Try(again.Check) is Failure);
            Expect(Try(new Purse(file, 1, 5).Check) is Failure { Message: "this month's spending limit of $1 is reached" } && Try(new Purse(file, 5, 5).Check) == null);
        }
        finally { File.Delete(file); }
    }
}
