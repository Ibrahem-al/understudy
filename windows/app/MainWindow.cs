using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Understudy.Windows;
using Windows.Win32.Graphics.Dwm;

namespace Understudy.Shown;

/// <summary>The sections, by the words that open them.</summary>
internal enum Section { Home, Access, Check, Settings }

/// <summary>The app's window: the tasks, what is allowed, what it needs, and its settings.</summary>
internal sealed class MainWindow : Window
{
    public Func<Section, Page> Make { get; set; } = _ => new("");
    public Action<PageAct, string> Pressed { get; set; } = (_, _) => { };
    public Action<Tag> Tapped { get; set; } = _ => { };
    private static readonly (Section Section, string Title, string Sign)[] sections = [(Section.Home, "Tasks", Look.Sign.Home), (Section.Access, "What it may use", Look.Sign.Lock), (Section.Check, "Ready?", Look.Sign.Ready), (Section.Settings, "Settings", Look.Sign.Settings)];
    public Section Now { get; private set; }
    private readonly Dictionary<Section, Border> marks = [];
    private readonly StackPanel body = new() { MaxWidth = 860, Margin = new(36, 26, 36, 40) };
    private readonly ScrollViewer scroll;
    private readonly Dictionary<string, (string Face, PageRow View)> rows = [];
    private readonly Border strip;
    private readonly YesPlaces places = new();

