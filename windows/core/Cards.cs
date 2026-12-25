namespace Understudy;

/// <summary>What a button does.</summary>
public enum Tap { Stop, StopAgent, StopAll, TakeBack, GiveHour, GoOn, Resume, Link, Yes, No, Copy, Page, Further, FurtherCutOff, Show, Dismiss, Unfold, Settings }
public sealed record Tag(Tap Tap, int Id = 0, string Text = "");
public sealed record CardButton(string Title, Tag Tag, bool IsStrong = false)
{
    /// <summary>Whether it agrees to something. Then no click that was on its way may count.</summary>
    public bool IsYes => Tag.Tap is Tap.GoOn or Tap.Resume or Tap.GiveHour or Tap.Yes or Tap.Link;
}
/// <summary><c>Waits</c> and <c>Held</c> are a question and paused work that the user has folded away.</summary>
public enum CardKind { Hidden, Screen, Ask, Good, Bad, Waits, Held }
/// <summary>One thing the pill shows.</summary>
public sealed record Card(CardKind Kind, string Title, string Text = "", string Detail = "")
{
    public IReadOnlyList<CardButton> Buttons { get; init; } = [];
    /// <summary>Work out of sight that just goes on: how many tasks there are. Then it is only a ring and this number.</summary>
    public int Count { get; init; }
    /// <summary>The hidden page with the button marked that a yes presses.</summary>
    public byte[]? Picture { get; init; }
    /// <summary>One line for work that goes on, several for something to read.</summary>
    public bool IsWide => Kind is CardKind.Ask or CardKind.Good or CardKind.Bad;
    /// <summary>Only a small sign.</summary>
    public bool IsQuiet => Kind is CardKind.Waits or CardKind.Held || Kind == CardKind.Hidden && Count > 0;
    /// <summary>Whether a click somewhere else closes or folds it.</summary>
    public bool GoesAway => IsWide || Kind == CardKind.Hidden && Count == 0;
    public bool Equals(Card? o) => o != null && (Kind, Title, Text, Detail, Count) == (o.Kind, o.Title, o.Text, o.Detail, o.Count) && Buttons.SequenceEqual(o.Buttons) && (Picture ?? []).AsSpan().SequenceEqual(o.Picture ?? []);
    public override int GetHashCode() => HashCode.Combine(Kind, Title, Text, Detail, Count);
}

/// <summary>What has come out in the pill by itself: results, a question, work that is paused. The user closes all of it with x or with a click anywhere else.
/// A question is never answered by that: it folds to a small sign and goes on waiting.</summary>
public sealed class Out
{
    /// <summary>Results on show, two at most. None waits behind them, so none moves up when they go, and one that has gone never comes back by itself. It stays in the window.</summary>
    public List<int> Results { get; private set; } = [];
    /// <summary>Stands among them for the one card about what was still going when the app closed. No task has this number.</summary>
    public const int CutOff = 0;
    /// <summary>What was there when the user folded it. As soon as something else is there too, all of it is to be seen again.</summary>
    private HashSet<string>? folded;
    private HashSet<string> there = [];
    private DateTime came = DateTime.MinValue;

    public void Add(int id, DateTime? now = null) => (Results, came) = ([.. Results.Append(id).TakeLast(2)], now ?? DateTime.UtcNow);
    public void Drop(int id) => Results.Remove(id);
    /// <summary>The x, or the box has closed.</summary>
    public void Close() => Results = [];
    /// <summary>A click somewhere else. One that was on its way when something came out isn't about that. False when it did nothing.</summary>
    public bool Click(DateTime? now = null)
    {
        if ((now ?? DateTime.UtcNow) - came < TimeSpan.FromSeconds(0.7)) return false;
        (Results, folded) = ([], there);
        return true;
    }
    public void Unfold() => folded = null;

    /// <summary><paramref name="waiting"/> names what waits for the user, each thing by a name of its own.</summary>
    public List<Card> Arrange(List<Card> cards, HashSet<string> waiting, DateTime? now = null)
    {
        if (!waiting.IsSubsetOf(there)) came = now ?? DateTime.UtcNow;
        there = waiting;
        if (folded == null) return cards;
        if (!waiting.IsSubsetOf(folded)) { folded = null; return cards; }
        var asks = waiting.Count(w => !w.StartsWith("paused"));
        List<Card> some = [.. cards.Select(c => c switch
        {
            { Kind: CardKind.Ask } => new Card(CardKind.Waits, "Waits for your answer", c.Title) { Count = Math.Max(asks, 1) },
            { Kind: CardKind.Hidden, Count: 0 } => new Card(CardKind.Held, c.Title, c.Text) { Count = Math.Max(waiting.Count - asks, 1) },
            _ => c,
        })];
        // One small sign is enough, and what needs them matters most.
        return some.All(c => c.IsQuiet) && some.FirstOrDefault(c => c.Kind == CardKind.Waits) is { } first ? [first] : some;
    }
}
