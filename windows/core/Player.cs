namespace Understudy;

/// <summary>Play, pause and skip: what is said about it is only what is true.</summary>
public static class Player
{
    public const string Nothing = "I pressed play, but nothing started.";
    /// <summary>What was done, in words for the user. <paramref name="sounding"/> tells which players are playing, and <paramref name="press"/> asks for it once.</summary>
    public static async Task<string> Run(Media m, Func<Task<HashSet<string>>> sounding, Func<Media, Task> press, double limit = 3)
    {
        var before = await sounding();
        async Task<bool> wait(Func<HashSet<string>, bool> done)
        {
            var end = Awake.Now + limit;
            do { await Task.Delay(30); if (done(await sounding())) return true; } while (Awake.Now < end);
            return false;
        }
        switch (m)
        {
            case Media.Pause:
                // For some players it is the same key as play, and would start something.
                if (before.Count == 0) return "Nothing is playing right now.";
                await press(m);
                var isWrong = false;
                if (await wait(now => { isWrong = !now.IsSubsetOf(before); return isWrong || now.Count == 0; }) && !isWrong) return "Paused.";
                if (isWrong) { await press(m); return "That didn’t work: the pause key went to another player, so I took it back."; }
                return "I pressed pause, but I can still hear something playing.";
            case Media.Play:
                if (before.Count > 0) return "It’s playing already.";
                await press(m);
                return await wait(now => now.Count > 0) ? "Playing." : Nothing;
            default:
                await press(m);
                return m == Media.Next ? "I pressed “next” for what is playing." : "I pressed “previous” for what is playing.";
        }
    }
}

/// <summary>When it counts as the user taking their mouse and keyboard back, and when as Esc twice. Only what their own hand does gets here, never what a program sends.</summary>
public sealed class Hand
{
    public enum Kind { Move, Press, Escape }
    public enum Verdict { Nothing, Touched, Ended }
    private double path, moved, escaped = -10;
    /// <summary>A hand that only lies on the touchpad moves the pointer by a point or two.</summary>
    public Verdict Hear(Kind k, double now, double distance = 0)
    {
        switch (k)
        {
            case Kind.Move:
                if (now - moved > 0.5) path = 0;
                (path, moved) = (path + distance, now);
                return path >= 6 ? Verdict.Touched : Verdict.Nothing;
            case Kind.Press: return Verdict.Touched;
            default:
                var last = escaped;
                escaped = now;
                return now - last <= 1 ? Verdict.Ended : Verdict.Touched;
        }
    }
}