    public MainWindow()
    {
        (Title, Width, Height, MinWidth, MinHeight, WindowStartupLocation, UseLayoutRounding) = (Home.Name, 1000, 680, 700, 440, WindowStartupLocation.CenterScreen, true);
        Icon = Look.Mark;
        var nav = new StackPanel { Margin = new(10, 14, 10, 10) };
        foreach (var (s, title, sign) in sections)
        {
            var mark = marks[s] = new Border { CornerRadius = new(7), Child = Look.Row(12, Look.Icon(sign, 15, Look.Text), Look.Label(title, 14, FontWeights.Medium)) };
            mark.Padding = new(12, 8, 12, 9);
            nav.Children.Add(new Plate(mark, () => Open(s)) { Margin = new(0, 0, 0, 2) }.Named(title));
        }
        nav.Named("Sections");
        strip = new Border { Width = 220, Background = Look.Side, Child = nav };
        scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = body, Focusable = false };
        DockPanel.SetDock(strip, Dock.Left);
        Content = new DockPanel { Children = { strip, new Border { Background = Look.Ground, BorderBrush = Look.Line, BorderThickness = new(1, 0, 0, 0), Child = scroll } } };
        SourceInitialized += (_, _) =>
        {
            ((HwndSource)PresentationSource.FromVisual(this)).CompositionTarget!.BackgroundColor = Colors.Transparent;
            Colour();
        };
        PreviewKeyDown += (_, e) =>
        {
            // In a list that has opened, it only closes that.
            if (e.Key == Key.Escape && Keyboard.FocusedElement is not PasswordBox) { if (Keyboard.FocusedElement is Visual v && PresentationSource.FromVisual(v) is { } s && s != PresentationSource.FromVisual(this)) return; e.Handled = true; Close(); }
            // As in many apps with tabs.
            else if (e.Key == Key.Tab && Keyboard.Modifiers is ModifierKeys.Control or (ModifierKeys.Control | ModifierKeys.Shift)) { e.Handled = true; Open((Section)(((int)Now + (Keyboard.Modifiers == ModifierKeys.Control ? 1 : sections.Length - 1)) % sections.Length)); }
        };
        // Closing it closes only the window. The app goes on in the tray.
        Closing += (_, e) => { if (!Dispatcher.HasShutdownStarted) { e.Cancel = true; Hide(); } };
        IsVisibleChanged += (_, _) => { if (!IsVisible) { places.Forget(); foreach (var r in rows.Values) r.View.Forget(); } };
        // What was over it a moment ago may have got the first click of two.
        Activated += (_, _) => Anew();
        // Any program can move a window under the mouse, or make it larger, and so can the user between two clicks.
        LocationChanged += (_, _) => Anew();
        SizeChanged += (_, _) => Anew();
        // Lists and fields inside of it scroll too, and that moves nothing.
        scroll.ScrollChanged += (_, e) => { if (e.OriginalSource == scroll && (e.VerticalChange != 0 || e.HorizontalChange != 0)) Anew(); };
    }
    /// <summary>Every yes in it waits again.</summary>
    private void Anew() { if (!IsVisible) return; places.Forget(); places.Settle(body); }
    public void Colour()
    {
        // Without the material, the ground of the window is the one beside the list.
        Background = Look.IsClear ? Brushes.Transparent : Look.Side;
        if (new WindowInteropHelper(this).Handle is var h && h != 0) Glass.Put(Win.H(h), DWM_SYSTEMBACKDROP_TYPE.DWMSBT_MAINWINDOW, false);
    }
    public void Open(Section s)
    {
        if (s != Now) { scroll.ScrollToTop(); rows.Clear(); }
        Now = s;
        foreach (var (k, m) in marks)
        {
            m.Background = k == s ? Look.Chosen : Brushes.Transparent;
            AutomationProperties.SetItemStatus((Plate)m.Parent, k == s ? "Open" : "");
        }
        Draw();
    }
    public void Come()
    {
        Draw(true);
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        // Windows doesn't always let it come to the front, but it is new to the eye all the same.
        Anew();
    }
    /// <summary>Something has changed.</summary>
    public void Draw(bool always = false)
    {
        if (!IsVisible && !always) return;
        var p = Make(Now);
        // Whoever uses the keyboard keeps their place, although buttons may be made anew.
        var (at, name) = Keyboard.FocusedElement is DependencyObject f && Above(f) is { } r ? (r.Id, AutomationProperties.GetName(f)) : ("", "");
        body.Children.Clear();
        var head = Look.Between(Look.Label(p.Title, 26, FontWeights.SemiBold), 12, p.Act is { } act ? Button(act, "") : null);
        AutomationProperties.SetHeadingLevel(((DockPanel)head).Children[^1], AutomationHeadingLevel.Level1);
        head.Margin = new(0, 0, 0, 14);
        body.Children.Add(head);
        foreach (var gone in asked.Keys.Except(p.Asks).ToList()) asked.Remove(gone);
        foreach (var c in p.Asks) body.Children.Add(Question(c));
        HashSet<string> there = [];
        foreach (var part in p.Parts.Where(x => x.Rows.Count > 0))
        {
            var title = Look.Label(part.Title, 13, FontWeights.SemiBold, Look.Grey);
            AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level2);
            title.Margin = new(0, 18, 0, 6);
            body.Children.Add(title);
            foreach (var row in part.Rows)
            {
                there.Add(row.Id);
                if (!rows.TryGetValue(row.Id, out var old)) rows[row.Id] = old = ("", new PageRow(row.Id, (a, s) => Pressed(a, s)));
                if (old.Face != row.Face) { old.View.Show(row); rows[row.Id] = (row.Face, old.View); }
                body.Children.Add(old.View);
            }
        }
        foreach (var id in rows.Keys.Except(there).ToList()) rows.Remove(id);
        if (p.None != "" && p.Asks.Count == 0 && p.Parts.All(x => x.Rows.Count == 0)) { var none = Look.Label(p.None, 15, color: Look.Grey, lines: 0); none.Margin = new(0, 6, 0, 0); body.Children.Add(none); }
        places.Settle(body);
        if (at != "" && rows.TryGetValue(at, out var same)) Dispatcher.BeginInvoke(() => same.View.Take(name), System.Windows.Threading.DispatcherPriority.Input);
    }
    private readonly Dictionary<Card, FrameworkElement> asked = [];
    /// <summary>The same question as in the pill, for those who would rather answer in a window that has the keyboard.</summary>
    private FrameworkElement Question(Card c)
    {
        if (asked.TryGetValue(c, out var v)) return v;
        return asked[c] = new Border { Background = Look.Needs, CornerRadius = new(10), Margin = new(0, 0, 0, 10), HorizontalAlignment = HorizontalAlignment.Left, Child = CardView.Of(c, CardView.Most, t => Tapped(t)) };
    }
    private static PageRow? Above(DependencyObject? o) { for (; o != null; o = VisualTreeHelper.GetParent(o)) if (o is PageRow r) return r; return null; }
    private Knob Button(PageAct a, string typed) => new(a.Title, Kind.Soft, () => Pressed(a, typed)) { IsYes = a.IsYes, Gives = a.Gives };
}

