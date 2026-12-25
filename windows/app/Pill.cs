using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using Understudy.Windows;
using Windows.Win32;

namespace Understudy.Shown;

/// <summary>What comes out by itself at the top of the main display: what is going on, questions and results. It never takes the keyboard by itself, and nothing in it moves, so it costs nothing.
/// Work that needs nobody is only a ring and a number.</summary>
internal sealed class Pill : Floating
{
    public Action<Tag> Pressed { get; set; } = _ => { };
    /// <summary>The user is done with it by the keyboard.</summary>
    public Action Leaves { get; set; } = () => { };
    public IReadOnlyList<Card> Cards { get; private set; } = [];
    private readonly Border ground = new() { Background = Look.Float };
    private List<(Card Card, int Lines, bool IsWide, FrameworkElement View)> built = [];
    private Box? box;
    private int steps;

    public Pill() : base(Home.Name)
    {
        MayActivate(false);
        Content = ground;
        PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape || e.Key == Key.F6) { e.Handled = true; Leaves(); } };
        Deactivated += (_, _) => MayActivate(false);
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(Again);
    }
    /// <param name="under">The open box. This hangs below it then, and the box has the tasks in it.</param>
    public void Show(IReadOnlyList<Card> cards, Box? under = null)
    {
        if (under != null) cards = [.. cards.Where(c => !c.IsQuiet)];
        if (cards.SequenceEqual(Cards) && under == box) return;
        var fresh = cards.Where(c => c.IsWide && !Cards.Contains(c)).ToList();
        if (!cards.SequenceEqual(Cards)) steps++;
        (Cards, box) = (cards, under);
        Again();
        if (IsVisible) foreach (var c in fresh) Say(c);
    }
    /// <summary>The displays have changed, or how large things are on them.</summary>
    public void Again()
    {
        if (Cards.Count == 0) { Hide(); built = []; ground.Child = null; places = []; return; }
        var on = box is { } b ? Screen.At((int)b.MidX, (int)b.Y) : Screen.At();
        var top = box is { } o ? o.Bottom + 8 * on.Scale : on.Work.Y + 8 * on.Scale;
        // So high that it fits. A question is there whole, and results are shortened for it.
        var lines = CardView.Most;
        Build(lines);
        while (lines > 2 && Cards.Any(c => c.Kind is CardKind.Good or CardKind.Bad) && HeightOf(ground, on) > on.Work.Bottom - top - 8 * on.Scale) Build(lines /= 2);
        Place(on, top);
        if (!IsVisible) { Appear(); Place(on, top); }
        Settle();
    }
    private void Build(int lines)
    {
        if (Cards is [{ IsQuiet: true } one]) { built = []; ground.Child = CardView.Quiet(one, false, t => Pressed(t), steps); return; }
        // A card that stays the same keeps its view, so that a change in another one can't swallow a click or hold its Allow again.
        var (old, isWide) = (built, Cards.Any(c => c.IsWide));
        built = [.. Cards.Select(c => (c, lines, isWide, old.FirstOrDefault(o => o.Card.Equals(c) && (o.Lines == lines || c.Kind is not (CardKind.Good or CardKind.Bad)) && (o.IsWide == isWide || c.IsWide)).View ?? CardView.Of(c, lines, t => Pressed(t), steps, isWide)))];
        var all = new StackPanel();
        foreach (var (i, (_, _, _, view)) in built.Index())
        {
            if (i > 0) { var r = Look.Rule(); r.Margin = new(Look.Edge, 0, Look.Edge, 0); all.Children.Add(r); }
            if (view.Parent is Panel p) p.Children.Remove(view);
            all.Children.Add(view);
        }
        if (isWide) all.Width = Look.Wide;
        ground.Child = all;
    }
    /// <summary>Where each yes is on the screen. One that was somewhere else a moment ago waits again before it works.</summary>
    private Dictionary<Knob, Point> places = [];
    private void Settle()
    {
        UpdateLayout();
        Dictionary<Knob, Point> now = [];
        foreach (var k in Knobs(ground).Where(k => k.IsYes && k.IsVisible))
        {
            var p = now[k] = k.PointToScreen(new(0, 0));
            if (places.TryGetValue(k, out var was) && (Math.Abs(was.X - p.X) > 1 || Math.Abs(was.Y - p.Y) > 1)) k.Hold();
        }
        places = now;
    }
    internal static IEnumerable<Knob> Knobs(DependencyObject o)
    {
        for (var i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(o); i++)
        {
            var c = System.Windows.Media.VisualTreeHelper.GetChild(o, i);
            if (c is Knob k) yield return k; else foreach (var x in Knobs(c)) yield return x;
        }
    }
    /// <summary>A screen reader says it, because nothing gets the keyboard by itself.</summary>
    private void Say(Card c)
    {
        var words = c.Kind == CardKind.Ask ? $"{c.Title}. {c.Text}. F6 in the box brings you to it." : $"{(c.Kind == CardKind.Good ? "Done" : "It didn’t work")}. {c.Text}";
        (UIElementAutomationPeer.FromElement(ground) ?? UIElementAutomationPeer.CreatePeerForElement(ground) ?? new WindowAutomationPeer(this)).RaiseNotificationEvent(AutomationNotificationKind.Other, AutomationNotificationProcessing.All, words, "card");
    }
    /// <summary>The user wants to go on here with their keyboard. False when there is nothing to press.</summary>
    public bool TakeKeyboard()
    {
        if (!IsVisible || Knobs(ground).FirstOrDefault(k => k.IsVisible) is not { } first) return false;
        MayActivate(true);
        PInvoke.SetForegroundWindow(Handle);
        Activate();
        return Keyboard.Focus(first) != null;
    }
    /// <summary>The mouse is on it.</summary>
    public bool HasMouse => Frame is { } f && PInvoke.GetCursorPos(out var p) && f.Has(p.X, p.Y);
}
