namespace Understudy;

/// <summary>To what a task has left somewhere: whether the user has it before them, and how it gets there.</summary>
public sealed record Trail(Func<bool> IsSeen, Func<Task<bool>> Bring);

/// <summary>What the user's own tasks have before them, and which task may put its page or app there. Several work side by side, but the user looks at one thing at a time, and
/// nothing is taken away from under their eyes.</summary>
public sealed class Scene(Desk desk)
{
    /// <summary>What a task has put before the user.</summary>
    /// <param name="IsSeen">Whether they still have it before them.</param>
    /// <param name="Bring">How it gets there again.</param>
    /// <param name="IsDone">It is the result of a task that is over.</param>
    public sealed record Showing(int Id, int Request, Func<bool> IsSeen, Func<Task<bool>> Bring, bool IsDone = false);
    public enum Wish { Open, End, Click }
    public Desk Desk => desk;
    public Showing? Shown { get; private set; }
    /// <summary>Results that a task had to cover, because it needed the front for its clicks and keys.</summary>
    private readonly Dictionary<int, Showing> covered = [];
    /// <summary>The user's tasks that work in an app of theirs.</summary>
    private readonly HashSet<int> inApps = [];

    /// <summary>The task that something before the user belongs to and that this one must not cover now, or null when it may come to the front.
    ///
    /// A newer request always may. To open a page, everything has to be over that they asked for before it in the same breath. At its end a task comes to the front, unless
    /// they are looking at what another has finished. A click with their cursor only waits for newer requests that are getting on.</summary>
    public int? Taken(int id, Wish wish)
    {
        var mine = desk.Request(id);
        if (Shown is { } s && s.Id != id && s.Request >= mine && (s.IsDone ? wish != Wish.Click : desk.Questions.Any(q => q.Job == s.Id && q.Kind is Asks.YourTurn or Asks.Prove)) && s.IsSeen()) return s.Id;
        // Of several the one that goes before all the others, because its name is what they read.
        int? first = null;
        foreach (var o in desk.AtWork)
        {
            if (o == id || !(wish switch
            {
                Wish.Open => desk.IsAhead(o, id),
                Wish.End => desk.Request(o) > mine || desk.Request(o) == mine && inApps.Contains(o),
                // One that waits for something itself doesn't count: it may wait for this very task.
                _ => desk.Request(o) > mine && !desk.Waits(o),
            })) continue;
            if (first is not { } f || desk.IsAhead(o, f)) first = o;
        }
        return first;
    }
    public bool May(int id, Wish wish) => Taken(id, wish) == null;

    public void Shows(int id, Func<bool> isSeen, Func<Task<bool>> bring) => Shown = new(id, desk.Request(id), isSeen, bring);
    /// <summary>The user has pressed a button for what a task has left, and it is there now. No older task takes that away again while they look at it.</summary>
    public void Visits(int id, Trail w) => Shown = new(id, desk.LastRequest, w.IsSeen, w.Bring, true);
    public void WorksInApp(int id) => inApps.Add(id);
    /// <summary>A result that they are looking at, which is about to be covered by a click of this task.</summary>
    internal Showing? Watched(int id) => Shown is { IsDone: true } s && s.Id != id && s.IsSeen() ? s : null;
    internal void Covers(Showing s, int id) => covered.TryAdd(id, s);
    /// <summary>This task is over. What it has put before the user is a result now. True when what it had covered is there again instead.</summary>
    public async Task<bool> Ended(int id, bool isStopped = false)
    {
        var before = covered.GetValueOrDefault(id);
        Left(id);
        if (Shown?.Id != id) return false;
        if (isStopped) { Shown = null; return false; }
        if (before != null && before.Request >= desk.Request(id) && Shown.IsSeen() && await before.Bring()) { Shown = before; return true; }
        if (Shown != null) Shown = Shown with { IsDone = true };
        return false;
    }
    /// <summary>It works in front of them no more, however that came.</summary>
    public void Left(int id) { inApps.Remove(id); covered.Remove(id); }

    /// <summary>What they had in front of them when they asked for something. What they said in the same breath means the same page by "this", whatever the first task has opened since.</summary>
    private (int Request, Task<OpenTab?> Tab)? glance;
    internal Task<OpenTab?>? Glance(int id, Func<Task<OpenTab?>?> look)
    {
        var r = desk.Request(id);
        if (glance is { } g && g.Request == r) return g.Tab;
        if (look() is not { } t) return null;
        if (r > (glance?.Request ?? -1)) glance = (r, t);
        return t;
    }

    // MARK: Pages in the user's browser

    private readonly List<(WeakReference<BrowserSurface> Page, int Id)> pages = [];
    /// <summary>The first task of a breath comes first, and the others go behind it. So these wait for it, for a moment.</summary>
    internal async Task LetFirst(int id, CancellationToken stop = default)
    {
        for (var k = 0; k < 40; k++)
        {
            var o = desk.AtWork.Where(x => x != id && desk.Request(x) == desk.Request(id) && x < id).Cast<int?>().FirstOrDefault();
            if (o is not { } first || Shown?.Request == desk.Request(id) || inApps.Contains(first)) return;
            await Task.Delay(75, stop);
        }
    }
    internal void Add(BrowserSurface p, int id)
    {
        pages.RemoveAll(x => !x.Page.TryGetTarget(out var s) || !s.IsLive);
        pages.Add((new(p), id));
    }
    private IEnumerable<(BrowserSurface Page, int Id)> Live => pages.Select(x => (Page: x.Page.TryGetTarget(out var s) && s.IsLive ? s : null, x.Id)).Where(x => x.Page != null)!;
    /// <summary>Another task's page in this tab.</summary>
    internal BrowserSurface? Page(TabId t, int besides) => Live.FirstOrDefault(x => x.Id != besides && x.Page.Tab == t).Page;
    /// <summary>The pages that other tasks, or this one, work with in the same window.</summary>
    internal List<BrowserSurface> Others(BrowserSurface p, long window) => [.. Live.Select(x => x.Page).Where(x => x != p && x.Tab.Window == window)];
}
