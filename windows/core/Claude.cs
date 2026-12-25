using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

public enum Model { Haiku, Sonnet }
public static class Models
{
    public static string Id(this Model m) => m == Model.Haiku ? "claude-haiku-5-5" : "claude-sonnet-5-6";
    /// <summary>Dollars per million tokens: input, cache write, cache read, output (platform.claude.com pricing).</summary>
    public static (double In, double Write, double Read, double Out) Price(this Model m) => m == Model.Haiku ? (0.10, 0.125, 0.01, 0.50) : (2, 2.5, 0.10, 10);
}

public sealed class Reply
{
    public List<JsonObject> Blocks { get; } = [];
    public string Stop { get; set; } = "";
    public double First { get; set; }
    public double Total { get; set; }
    public double Dollars { get; set; }
    /// <summary>How long it had to wait before Claude could be asked at all.</summary>
    public double Held { get; set; }
    public int Input { get; set; }
    public int Cached { get; set; }
    public int Output { get; set; }
    public string Text => string.Concat(Blocks.Where(b => b.Text("type") == "text").Select(b => b.Text("text")));
}

public static class JsonParts
{
    public static readonly JsonSerializerOptions Plain = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    /// <summary>The text under a name, or null when there is none or it is something else.</summary>
    public static string? Text(this JsonObject? o, string name) => o?[name] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public static bool? Flag(this JsonObject? o, string name) => o?[name] is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
    public static int? Number(this JsonObject? o, string name) => o?[name] is JsonValue v ? v.TryGetValue<int>(out var i) ? i : v.TryGetValue<double>(out var d) && d == Math.Floor(d) && Math.Abs(d) < 1e9 ? (int)d : null : null;
    public static double? Real(this JsonObject? o, string name) => o?[name] is JsonValue v ? v.TryGetValue<double>(out var d) ? d : v.TryGetValue<int>(out var i) ? i : null : null;
    public static JsonObject? Object(this JsonObject? o, string name) => o?[name] as JsonObject;
    public static List<string> Texts(this JsonObject? o, string name) => o?[name] is JsonArray a ? [.. a.OfType<JsonValue>().Select(v => v.TryGetValue<string>(out var s) ? s : null).OfType<string>()] : [];
}

/// <summary>All spending goes through here, so the limits hold for everything together.</summary>
public sealed class Purse
{
    private double month, day;
    private readonly double total;
    private readonly string? file;
    private readonly Lock gate = new();
    private double spent;
    /// <summary>Dollars per month ("2026-01") and per day ("2026-01-05").</summary>
    private Dictionary<string, double> book = [];

    /// <summary>For a test: one limit for the whole run.</summary>
    public Purse(double limit) => (month, day, total) = (double.PositiveInfinity, double.PositiveInfinity, limit);
    public Purse(string file, double month, double day)
    {
        (this.month, this.day, total, this.file) = (month, day, double.PositiveInfinity, file);
        try { book = JsonSerializer.Deserialize<Dictionary<string, double>>(File.ReadAllText(file)) ?? []; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
    }
    internal static string Today(DateTime? now = null) => (now ?? DateTime.Now).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    public double Spent { get { lock (gate) return spent; } }
    public double ThisMonth { get { lock (gate) return book.GetValueOrDefault(Today()[..7]); } }
    public double SpentToday { get { lock (gate) return book.GetValueOrDefault(Today()); } }
    public static string Dollars(double d) => "$" + d.ToString(d == Math.Round(d) ? "0" : "0.00", CultureInfo.InvariantCulture);

    /// <summary>The user has changed their limits. They hold from the next step on.</summary>
    public void Limit(double month, double day) { lock (gate) (this.month, this.day) = (month, day); }
    public void Check()
    {
        lock (gate)
        {
            if (spent >= total) throw new Failure($"spending limit of ${total.ToString(CultureInfo.InvariantCulture)} reached");
            // Said to the user as it is.
            if (book.GetValueOrDefault(Today()[..7]) >= month) throw new Failure($"you’ve set it to spend at most {Dollars(month)} a month, and that’s used up. You can change that in Settings, under “What it costs”");
            if (book.GetValueOrDefault(Today()) >= day) throw new Failure($"you’ve set it to spend at most {Dollars(day)} a day, and that’s used up. You can change that in Settings, under “What it costs”");
        }
    }
    public void Add(double d)
    {
        lock (gate)
        {
            spent += d;
            if (file == null) return;
            var t = Today();
            foreach (var k in new[] { t, t[..7] }) book[k] = book.GetValueOrDefault(k) + d;
            book = book.Where(b => b.Key.Length == 7 || b.Key == t).ToDictionary();
            Home.Write(file, JsonSerializer.Serialize(book));
        }
    }
}

public sealed class Claude : IDisposable
{
    private static readonly Uri real = new("https://api.anthropic.com/");
    private readonly HttpClient http;
    private readonly string key;
    private readonly Uri at;
    private readonly double pace;
    public Purse Purse { get; }

