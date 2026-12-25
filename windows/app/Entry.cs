using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.Foundation;

namespace Understudy.Shown;

/// <summary>One task in the box, with its buttons. It changes in place, so that a click isn't lost when the text changes under it.</summary>
internal sealed class TaskRow : Border
{
    public enum Press { Up, Down, Add, Pause, Resume, Stop }
    private static readonly (Press Press, string Sign, string What)[] all =
        [(Press.Up, Look.Sign.Up, "Do this earlier"), (Press.Down, Look.Sign.Down, "Do this later"), (Press.Add, Look.Sign.Add, "Add something or change it"), (Press.Pause, Look.Sign.Pause, "Pause"), (Press.Resume, Look.Sign.Play, "Go on"), (Press.Stop, Look.Sign.Cross, "Stop")];
    private readonly TextBlock title = Look.Label("", 15, FontWeights.SemiBold), status = Look.Label("", 13, color: Look.Grey);
    private readonly Border mark = new() { Width = 16 };
    private readonly List<(Press Press, Knob Knob)> knobs;
    private TaskLine? line;
    private int steps;

    public TaskRow(Action<Press, TaskLine> pressed)
    {
        knobs = [.. all.Select(a => (a.Press, new Knob(a.What, a.Press <= Press.Add ? Kind.Bare : Kind.Soft, () => { if (line is { } l) pressed(a.Press, l); }, a.Sign) { IsYes = a.Press == Press.Resume }))];
        var words = Look.Column(1, title, status);
        words.VerticalAlignment = VerticalAlignment.Center;
        var row = Look.Between(words, 6, [.. knobs.Select(k => k.Knob)]);
        DockPanel.SetDock(mark, Dock.Left);
        mark.Margin = new(0, 0, 12, 0);
        row.Children.Insert(0, mark);
        (Child, Height, BorderBrush, BorderThickness, Background) = (row, 58, Look.Line, new(0, 1, 0, 0), System.Windows.Media.Brushes.Transparent);
        MouseEnter += (_, _) => Arrange();
        MouseLeave += (_, _) => Arrange();
        IsKeyboardFocusWithinChanged += (_, _) => Arrange();
    }
    public void Show(TaskLine l)
    {
        if (l == line) return;
        if (l.Status != line?.Status) steps++;
        if (l.State == JobState.Paused && line?.State != l.State) knobs.First(k => k.Press == Press.Resume).Knob.Hold();
        line = l;
        (title.Text, status.Text, status.Foreground) = (l.Title.ReplaceLineEndings(" "), l.Status, l.State == JobState.Asking ? Look.Amber : Look.Grey);
        title.ToolTip = l.Title.Cut(600);
        mark.Child = l.State switch { JobState.Working => new Ring(15, steps), JobState.Asking => Look.Icon(Look.Sign.Needs, 15, Look.Amber), JobState.Paused => Look.Icon(Look.Sign.Pause, 13, Look.Grey), _ => Look.Icon(Look.Sign.Line, 13, Look.Grey) };
        foreach (var (p, k) in knobs) AutomationProperties.SetName(k, $"{all.First(a => a.Press == p).What}: {l.Title.Cut(80)}");
        Arrange();
    }
    private static bool Can(Press p, TaskLine l) => p switch { Press.Up => l.CanGoUp, Press.Down => l.CanGoDown, Press.Add => l.ByUser, Press.Pause => l.State != JobState.Paused, Press.Resume => l.State == JobState.Paused, _ => true };
    /// <summary>Moving and changing it come up under the mouse, or when the keyboard is in this row, so that the list stays easy to read.</summary>
    private void Arrange() { if (line is { } l) foreach (var (p, k) in knobs) k.Visibility = Can(p, l) && (p > Press.Add || IsMouseOver || IsKeyboardFocusWithin) ? Visibility.Visible : Visibility.Collapsed; }
}

