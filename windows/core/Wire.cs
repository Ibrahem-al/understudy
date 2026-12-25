using System.IO.Pipes;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary>One JSON object per line, over a named pipe that only this user can open.</summary>
/// <remarks>What that is worth: programs of other people on this PC, programs from the network and those in a sandbox can't talk to the app. Every program that runs as this
/// user can, as any of them could also use the keyboard. So nothing that comes through here can answer a question, approve a step or change a setting.</remarks>
public static class Wire
{
    private const int mostAsked = 1_000_000, mostAnswered = 32_000_000;
    private static readonly TimeSpan patience = TimeSpan.FromSeconds(30);

    /// <summary>One for each person, and one for each test copy.</summary>
    public static string Name { get; } = "understudy." + Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"{Environment.UserDomainName}\\{Environment.UserName}\n{Home.Folder}")))[..24];
    /// <summary>Makes one end of the pipe that listens. The app has a stricter one for Windows.</summary>
    public static Func<string, bool, NamedPipeServerStream> Listen { get; set; } = (name, isFirst) => new(name, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly | (isFirst && OperatingSystem.IsWindows() ? PipeOptions.FirstPipeInstance : 0));
    /// <summary>Whether whoever has connected is a program of this user. Looked at once more, after what the pipe itself lets in.</summary>
    public static Func<NamedPipeServerStream, bool> IsOurs { get; set; } = _ => true;
    /// <summary>The same from the other side: whether the app is what answers there.</summary>
    public static Func<NamedPipeClientStream, bool> IsApp { get; set; } = _ => true;

    private static async Task<string?> ReadLine(Stream s, int most, CancellationToken stop)
    {
        var data = new MemoryStream();
        var chunk = new byte[65536];
        while (data.Length < most)
        {
            var n = await s.ReadAsync(chunk, stop).ConfigureAwait(false);
            if (n == 0) return null;
            data.Write(chunk, 0, n);
            if (chunk[n - 1] == 10) return Encoding.UTF8.GetString(data.GetBuffer(), 0, (int)data.Length);
        }
        return null;
    }
    private static async Task Write(Stream s, JsonObject o, CancellationToken stop) { await s.WriteAsync(Encoding.UTF8.GetBytes(o.ToJsonString() + "\n"), stop).ConfigureAwait(false); await s.FlushAsync(stop).ConfigureAwait(false); }
    private static JsonObject? Parse(string? s) { try { return s == null ? null : JsonNode.Parse(s) as JsonObject; } catch (JsonException) { return null; } }

    /// <summary>Sends one request to the running app. Null when it isn't running.</summary>
    public static async Task<JsonObject?> Call(string command, JsonObject args, string who, CancellationToken stop = default)
    {
        await using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        try { await pipe.ConnectAsync(300, stop).ConfigureAwait(false); }
        catch (TimeoutException) { return null; }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { throw new NoEntry($"{Home.Name} runs with other rights than this. Use it from a terminal or agent that was not started as administrator"); }
        if (!IsApp(pipe)) throw new NoEntry($"something else than {Home.Name} answers in its place, so nothing was sent");
        try
        {
            await Write(pipe, new() { ["command"] = command, ["args"] = args.DeepClone(), ["who"] = who }, stop).ConfigureAwait(false);
            var r = Parse(await ReadLine(pipe, mostAnswered, stop).ConfigureAwait(false)) ?? throw new NoEntry($"{Home.Name} closed the connection");
            if (r.Text("error") is { } e) throw new Failure(e);
            return r["result"] is JsonObject o ? (JsonObject)o.DeepClone() : [];
        }
        catch (IOException) { throw new NoEntry($"{Home.Name} closed the connection"); }
    }

    /// <summary>The app is there, but nothing gets through to it.</summary>
    public sealed class NoEntry(string why) : Failure(why);

    private static FileStream? only;
    /// <summary>False when somebody else has it. Held until this one ends: looking whether the pipe is there would let two that start together both win.</summary>
    private static bool IsOnly()
    {
        if (only != null) return true;
        try { only = new FileStream(Home.Path("lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }
    /// <summary>Whether this copy is the one that runs. A copy that has just ended can hold on to the file for a moment longer, and so can a virus scanner. One that runs answers.</summary>
    public static async Task<bool> TakesOver(double limit = 5)
    {
        for (var end = Awake.Now + limit; !IsOnly(); await Task.Delay(100).ConfigureAwait(false))
        {
            using var slow = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            try { if (await Call("ping", [], Home.Name, slow.Token).ConfigureAwait(false) != null) return false; }
            catch (NoEntry) { } // it may just be ending
            catch (Exception e) when (e is Failure or OperationCanceledException) { return false; }
            if (Awake.Now > end) return false;
        }
        return true;
    }

    /// <summary>Answers until <paramref name="stop"/>. Every request is dealt with on the thread that calls this.</summary>
    public static void Serve(Func<string, JsonObject, string, Task<JsonObject>> handler, CancellationToken stop = default)
    {
        var loop = SynchronizationContext.Current ?? throw new InvalidOperationException("needs a thread of its own");
        // The first one makes sure that no other program has put itself in this place before.
        var first = Listen(Name, true);
        // Several that listen, so that none who comes finds all of them busy for a moment.
        for (var i = 0; i < 4; i++) { var pipe = i == 0 ? first : Listen(Name, false); Task.Run(() => Accept(pipe, loop, handler, stop), CancellationToken.None).Go(); }
    }
    private static async Task Accept(NamedPipeServerStream? pipe, SynchronizationContext loop, Func<string, JsonObject, string, Task<JsonObject>> handler, CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            try
            {
                pipe ??= Listen(Name, false);
                await pipe.WaitForConnectionAsync(stop).ConfigureAwait(false);
                var it = pipe;
                pipe = null;
                _ = Task.Run(() => Answer(it, loop, handler), CancellationToken.None);
            }
            catch (OperationCanceledException) { break; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { pipe?.Dispose(); pipe = null; await Task.Delay(100, CancellationToken.None).ConfigureAwait(false); }
        }
        pipe?.Dispose();
    }
    private static async Task Answer(NamedPipeServerStream pipe, SynchronizationContext loop, Func<string, JsonObject, string, Task<JsonObject>> handler)
    {
        await using var _ = pipe;
        try
        {
            // One that stops halfway must not keep this open for ever.
            using var slow = new CancellationTokenSource(patience);
            if (!IsOurs(pipe) || Parse(await ReadLine(pipe, mostAsked, slow.Token).ConfigureAwait(false)) is not { } r || r.Text("command") is not { } command) return;
            var args = r["args"] as JsonObject ?? [];
            r.Remove("args");
            var who = (r.Text("who") ?? "An agent").Cut(40);
            var reply = new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);
            loop.Post(async void (_) =>
            {
                try { reply.TrySetResult(new() { ["result"] = await handler(command, args, who) }); }
                catch (OperationCanceledException) { reply.TrySetResult(new() { ["error"] = "The user stopped this. Don't start it again unless they ask." }); }
                catch (Exception e) when (e is Failure or Busy or Quit or NeedsHands) { reply.TrySetResult(new() { ["error"] = e.Message }); }
                catch (Exception e) { Later.Trouble(e); reply.TrySetResult(new() { ["error"] = $"something went wrong in {Home.Name}: {e.GetType().Name}" }); }
            }, null);
            var answer = await reply.Task.ConfigureAwait(false);
            using var end = new CancellationTokenSource(patience);
            await Write(pipe, answer, end.Token).ConfigureAwait(false);
            // It closes its end when it has read all of it. Closing first could cut it off.
            await pipe.ReadAsync(new byte[1], end.Token).ConfigureAwait(false);
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or ObjectDisposedException) { }
    }
}

/// <summary>Whoever runs the command, for the pill. Only a name to show, it gives no rights. <c>Id</c> tells two of the same kind apart: the number and start of the agent's
/// program, or of the shell when there is no agent.</summary>
public sealed record Caller(string Name, string Id, bool IsKnown)
{
    private static readonly (string Part, string Name)[] agents = [("claude", "Claude"), ("codex", "Codex"), ("gemini", "Gemini"), ("antigravity", "Antigravity"), ("cursor", "Cursor"), ("windsurf", "Windsurf"), ("opencode", "OpenCode"), ("t3 code", "T3 Code")];
    public static string? Agent(string s)
    {
        var l = s.ToLowerInvariant();
        if (agents.FirstOrDefault(a => l.Contains(a.Part)).Name is { } n) return n;
        return Rx.Has(s, @"(^|[\\/])agy(\.exe)?($|[\s""])") ? "Antigravity" : null;
    }
}

/// <summary>What the command line and the MCP server need from the PC.</summary>
public sealed class Client(Func<string, JsonObject, string, Task<JsonObject?>> call, Action launch, Caller caller, string command)
{
    public Caller Caller => caller;
    /// <summary>How an agent calls this command.</summary>
    public string Command => command.Any(c => char.IsWhiteSpace(c) || "&()'".Contains(c)) ? $"\"{command}\"" : command;
    /// <summary>Calls the running app, starting it first if needed.</summary>
    public async Task<JsonObject> Call(string command, JsonObject args, string who)
    {
        if (await call(command, args, who) is { } r) return r;
        launch();
        for (var i = 0; i < 100; i++)
        {
            await Task.Delay(100);
            if (await call(command, args, who) is { } later) return later;
        }
        throw new Failure($"the {Home.Name} app did not start");
    }
    /// <summary>Whether it runs. Doesn't start it.</summary>
    public async Task<bool> IsThere() => await call("ping", [], caller.Name) != null;
    public void Start() => launch();

    internal static bool IsOver(JsonObject r) => r.Text("state") is not ("waiting" or "working" or "asking" or "paused");
    internal static JsonObject With(JsonObject a, params (string Key, JsonNode? Value)[] more) { var o = (JsonObject)a.DeepClone(); foreach (var (k, v) in more) if (v != null) o[k] = v; return o; }
}
