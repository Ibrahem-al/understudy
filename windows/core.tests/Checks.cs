global using System.Text.Json.Nodes;
global using Xunit;
global using static Understudy.Tests.Make;
using System.Runtime.CompilerServices;
using System.Text.Json;

namespace Understudy.Tests;

/// <summary>Goes on after a failed check and lists all of them at the end, because most tests here go through long lists of sentences.</summary>
public abstract class Checks : IDisposable
{
    private readonly List<string> failed = [];
    protected void Expect(bool ok, string? about = null, [CallerArgumentExpression(nameof(ok))] string what = "", [CallerLineNumber] int line = 0) { if (!ok) lock (failed) failed.Add($"{line}: {about ?? what.Cut(300)}"); }
    protected void Fail(string about, [CallerLineNumber] int line = 0) => Expect(false, about, "", line);
    /// <summary>Waits for something that has to happen by itself.</summary>
    protected async Task Eventually(string what, Func<bool> f, int tries = 300, [CallerLineNumber] int line = 0) { for (var i = 0; i < tries; i++) { if (f()) return; await Task.Delay(10); } Fail($"never happened: {what}", line); }
    protected static async Task<bool> Throws<T>(Func<Task> what) where T : Exception { try { await what(); return false; } catch (T) { return true; } }
    public virtual void Dispose()
    {
        GC.SuppressFinalize(this);
        if (failed.Count > 0) Assert.Fail($"{failed.Count} failed:\n" + string.Join('\n', failed.Take(60)));
    }
}

/// <summary>For tests in which half a second counts: they run when no other test does.</summary>
[CollectionDefinition(Name, DisableParallelization = true)]
public sealed class OnTime { public const string Name = "on time"; }

public static class Make
{
    public static Uri U(string s) => Links.Parse(s) ?? throw new Failure($"not an address: {s}");
    /// <summary>What the model sends: names and values in turn.</summary>
    public static object[] D(params object[] pairs) => pairs;
    public static JsonElement Json(object[] pairs) => JsonSerializer.SerializeToElement(Enumerable.Range(0, pairs.Length / 2).ToDictionary(i => (string)pairs[2 * i], i => pairs[2 * i + 1]));
    public static Act A(object[] pairs) => Act.From(Json(pairs));
    public static Control C(string role = "", string name = "", bool secret = false, bool card = false, bool message = false, string? submits = null, string around = "", string language = "") => new(role, name, secret, card, message, submits, around, false, language);
    /// <summary>What comes through the pipe.</summary>
    public static JsonObject O(params object[] pairs) => (JsonObject)JsonSerializer.SerializeToNode(Enumerable.Range(0, pairs.Length / 2).ToDictionary(i => (string)pairs[2 * i], i => pairs[2 * i + 1]))!;
    public static int Id(this JsonObject o) => (int)o["id"]!;
    public static string Temp(string name = "tasks") => System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us-{name}-{Guid.NewGuid()}.json");
    public static string Text(object[] pairs) => string.Join(' ', pairs);
}