/// <summary>What the shortcut opens: a field to type into, and the tasks. When it closes, the app that was in front before has the keyboard again.</summary>
internal sealed class Entry : Floating
{
    /// <summary>What was typed, and the task it belongs to if it adds to one.</summary>
    public Action<string, int?> Entered { get; set; } = (_, _) => { };
    public Action Opened { get; set; } = () => { };
    public Action WasClosed { get; set; } = () => { };
    /// <summary>It has another size or place now.</summary>
    public Action Moved { get; set; } = () => { };
    /// <summary>F6: to what waits in the pill.</summary>
    public Func<bool> ToPill { get; set; } = () => false;
    public Func<List<TaskLine>> Lines { get; set; } = () => [];
    public Action<TaskRow.Press, int> Pressed { get; set; } = (_, _) => { };
    public Action StopAll { get; set; } = () => { };
    /// <summary>Earlier tasks, newest first, for the up arrow.</summary>
    public Func<List<string>> Earlier { get; set; } = () => [];
    private const int most = 6;
    private const string usual = "What should I do?";
    private readonly TextBlock state = Look.Label("", 13, FontWeights.SemiBold), hint = Look.Label("", 13, FontWeights.Medium, Look.Grey), more = Look.Label("", 13, color: Look.Grey), empty = Look.Label(usual, 16, color: Look.Grey), note = Look.Label("", 13, FontWeights.Medium, Look.Amber, 0);
    private readonly TextBox typing;
    private readonly StackPanel list = new() { Margin = new(0, 10, 0, 0) };
    private readonly FrameworkElement foot;
    private readonly Dictionary<int, TaskRow> rows = [];
    private List<int> order = [];
    private TaskLine? adding;
    private int back = -1;
    private HWND before;
    private Screen on;

