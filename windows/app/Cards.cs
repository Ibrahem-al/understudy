using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Understudy.Shown;

/// <summary>How a question, a result and work that goes on look, in the pill and in the window.</summary>
internal static class CardView
{
    /// <summary>The most lines of a result. Two of that size still fit on a small display.</summary>
    public const int Most = 20;
    private const double inside = Look.Wide - 2 * Look.Edge;

    private static Knob Button(CardButton b, Action<Tag> press, double height = 34)
    {
        var isClose = b.Tag.Tap == Tap.Dismiss;
        var k = new Knob(isClose ? "Close" : b.Title, b.IsStrong ? Kind.Main : isClose ? Kind.Bare : Kind.Soft, () => press(b.Tag), isClose ? Look.Sign.Cross : null, isClose ? 26 : height, isClose ? 13 : 14) { IsYes = b.IsYes };
        if (b.IsYes) k.Hold();
        return k;
    }
    /// <param name="isWide">There are questions or results beside it, so its edges are where theirs are.</param>
    public static FrameworkElement Of(Card c, int lines, Action<Tag> press, int steps = 0, bool isWide = true) => c.IsQuiet ? Quiet(c, true, press, steps) : c.IsWide ? Wide(c, lines, press) : Row(c, isWide, press);

    public static string Many(Card c) => c.Kind switch { CardKind.Waits => c.Count == 1 ? "A question waits for you" : $"{c.Count} questions wait for you", CardKind.Held => c.Count == 1 ? "1 task is paused" : $"{c.Count} tasks are paused", _ => c.Count == 1 ? "1 task goes on" : $"{c.Count} tasks go on" };
    /// <summary>A ring and a number. A click shows the tasks, or what was folded.</summary>
    public static FrameworkElement Quiet(Card c, bool isFoot, Action<Tag> press, int steps)
    {
        FrameworkElement mark = c.Kind switch { CardKind.Waits => Look.Icon(Look.Sign.Needs, 14, Look.Amber), CardKind.Held => Look.Icon(Look.Sign.Pause, 12, Look.Grey), _ => new Ring(isFoot ? 14 : 13, steps) };
        var words = Look.Label(isFoot ? Many(c) : $"{c.Count}", 13, isFoot ? FontWeights.Medium : FontWeights.Bold, c.Kind == CardKind.Waits ? Look.Amber : isFoot ? Look.Grey : Look.Text);
        var row = Look.Row(8, mark, words);
        (row.Margin, row.HorizontalAlignment) = (isFoot ? new(Look.Edge - 1, 9, Look.Edge, 11) : new(14, 5, 14, 6), isFoot ? HorizontalAlignment.Left : HorizontalAlignment.Center);
        var p = new Plate(row, () => press(new(Tap.Unfold)));
        var about = $"{c.Title}{(c.Text == "" ? "" : $": {c.Text}")}";
        p.ToolTip = about.Cut(300);
        return p.Named(c.Kind == CardKind.Waits ? $"{Many(c)}. {c.Text}" : $"{Many(c)}. {about}", c.Kind == CardKind.Waits ? "Shows it" : "Shows the tasks");
    }
    /// <summary>One line: the user's screen, or work that is paused.</summary>
    private static FrameworkElement Row(Card c, bool isWide, Action<Tag> press)
    {
        var mark = c.Kind == CardKind.Screen ? Look.Icon(Look.Sign.Cursor, 15, Look.Blue) : Look.Icon(Look.Sign.Pause, 13, Look.Grey);
        var text = c.Text == "" ? null : Look.Label(c.Text, 13, color: Look.Grey);
        if (text != null) text.ToolTip = c.Text.Cut(600);
        var words = Look.Between(new Border { Child = text }, 0);
        var left = Look.Row(8, mark, Look.Label(c.Title, 13, FontWeights.SemiBold));
        DockPanel.SetDock(left, Dock.Left);
        left.Margin = new(0, 0, 8, 0);
        words.Children.Insert(0, left);
        var all = Look.Between(words, 8, [c.Detail == "" ? null : Look.Label(c.Detail, 13, color: Look.Grey), .. c.Buttons.Select(b => Button(b, press, 28))]);
        (all.Margin, all.MaxWidth, all.Height) = (isWide ? new(Look.Edge - 1, 9, Look.Edge, 9) : new(18, 8, 9, 8), Look.Wide - 27, 30);
        return Grouped(all, c);
    }
    /// <summary>A question or a result.</summary>
    private static FrameworkElement Wide(Card c, int lines, Action<Tag> press)
    {
        var isAsk = c.Kind == CardKind.Ask;
        var mark = isAsk ? Look.Icon(Look.Sign.Needs, 15, Look.Amber) : c.Kind == CardKind.Good ? Look.Icon(Look.Sign.Check, 14, Look.Green) : Look.Icon(Look.Sign.Cross, 13, Look.Grey);
        // Who asks, and for what, is never cut off.
        var title = Look.Label(isAsk ? c.Title : c.Kind == CardKind.Good ? "Done" : "It didn’t work", 13, FontWeights.SemiBold, isAsk ? Look.Amber : Look.Text, isAsk ? 0 : 1);
        title.Margin = new(8, isAsk ? 3 : 0, 0, isAsk ? 2 : 0);
        // Beside the first line of the title, however many there are.
        var first = new Border { Height = isAsk ? 24 : 26, VerticalAlignment = VerticalAlignment.Top, Child = mark };
        DockPanel.SetDock(first, Dock.Left);
        var head = new DockPanel { MinHeight = first.Height, Children = { first } };
        head.Children.Add(Look.Between(title, 12, [isAsk && c.Title.Length < 45 ? Look.Label("Waits for your answer", 13, FontWeights.Medium, Look.Grey) : null, .. c.Buttons.Where(b => b.Tag.Tap == Tap.Dismiss).Select(b => Button(b, press))]));
        var picture = c.Picture is { } d ? Picture(d) : null;
        var w = inside - (picture == null ? 0 : 178 + 24);
        var body = new StackPanel { Width = w, HorizontalAlignment = HorizontalAlignment.Left };
        void add(FrameworkElement e, double above) { e.Margin = new(0, body.Children.Count == 0 ? 0 : above, 0, 0); body.Children.Add(e); }
        if (!isAsk) add(Look.Label($"You: {c.Title}", 14, color: Look.Grey, lines: 2), 0);
        var size = Look.Size(c.Text);
        // A question is never cut off.
        var text = Look.Label(c.Text, size, size > 14 ? FontWeights.SemiBold : FontWeights.Normal, lines: isAsk ? 0 : lines);
        if (c.Text != "") add(text, 6);
        var detail = c.Detail == "" && !isAsk && IsTooLong(c.Text, lines, w) ? "Shortened here. Copy gives you all of it." : c.Detail;
        if (detail != "") add(Look.Label(detail, 14, color: Look.Grey, lines: isAsk ? 0 : 2), 8);
        var buttons = c.Buttons.Where(b => b.Tag.Tap != Tap.Dismiss).ToList();
        if (buttons.Count > 0) add(Look.Row(10, [.. buttons.Select(b => Button(b, press))]), 16);
        var middle = new DockPanel { Margin = new(0, 8, 0, 0) };
        if (picture != null) { DockPanel.SetDock(picture, Dock.Right); middle.Children.Add(picture); }
        middle.Children.Add(body);
        var all = new StackPanel { Width = inside, Margin = new(Look.Edge, 16, Look.Edge, 22), Children = { head, middle } };
        return Grouped(all, c);
    }
    private static bool IsTooLong(string s, int lines, double width)
    {
        var t = Look.Label(s, Look.Size(s), lines: 0);
        t.Measure(new(width, double.PositiveInfinity));
        return t.DesiredSize.Height > t.LineHeight * (lines + 0.5);
    }
    private static Border? Picture(byte[] d)
    {
        BitmapImage i = new();
        try { i.BeginInit(); (i.CacheOption, i.StreamSource) = (BitmapCacheOption.OnLoad, new MemoryStream(d)); i.EndInit(); i.Freeze(); }
        catch (Exception e) when (e is NotSupportedException or FileFormatException or ArgumentException or IOException) { return null; }
        return new Border { Width = 178, Height = 126, CornerRadius = new(8), VerticalAlignment = VerticalAlignment.Top, Background = new ImageBrush(i) { Stretch = Stretch.Uniform } }.Named("The page, with the button marked");
    }
    /// <summary>For a screen reader: what belongs together, with its words.</summary>
    private sealed class Group : Border
    {
        protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);
        private sealed class Peer(Group g) : FrameworkElementAutomationPeer(g)
        {
            protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;
            protected override string GetClassNameCore() => "Card";
            protected override bool IsControlElementCore() => true;
        }
    }
    private static Border Grouped(UIElement e, Card c) => new Group { Child = e }.Named($"{c.Title}. {c.Text}".Trim());
}