/// <summary>One line of a list. Its words change in place, and its buttons are only made anew when they are others.</summary>
internal sealed class PageRow : Border
{
    public string Id { get; }
    private readonly Action<PageAct, string> press;
    private readonly Border mark = new() { Width = 20, Margin = new(0, 0, 14, 0) };
    private readonly TextBlock title = Look.Label("", 15, FontWeights.SemiBold), text = Look.Label("", 13, color: Look.Grey, lines: 2);
    private readonly StackPanel acts = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel below = new() { Margin = new(34, 0, 0, 16), Visibility = Visibility.Collapsed };
    private readonly DockPanel line;
    private Row? row;
    private PasswordBox? secret;

    public PageRow(string id, Action<PageAct, string> press)
    {
        (Id, this.press) = (id, press);
        var words = Look.Column(2, title, text);
        (words.VerticalAlignment, words.Margin) = (VerticalAlignment.Center, new(0, 11, 0, 12));
        line = Look.Between(words, 14, acts);
        DockPanel.SetDock(mark, Dock.Left);
        line.Children.Insert(0, mark);
        (line.MinHeight, line.Margin) = (62, new(0, 1, 0, 1));
        (Child, BorderBrush, BorderThickness, Background) = (new StackPanel { Children = { line, below } }, Look.Line, new(0, 1, 0, 0), Brushes.Transparent);
        MouseLeftButtonUp += (_, e) => { if (row?.Whole is { Length: > 0 } && !e.Handled && e.GetPosition(this).Y <= line.ActualHeight) Turn(); };
    }
    private bool IsOpen { get => below.Visibility == Visibility.Visible; set => below.Visibility = value ? Visibility.Visible : Visibility.Collapsed; }
    private void Turn() { IsOpen = !IsOpen; if (row is { } r) Buttons(r); }

    public void Show(Row r)
    {
        row = r;
        (title.Text, text.Text) = (r.Title, r.Text);
        text.Visibility = r.Text == "" ? Visibility.Collapsed : Visibility.Visible;
        mark.Visibility = r.Mark == Mark.None ? Visibility.Collapsed : Visibility.Visible;
        mark.Child = r.Mark switch
        {
            Mark.Working => new Ring(17), Mark.Asking => Look.Icon(Look.Sign.Needs, 16, Look.Amber), Mark.Waiting => Look.Icon(Look.Sign.Line, 14, Look.Grey), Mark.Paused => Look.Icon(Look.Sign.Pause, 14, Look.Grey),
            Mark.Good => Look.Icon(Look.Sign.Check, 15, Look.Green), Mark.Bad => Look.Icon(Look.Sign.Cross, 14, Look.Grey), _ => null,
        };
        below.Margin = new(r.Mark == Mark.None ? 0 : 34, 0, 0, 16);
        below.Children.Clear();
        if (r.Whole != "")
        {
            below.Children.Add(new TextBox { Text = r.Whole, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontSize = 14, FontFamily = title.FontFamily, Foreground = Look.Text, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(0), Margin = new(-3, 0, 0, 12), MaxHeight = 420, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }.Named("All of it"));
            below.Children.Add(Look.Row(8, [.. r.MoreActs.Select(a => Button(a))]));
        }
        else IsOpen = false;
        Buttons(r);
    }
    private Knob Button(PageAct a, bool isBare = false) => new Knob(a.Title, isBare ? Kind.Bare : Kind.Soft, () => press(a, "")) { IsYes = a.IsYes, Gives = a.Gives }.Named(a.Title, title.Text);
    private void Buttons(Row r)
    {
        // The list that is open belongs to a button that goes now.
        shut();
        shut = () => { };
        acts.Children.Clear();
        List<UIElement> all = [];
        if (r.Secret is { } s)
        {
            secret = new PasswordBox { Width = 200, Height = 32, MaxLength = 400, FontSize = 14, VerticalContentAlignment = VerticalAlignment.Center, Foreground = Look.Text, Background = Look.Field, BorderBrush = Look.Line, CaretBrush = Look.Text, Padding = new(8, 0, 8, 0) }.Named(r.Title, r.Text);
            var save = new Knob(s.Title, Kind.Main, () => { var t = secret.Password.Trim(); if (t != "") press(s, t); }) { Gives = s.Gives };
            secret.KeyDown += (_, e) => { if (e.Key == Key.Enter && !e.IsRepeat) { e.Handled = true; save.Press(); } };
            all.AddRange([secret, save]);
        }
        if (r.Choice.Count > 0) all.Add(Choice(r));
        if (r.List is { } l) all.Add(List(l.Title, l.Acts, l.Now));
        all.AddRange(r.Acts.Select(a => Button(a)));
        if (r.Whole != "") all.Add(new Knob(IsOpen ? "Less" : "Details", Kind.Bare, Turn));
        foreach (var e in all) { if (acts.Children.Count > 0) ((FrameworkElement)e).Margin = new(8, 0, 0, 0); acts.Children.Add(e); }
    }
    /// <summary>What was typed into a field that shows dots goes when the window closes, and so does an open list.</summary>
    public void Forget() { secret?.Clear(); shut(); }
    private Action shut = () => { };