    public Entry() : base("New task")
    {
        MayActivate(true);
        typing = new TextBox { FontSize = 16, FontFamily = state.FontFamily, Foreground = Look.Text, CaretBrush = Look.Text, Background = System.Windows.Media.Brushes.Transparent, BorderThickness = new(0), Padding = new(0), MaxLength = 4000, VerticalContentAlignment = VerticalAlignment.Center, FocusVisualStyle = null, Template = bare };
        typing.Named("What should I do?", "Enter starts it. The up arrow brings back earlier tasks. Escape closes this.");
        empty.IsHitTestVisible = false;
        empty.Margin = new(3, 0, 0, 0);
        // It says yes as Enter does, so it takes the same hand.
        var go = new Knob("Start", Kind.Main, Send, Look.Sign.Go, 30, 14) { Gives = true };
        var inside = Look.Between(new Grid { Children = { empty, typing } }, 8, go);
        inside.Margin = new(16, 0, 7, 0);
        var ground = new Border { Child = inside, Height = 46, CornerRadius = new(8), Background = Look.Field, BorderBrush = Look.Line, BorderThickness = new(1), Margin = new(0, 10, 0, 0) };
        typing.GotKeyboardFocus += (_, _) => ground.BorderBrush = Look.Blue;
        typing.LostKeyboardFocus += (_, _) => ground.BorderBrush = Look.Line;
        note.Margin = new(2, 8, 0, 0);
        AutomationProperties.SetLiveSetting(note, AutomationLiveSetting.Assertive);
        foot = Look.Between(more, 8, new Knob("Stop all", Kind.Soft, () => StopAll(), height: 28));
        foot.Margin = new(0, 6, 0, 0);
        Content = new Border
        {
            Background = Look.Float,
            Child = new StackPanel { Width = Look.Wide - 2 * Look.Edge, Margin = new(Look.Edge, 14, Look.Edge, 20), Children = { Look.Between(state, 8, hint), ground, note, list, foot } },
        };
        typing.TextChanged += (_, _) => { empty.Visibility = typing.Text == "" ? Visibility.Visible : Visibility.Collapsed; Note(""); };
        PreviewKeyDown += Keys;
        Deactivated += (_, _) => { if (IsVisible && !isLending) Shut(false); };
        Closing += (_, e) => { if (!Dispatcher.HasShutdownStarted) { e.Cancel = true; Shut(); } };
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(Fit);
        Note("");
        Update();
    }
    /// <summary>Only the words and the caret.</summary>
    private static readonly ControlTemplate bare = (ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
        <ControlTemplate TargetType="TextBox" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden" Focusable="False" />
        </ControlTemplate>
        """);
    public string Text { get => typing.Text; set { typing.Text = value; typing.CaretIndex = value.Length; } }

    private void Keys(object o, KeyEventArgs e)
    {
        var isField = typing.IsKeyboardFocused;
        switch (e.Key)
        {
            case Key.Escape: if (adding == null) Shut(); else Add(null); break;
            case Key.F6: isLending = true; if (!ToPill()) isLending = false; break;
            // With an input method, Enter that only ends the choice of a word has another number and doesn't come here.
            case Key.Enter when isField && !e.IsRepeat: Send(); break;
            case Key.Up or Key.Down when isField:
                var all = Earlier();
                back = Math.Clamp(back + (e.Key == Key.Up ? 1 : -1), -1, all.Count - 1);
                Text = back < 0 ? "" : all[back];
                break;
            default: return;
        }
        e.Handled = true;
    }
    /// <summary>Only the user can give a task of their own: what was typed or pressed by a program stays in the field, and they can press Enter themselves.</summary>
    private void Send()
    {
        var t = typing.Text.Trim();
        if (t == "") return;
        if (Knob.Guard?.IsByHand(new System.Windows.Interop.WindowInteropHelper(this).Handle) != true) { Note("That Enter came from a program, so nothing was started. Press it yourself."); return; }
        var to = adding?.Id;
        typing.Text = "";
        Add(null);
        Shut();
        Entered(t, to);
    }
    private void Note(string s)
    {
        if (note.Text == s && s != "") return;
        (note.Text, note.Visibility) = (s, s == "" ? Visibility.Collapsed : Visibility.Visible);
        Fit();
    }
    /// <summary>What is typed next belongs to this task, or is a task of its own again.</summary>
    private void Add(TaskLine? l)
    {
        adding = l;
        empty.Text = l == null ? usual : $"Add or change: {l.Title.ReplaceLineEndings(" ").Cut(60)}";
        AutomationProperties.SetName(typing, empty.Text);
    }

    /// <summary>Shows the tasks as they are now. Called whenever something changes at the desk.</summary>
    public void Update()
    {
        var all = Lines();
        var shown = all.Take(most).ToList();
        foreach (var l in shown)
        {
            if (!rows.TryGetValue(l.Id, out var r)) rows[l.Id] = r = new TaskRow((p, x) => { if (p == TaskRow.Press.Add) Add(x); else Pressed(p, x.Id); typing.Focus(); });
            r.Show(l);
        }
        foreach (var id in rows.Keys.Except(shown.Select(l => l.Id)).ToList()) rows.Remove(id);
        if (!order.SequenceEqual(shown.Select(l => l.Id)))
        {
            var had = list.IsKeyboardFocusWithin;
            order = [.. shown.Select(l => l.Id)];
            list.Children.Clear();
            foreach (var id in order) list.Children.Add(rows[id]);
            if (had) typing.Focus();
        }
        list.Visibility = order.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        foot.Visibility = all.Count < 2 ? Visibility.Collapsed : Visibility.Visible;
        more.Text = all.Count > most ? $"and {all.Count - most} more" : "";
        if (adding is { } a && all.All(l => l.Id != a.Id)) Add(null); // it has ended meanwhile
        int running = all.Count(l => l.State == JobState.Working), rest = all.Count - running;
        (state.Text, hint.Text) = (all.Count == 0 ? "New task" : "Tasks", string.Join(", ", new[] { running > 0 ? $"{running} running" : null, rest > 0 ? $"{rest} waiting" : null }.OfType<string>()));
        Fit();
    }
    private void Fit()
    {
        if (!IsVisible) return;
        var was = Frame;
        Place(on, on.Work.Y + 8 * on.Scale);
        if (Frame != was) Moved();
    }
    /// <summary>The displays have changed.</summary>
    public void Again() { if (IsVisible) { on = Screen.OfMouse; Fit(); } }

    public void Toggle() { if (IsVisible && IsActive) Shut(); else Open(); }
    /// <summary>On the display with the mouse on it.</summary>
    public void Open()
    {
        if (!IsVisible)
        {
            (on, back, before) = (Screen.OfMouse, -1, Win.Front);
            Add(null);
            Update();
            Place(on, on.Work.Y + 8 * on.Scale);
            Appear();
            Place(on, on.Work.Y + 8 * on.Scale);
            Opened();
        }
        isLending = false;
        // Whoever has just pressed the shortcut or the sign beside the clock may bring a window to the front, and that is us.
        if (!PInvoke.SetForegroundWindow(Handle) || Win.Front != Handle) Win.ComeForward(Handle, 0.5).Go();
        Activate();
        typing.Focus();
        Keyboard.Focus(typing);
        Moved();
    }
    /// <summary>While the keyboard is in the pill, the box stays.</summary>
    private bool isLending;
    /// <summary>What was typed stays, in case it was closed by accident.</summary>
    /// <param name="givesBack">Not when they have clicked somewhere else: that is where they want to be.</param>
    public void Shut(bool givesBack = true)
    {
        if (!IsVisible) return;
        isLending = false;
        var isOurs = Win.Front is var f && (f == Handle || Win.Pid(f) == Environment.ProcessId);
        Hide();
        if (givesBack && isOurs && !before.IsNull && Win.IsThere(before)) PInvoke.SetForegroundWindow(before);
        WasClosed();
        Moved();
    }
    /// <summary>Until the app that was in front before is there again, so that "close this tab" is about the right window.</summary>
    public async Task HasLeft() { for (var k = 0; k < 20 && (Win.Front.IsNull || Win.Pid(Win.Front) == Environment.ProcessId); k++) await Task.Delay(15); }
}