    /// <param name="to">For tests only: takes the place of the network.</param>
    /// <param name="at">For tests only: another server. It never gets the user's key.</param>
    /// <param name="pace">For tests only: how much faster than usual it is asked again.</param>
    public Claude(string? key, Purse purse, HttpMessageHandler? to = null, Uri? at = null, double pace = 1)
    {
        (Purse, this.at, this.pace) = (purse, at ?? real, pace);
        this.key = at == null ? key?.Trim() ?? "" : "a-test";
        if (this.key == "") throw new Failure($"there is no Anthropic API key yet. Open {Home.Name}, then Settings, and paste one there");
        if (this.key.Any(c => c is <= ' ' or > '~')) throw new Failure($"the Anthropic API key has letters in it that no key has. Open {Home.Name}, then Settings, and paste it again");
        // No redirect is followed, so the key goes to nobody else.
        http = new HttpClient(to ?? new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, MaxConnectionsPerServer = 20, ConnectTimeout = TimeSpan.FromSeconds(20), PooledConnectionIdleTimeout = TimeSpan.FromMinutes(5) }) { Timeout = Timeout.InfiniteTimeSpan };
    }

    public void Dispose() => http.Dispose();

    /// <summary>Opens the connection ahead of time, so the first answer of a task comes sooner.</summary>
    public void Warm() => _ = Task.Run(async () =>
    {
        try { using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20)); using var _ = await http.SendAsync(new HttpRequestMessage(HttpMethod.Head, at), limit.Token); } catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { }
    });

    /// <summary>Whether Anthropic takes the key. Asks for the list of models, which costs nothing. Throws when that can't be found out now.</summary>
    public async Task<bool> IsAccepted()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var r = Asked(HttpMethod.Get, "v1/models?limit=1");
        using var answer = await http.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, limit.Token);
        return (int)answer.StatusCode switch { 200 => true, 401 or 403 => false, var code => throw new Failure($"Anthropic can’t say right now whether it takes the key ({code}). Try it again later") };
    }
    private HttpRequestMessage Asked(HttpMethod how, string what)
    {
        var r = new HttpRequestMessage(how, new Uri(at, what));
        r.Headers.TryAddWithoutValidation("x-api-key", key);
        r.Headers.TryAddWithoutValidation("anthropic-version", "2026-10-21");
        return r;
    }
    /// <summary>What was pasted, if it can be a key. It is never shown or written anywhere, also not when it is wrong.</summary>
    public static string? Cleaned(string pasted) => pasted.Trim() is var k && Rx.Is(k, @"\Ask-ant-[A-Za-z0-9_-]{20,300}\z") ? k : null;

    public static JsonObject Body(Model model, string system, JsonArray? tools, IEnumerable<JsonObject> messages)
    {
        JsonObject keep() => new() { ["type"] = "ephemeral" };
        var body = new JsonObject
        {
            ["model"] = model.Id(), ["max_tokens"] = 4000, ["stream"] = true, ["output_config"] = new JsonObject { ["effort"] = "low" },
            ["system"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = system, ["cache_control"] = keep() }), ["cache_control"] = keep(),
        };
        if (tools is { Count: > 0 }) body["tools"] = tools.DeepClone();
        body["messages"] = new JsonArray([.. messages.Select(m => m.DeepClone())]);
        return body;
    }

    /// <summary>Why nothing comes back for now. It passes by itself.</summary>
    public enum Wait { Offline, Busy }
    /// <param name="After">The seconds the server wants to be left alone.</param>
    private sealed class Passing(Wait? why, double? after = null) : Exception("this passes") { public Wait? Why => why; public double? After => after; }
    /// <summary>Claude has said no. The message is for the user, and <see cref="Said"/> for the steps of the task.</summary>
    public sealed class Refused(string why, string said) : Exception(why) { public string Said => said; public override string ToString() => Message; }
    /// <summary>It has waited long enough. The task can go on later.</summary>
    private static Refused Ended(string why) => new(why, why);

    /// <summary>Without internet it waits for 15 minutes, and for 4 when Claude is too busy. <paramref name="waits"/> hears what for, and null once it goes on.</summary>
    public async Task<Reply> Send(Model model, string system, JsonArray? tools, IReadOnlyList<JsonObject> messages, CancellationToken stop = default, Action<Wait?>? waits = null)
    {
        var body = Encoding.UTF8.GetBytes(Body(model, system, tools, messages).ToJsonString(JsonParts.Plain));
        double? since = null, began = null;
        Wait? last = null, told = null;
        for (int tries = 0, broken = 0; ;)
        {
            stop.ThrowIfCancellationRequested();
            Purse.Check();
            var start = Awake.Now;
            try
            {
                var reply = await Once(body, model, stop);
                reply.Held = began is { } b ? start - b : 0;
                if (told != null) waits?.Invoke(null);
                return reply;
            }
            catch (Passing p)
            {
                stop.ThrowIfCancellationRequested();
                // What it waits for now has a time of its own: the internet is back, and Claude is busy.
                if (p.Why != last || since == null) (last, since) = (p.Why, start);
                began ??= start;
                tries++;
                if (p.Why == null && ++broken > 3) throw Ended("Claude’s answers keep breaking off");
                if (p.Why != Wait.Offline && Awake.Now - since > 240 / pace) throw Ended("Claude has been too busy for some minutes");
                if (p.Why == Wait.Offline && Awake.Now - since > 900 / pace) throw Ended("there has been no internet for 15 minutes");
                if (Awake.Now - began > 1200 / pace) throw Ended("Claude couldn’t be reached for 20 minutes");
                // Most of it is over with the next try, and then nobody needs to hear of it.
                if (p.Why is { } w && told != w && tries > 1) { told = w; waits?.Invoke(w); }
                await Task.Delay(TimeSpan.FromSeconds(Math.Min(Math.Max(p.After ?? 0, Math.Min(Math.Pow(2, Math.Min(tries, 20) - 1) / 2, p.Why == Wait.Offline ? 4 : 10)), 60) / pace), stop);
            }
        }
    }
    private async Task<Reply> Once(byte[] body, Model model, CancellationToken stop)
    {
        using var quiet = CancellationTokenSource.CreateLinkedTokenSource(stop);
        void hold() => quiet.CancelAfter(TimeSpan.FromSeconds(60));
        try
        {
            hold();
            var clock = System.Diagnostics.Stopwatch.StartNew();
            using var r = Asked(HttpMethod.Post, "v1/messages");
            r.Content = new ByteArrayContent(body) { Headers = { ContentType = new("application/json") } };
            using var answer = await http.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, quiet.Token).ConfigureAwait(false);
            if (answer.StatusCode == HttpStatusCode.OK)
            {
                using var lines = new StreamReader(await answer.Content.ReadAsStreamAsync(quiet.Token).ConfigureAwait(false), Encoding.UTF8);
                return await Read(async () => { hold(); return await lines.ReadLineAsync(quiet.Token).ConfigureAwait(false); }, model, clock).ConfigureAwait(false);
            }
            var code = (int)answer.StatusCode;
            var text = await answer.Content.ReadAsStringAsync(quiet.Token).ConfigureAwait(false);
            if (code is 408 or 429 or 500 or 502 or 503 or 504 or 529 && !text.Contains("credit balance"))
                throw new Passing(Wait.Busy, answer.Headers.TryGetValues("retry-after", out var after) && double.TryParse(after.FirstOrDefault(), NumberStyles.Float, CultureInfo.InvariantCulture, out var s) ? s : null);
            throw new Refused(Explain(code, text), $"error {code}: {text.Cut(300)}");
        }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException)
        {
            stop.ThrowIfCancellationRequested();
            // No secure connection comes about: somebody is in between, or the clock of this PC is wrong. That doesn't pass, and there is no way around it.
            if (e is HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError or HttpRequestError.ProxyTunnelError or HttpRequestError.UserAuthenticationError }) throw new Refused("Claude can’t be reached over this network", e.Message);
            throw new Passing(Wait.Offline);
        }
    }

    /// <summary>In plain words. What exactly the server said is no help to the user.</summary>
    internal static string Explain(int code, string text) =>
        text.Contains("credit balance") ? "the Claude credit is used up"
        : code is 401 or 403 ? "Claude did not accept the key"
        : code == 413 || text.Contains("too long") ? "it has become too long for Claude. Give me the rest as a new task"
        : code == 0 ? "something went wrong at Claude" : $"something went wrong at Claude (error {code})";

    private async Task<Reply> Read(Func<Task<string?>> next, Model model, System.Diagnostics.Stopwatch clock)
    {
        var reply = new Reply();
        Dictionary<int, StringBuilder> json = [];
        Dictionary<string, int> usage = [];
        var isWhole = false;
        int n(string k) => usage.GetValueOrDefault(k);
        // What has been said so far costs something, also when the rest never comes.
        double cost() { var p = model.Price(); return (n("input_tokens") * p.In + n("cache_creation_input_tokens") * p.Write + n("cache_read_input_tokens") * p.Read + n("output_tokens") * p.Out) / 1e6; }
        void take(JsonObject? u) { foreach (var (k, _) in u ?? []) if (u.Number(k) is { } v) usage[k] = v; }
        async Task hear()
        {
            while (await next().ConfigureAwait(false) is { } line)
            {
                if (!line.StartsWith("data:", StringComparison.Ordinal)) continue;
                JsonObject? d;
                try { d = JsonNode.Parse(line[5..]) as JsonObject; } catch (JsonException) { d = null; }
                if (d.Text("type") is not { } type) throw new Passing(null);
                var i = d.Number("index") ?? 0;
                switch (type)
                {
                    case "message_start": take(d.Object("message").Object("usage")); break;
                    case "content_block_start":
                        if (reply.First == 0) reply.First = clock.Elapsed.TotalSeconds;
                        reply.Blocks.Add((d.Object("content_block")?.DeepClone() as JsonObject) ?? []);
                        break;
                    case "content_block_delta":
                        if (d.Object("delta") is not { } x || i < 0 || i >= reply.Blocks.Count) break;
                        var b = reply.Blocks[i];
                        void append(string k) => b[k] = (b.Text(k) ?? "") + (x.Text(k) ?? "");
                        switch (x.Text("type"))
                        {
                            case "text_delta": append("text"); break;
                            case "thinking_delta": append("thinking"); break;
                            case "signature_delta": append("signature"); break;
                            case "input_json_delta": (json.TryGetValue(i, out var part) ? part : json[i] = new()).Append(x.Text("partial_json")); break;
                        }
                        break;
                    case "message_delta": reply.Stop = d.Object("delta").Text("stop_reason") ?? reply.Stop; take(d.Object("usage")); break;
                    case "message_stop": isWhole = true; break;
                    case "error":
                        var e = d.Object("error");
                        if (e.Text("type") is "overloaded_error" or "rate_limit_error") throw new Passing(Wait.Busy);
                        if (e.Text("type") is null or "" or "api_error" or "timeout_error") throw new Passing(null);
                        throw new Refused(Explain(0, e.Text("message") ?? ""), line.Cut(300));
                }
            }
        }
        try { await hear().ConfigureAwait(false); } catch { Purse.Add(cost()); throw; }
        foreach (var (i, s) in json)
        {
            if (s.Length == 0) continue;
            JsonObject? input = null;
            try { input = JsonNode.Parse(s.ToString()) as JsonObject; } catch (JsonException) { }
            if (input != null) reply.Blocks[i]["input"] = input;
            else if (reply.Stop != "max_tokens") { isWhole = false; break; }
        }
        if (!isWhole) { Purse.Add(cost()); throw new Passing(null); }
        reply.Cached = n("cache_read_input_tokens");
        reply.Output = n("output_tokens");
        reply.Input = n("input_tokens") + n("cache_creation_input_tokens") + reply.Cached;
        reply.Dollars = cost();
        reply.Total = clock.Elapsed.TotalSeconds;
        Purse.Add(reply.Dollars);
        return reply;
    }
}
