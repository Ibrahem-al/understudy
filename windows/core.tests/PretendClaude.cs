using System.Net;
using System.Net.Http;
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
