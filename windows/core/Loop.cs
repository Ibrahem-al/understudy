using System.Collections.Concurrent;

namespace Understudy;

/// <summary>One thing after the other: everything about tasks, questions and windows runs on a single thread, in the app on that of its windows. This is the same for tests and
/// for a copy without windows.</summary>
public sealed class Loop : SynchronizationContext
{
    private readonly BlockingCollection<(SendOrPostCallback Do, object? With)> line = [];
    private readonly int thread = Environment.CurrentManagedThreadId;
    public override void Post(SendOrPostCallback d, object? state) { try { line.Add((d, state)); } catch (InvalidOperationException) { } }
    public override void Send(SendOrPostCallback d, object? state)
    {
        if (Environment.CurrentManagedThreadId == thread) { d(state); return; }
        using var done = new ManualResetEventSlim();
        Post(_ => { try { d(state); } finally { done.Set(); } }, null);
        done.Wait();
    }
    public override SynchronizationContext CreateCopy() => this;

    /// <summary>Runs this and all that comes from it on the current thread, until it is over.</summary>
    public static void Run(Func<Task> what)
    {
        var before = Current;
        var loop = new Loop();
        SetSynchronizationContext(loop);
        try
        {
            var t = what();
            t.ContinueWith(_ => loop.line.CompleteAdding(), CancellationToken.None, TaskContinuationOptions.None, TaskScheduler.Default);
            foreach (var (d, s) in loop.line.GetConsumingEnumerable()) d(s);
            t.GetAwaiter().GetResult();
        }
        finally { SetSynchronizationContext(before); }
    }
}

/// <summary>Seconds in which the PC was awake. The time it slept is no time that anybody was given.</summary>
public static class Awake
{
    // The usual one of these only moves on every 16 ms, and then one can't say which of two things came first.
    [System.Runtime.InteropServices.DllImport("api-ms-win-core-realtime-l1-1-1.dll")] private static extern void QueryUnbiasedInterruptTimePrecise(out ulong time);
    public static double Now { get { if (!OperatingSystem.IsWindows()) return System.Diagnostics.Stopwatch.GetTimestamp() / (double)System.Diagnostics.Stopwatch.Frequency; QueryUnbiasedInterruptTimePrecise(out var t); return t / 1e7; } }
}

public static class Later
{
    /// <summary>Goes on by itself. A mistake in it is no reason to end the app, but isn't lost either.</summary>
    public static async void Go(this Task t) { try { await t; } catch (OperationCanceledException) { } catch (Exception e) { Trouble(e); } }
    public static Action<Exception> Trouble { get; set; } = _ => { };
    /// <summary>The first of the two: what it gives, or nothing after so many seconds.</summary>
    public static async Task<T?> Within<T>(this Task<T> t, double seconds)
    {
        using var stop = new CancellationTokenSource();
        if (await Task.WhenAny(t, Task.Delay(TimeSpan.FromSeconds(seconds), stop.Token)) == t) { stop.Cancel(); return await t; }
        _ = t.ContinueWith(x => _ = x.Exception, CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        return default;
    }
}

/// <summary>Whether something may be pressed right now. Checked right before every click and key, also from other threads.</summary>
public sealed class Pass
{
    private enum State { On, Paused, Over }
    private readonly Lock gate = new();
    private State state = State.Over;
    private bool hasHands;
    public bool Lasts { get { lock (gate) return state == State.On; } }
    public bool IsOver { get { lock (gate) return state == State.Over; } }
    public void Begin() { lock (gate) state = State.On; }
    public void End() { lock (gate) state = State.Over; }
    /// <summary>The user touched the PC. Only <see cref="Resume"/> goes on, and never after an end.</summary>
    public void Pause() { lock (gate) if (state == State.On) state = State.Paused; }
    public void Resume() { lock (gate) if (state == State.Paused) state = State.On; }
    /// <summary>For a task of the user's own: whether it is its turn at their cursor and keyboard. Others may work beside it.</summary>
    public void Hands(bool isOn) { lock (gate) hasHands = isOn; }
    public bool MayTouch { get { lock (gate) return hasHands; } }
    private double pressed = double.NegativeInfinity;
    /// <summary>When the user themselves last pressed something, anywhere.</summary>
    public double Pressed { get { lock (gate) return pressed; } }
    public void Press() { lock (gate) pressed = Awake.Now; }
    private double brought = double.NegativeInfinity;
    /// <summary>When a step of ours has last brought an app to the front that wasn't there. That isn't the user who comes back to it.</summary>
    public double BroughtAt { get { lock (gate) return brought; } }
    public void Brings() { lock (gate) brought = Awake.Now; }
    /// <summary>Why nothing may be pressed now, or null.</summary>
    public string? Refusal
    {
        get
        {
            lock (gate) return state switch
            {
                State.On => null,
                State.Paused => "the user is using the PC themselves right now, so nothing more was pressed. Wait with screen_status until they let you go on",
                _ => "the turn at the user's screen is over. If you still need it, ask for another with use_screen",
            };
        }
    }
}
/// <summary>This step needs the user's cursor, keyboard or the front, and another task has them. Nothing was done.</summary>
public sealed class NeedsHands() : Exception("another task has the cursor and the keyboard");
/// <summary>A window that hangs for a moment ends the step, and not the task.</summary>
public sealed class Busy(string what) : Exception(what) { public override string ToString() => Message; }
/// <summary>The app was closed while a task worked in it.</summary>
public sealed class Quit(string app) : Exception($"{app} isn't open any more") { public override string ToString() => Message; }
/// <summary>The user said something new while a question was open, so the question is about an old wish.</summary>
public sealed class Withdrawn() : Exception("the question was taken back");