    /// <summary>Allow or Off, side by side.</summary>
    private Border Choice(Row r)
    {
        var all = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var (i, a) in r.Choice.Index())
        {
            var isOn = i == r.Chosen;
            var k = new Knob(a.Title, Kind.Bare, () => { if (!isOn) press(a, ""); }, height: 28) { Gives = a.Gives, Background = isOn ? Look.Ground : Brushes.Transparent };
            ((TextBlock)k.Content).Foreground = isOn ? Look.Text : Look.Grey;
            AutomationProperties.SetItemStatus(k, isOn ? "On now" : "");
            all.Children.Add(k.Named(isOn ? $"{a.Title}, chosen" : a.Title, r.Title));
        }
        return new Border { Background = Look.Button, CornerRadius = new(9), Padding = new(2), Child = all }.Named(r.Title);
    }
    /// <summary>A button that opens a list.</summary>
    private Knob List(string shown, IReadOnlyList<PageAct> some, int? now)
    {
        Popup list = null!;
        var k = new Knob(shown, Kind.Soft, () => { list.IsOpen = true; });
        k.Content = Look.Row(8, Look.Label(shown, 14, FontWeights.SemiBold), Look.Icon(Look.Sign.Down, 10, Look.Grey));
        AutomationProperties.SetHelpText(k, title.Text);
        var all = new StackPanel { MinWidth = 190 };
        foreach (var (i, a) in some.Index())
        {
            var tick = Look.Icon(i == now ? Look.Sign.Check : "", 12, Look.Text);
            tick.Width = 18;
            var b = new Knob(a.Title, Kind.Bare, () => { list.IsOpen = false; press(a, ""); }) { Gives = a.Gives, HorizontalContentAlignment = HorizontalAlignment.Left, Content = Look.Row(6, tick, Look.Label(a.Title, 14)), Padding = new(8, 0, 14, 1) };
            all.Children.Add(b.Named(i == now ? $"{a.Title}, chosen" : a.Title));
        }
        list = new Popup { Placement = PlacementMode.Custom, CustomPopupPlacementCallback = (size, target, _) => [new(new(target.Width - size.Width + 12, target.Height + 4), PopupPrimaryAxis.Horizontal)], PlacementTarget = k, StaysOpen = false, AllowsTransparency = true, Child = new Border { Background = Look.Ground, BorderBrush = Look.Line, BorderThickness = new(1), CornerRadius = new(9), Padding = new(5), Margin = new(0, 0, 12, 12), Child = all, Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 12, ShadowDepth = 3, Direction = 270, Opacity = 0.18 } } };
        shut = () => list.IsOpen = false;
        list.Opened += (_, _) => (all.Children[Math.Max(now ?? 0, 0)] as Knob)?.Focus();
        list.Closed += (_, _) => { if (all.IsKeyboardFocusWithin || Keyboard.FocusedElement is null) k.Focus(); };
        all.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { list.IsOpen = false; k.Focus(); }
            else if (e.Key is Key.Up or Key.Down) (Keyboard.FocusedElement as UIElement)?.MoveFocus(new(e.Key == Key.Up ? FocusNavigationDirection.Up : FocusNavigationDirection.Down));
            else return;
            e.Handled = true;
        };
        acts.Children.Add(list);
        return k;
    }
    /// <summary>The keyboard was on a button of this name before.</summary>
    public void Take(string name)
    {
        var all = YesPlaces.Knobs(this).Where(k => k.IsVisible && k.IsEnabled).ToList();
        if (IsKeyboardFocusWithin && Keyboard.FocusedElement is PasswordBox) return;
        (all.FirstOrDefault(k => AutomationProperties.GetName(k) == name) ?? all.FirstOrDefault())?.Focus();
    }
    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);
    private sealed class Peer(PageRow r) : FrameworkElementAutomationPeer(r)
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;
        protected override string GetNameCore() => $"{r.title.Text}. {r.text.Text}";
        protected override bool IsControlElementCore() => true;
    }
}
