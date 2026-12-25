using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Understudy.Windows;

namespace Understudy.Shown;

/// <summary>Colours, letters and signs, in light and dark. Amber only stands for what needs the user.</summary>
internal static class Look
{
    public static readonly SolidColorBrush Ground = new(), Side = new(), Line = new(), Text = new(), Grey = new(), Button = new(), Strong = new(), StrongText = new(), Chosen = new(), Blue = new(), Green = new(), Amber = new(), Needs = new(), NeedsText = new(), Field = new(), Float = new();
    private static readonly (SolidColorBrush Brush, uint Light, uint Dark)[] all =
    [
        (Ground, 0xFFFBFCFD, 0xFF171A20), (Side, 0x66F0F2F5, 0x661F232B), (Line, 0xFFE0E4EA, 0xFF2A2F39), (Text, 0xFF171C26, 0xFFFFFFFF), (Grey, 0xFF596273, 0xFFA9AFBA), (Button, 0xFFE5E8ED, 0xFF333844), (Strong, 0xFF171C26, 0xFFFFFFFF), (StrongText, 0xFFFFFFFF, 0xFF0B0D12),
        (Chosen, 0xFFDDE2EA, 0xFF333A47), (Blue, 0xFF2A6BDB, 0xFF6AA6FF), (Green, 0xFF1B8453, 0xFF5CCB95), (Amber, 0xFFA86100, 0xFFFFB84D), (Needs, 0xFFFFF3DB, 0xFF2B2416), (NeedsText, 0xFF6A5320, 0xFFD3C6A8), (Field, 0xFFFFFFFF, 0xFF0F1217), (Float, 0xE6FBFCFD, 0xE6171A20),
    ];
    public static bool IsDark { get; private set; }
    /// <summary>For pictures of both.</summary>
    internal static bool? Fixed { get; set; }
    /// <summary>Whether Windows lets things shine through. Not in high contrast, and not when the user has switched it off.</summary>
    public static bool IsClear { get; private set; }
    /// <summary>Takes over what the user has chosen in Windows now. What is on the screen changes with it.</summary>
    public static void Follow()
    {
        const string key = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        IsDark = Fixed ?? (Microsoft.Win32.Registry.GetValue(key, "AppsUseLightTheme", 1) is 0);
        IsClear = !SystemParameters.HighContrast && Microsoft.Win32.Registry.GetValue(key, "EnableTransparency", 1) is not 0;
        foreach (var (b, light, dark) in all) { var v = IsDark ? dark : light; b.Color = Color.FromArgb((byte)(v >> 24), (byte)(v >> 16), (byte)(v >> 8), (byte)v); }
        if (!IsClear) (Float.Color, Side.Color) = (Ground.Color, IsDark ? Color.FromRgb(0x1F, 0x23, 0x2B) : Color.FromRgb(0xF0, 0xF2, 0xF5));
        if (!SystemParameters.HighContrast) return;
        foreach (var b in new[] { Ground, Side, Needs, Field, Float, Button }) b.Color = SystemColors.WindowColor;
        foreach (var b in new[] { Text, Grey, Line, NeedsText, Amber, Green }) b.Color = SystemColors.WindowTextColor;
        foreach (var b in new[] { Strong, Chosen, Blue }) b.Color = SystemColors.HighlightColor;
        StrongText.Color = SystemColors.HighlightTextColor;
    }

    public const double Wide = 560, Edge = 28;
    private static readonly FontFamily letters = new("Segoe UI Variable Text, Segoe UI"), large = new("Segoe UI Variable Display, Segoe UI"), signs = new("Segoe Fluent Icons, Segoe MDL2 Assets");
    /// <summary>Large when it is short, so that it can be read at a glance.</summary>
    public static double Size(string s) => s.Length <= 110 ? 20 : s.Length <= 320 ? 16 : 14;
    public static TextBlock Label(string s, double size = 14, FontWeight? weight = null, Brush? color = null, int lines = 1)
    {
        var t = new TextBlock { Text = s, FontSize = size, FontWeight = weight ?? FontWeights.Normal, Foreground = color ?? Text, FontFamily = size >= 20 ? large : letters, TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        if (lines > 1) (t.LineHeight, t.MaxHeight) = (Math.Ceiling(size * 1.4), Math.Ceiling(size * 1.4) * lines);
        else if (lines == 0) t.LineHeight = Math.Ceiling(size * 1.4);
        return t;
    }
    public static class Sign { public const string Check = "\uE73E", Cross = "\uE711", Needs = "\uE783", Pause = "\uE769", Play = "\uE768", Stop = "\uE71A", Up = "\uE70E", Down = "\uE70D", Add = "\uE932", Line = "\uE700", Cursor = "\uE7C9", Home = "\uE80F", Settings = "\uE713", Lock = "\uE72E", Ready = "\uE9D5", Go = "\uE724", Work = "\uE895"; }
    /// <summary>A sign says nothing by itself to a screen reader, so the words beside it have to say it all.</summary>
    public static TextBlock Icon(string sign, double size, Brush color) => new Silent { Text = sign, FontSize = size, Foreground = color, FontFamily = signs, VerticalAlignment = VerticalAlignment.Center, TextAlignment = TextAlignment.Center };
    private sealed class Silent : TextBlock { protected override AutomationPeer? OnCreateAutomationPeer() => null; }

    /// <summary>The app's own sign, for the title bar and the taskbar.</summary>
    public static ImageSource? Mark { get; } = Load();
    private static BitmapFrame? Load()
    {
        try { return BitmapFrame.Create(new Uri(Path.Combine(AppContext.BaseDirectory, "understudy.ico")), BitmapCreateOptions.None, BitmapCacheOption.OnLoad); }
        catch (Exception e) when (e is IOException or NotSupportedException or UnauthorizedAccessException) { return null; }
    }

    public static StackPanel Row(double space, params UIElement?[] some) => Stack(Orientation.Horizontal, space, some);
    public static StackPanel Column(double space, params UIElement?[] some) => Stack(Orientation.Vertical, space, some);
    private static StackPanel Stack(Orientation o, double space, UIElement?[] some)
    {
        var p = new StackPanel { Orientation = o };
        foreach (var e in some.OfType<UIElement>())
        {
            if (p.Children.Count > 0 && e is FrameworkElement f) f.Margin = o == Orientation.Horizontal ? new(f.Margin.Left + space, f.Margin.Top, f.Margin.Right, f.Margin.Bottom) : new(f.Margin.Left, f.Margin.Top + space, f.Margin.Right, f.Margin.Bottom);
            p.Children.Add(e);
        }
        return p;
    }
    /// <summary>The first takes all the room that the others leave.</summary>
    public static DockPanel Between(UIElement wide, double space, params UIElement?[] right)
    {
        var p = new DockPanel { LastChildFill = true };
        foreach (var e in right.OfType<FrameworkElement>().Reverse()) { DockPanel.SetDock(e, Dock.Right); e.Margin = new(e.Margin.Left + space, e.Margin.Top, e.Margin.Right, e.Margin.Bottom); p.Children.Add(e); }
        p.Children.Add(wide);
        return p;
    }
    public static Border Rule() => new() { Height = 1, Background = Line, SnapsToDevicePixels = true };
    public static T Named<T>(this T e, string name, string help = "") where T : DependencyObject { AutomationProperties.SetName(e, name); if (help != "") AutomationProperties.SetHelpText(e, help); return e; }
}

internal enum Kind { Soft, Main, Bare }

/// <summary>Every button here. One that says yes to something only takes the user's own hand.</summary>
internal sealed class Knob : Button
{
    private static readonly ControlTemplate shape = (ControlTemplate)XamlReader.Parse("""
        <ControlTemplate TargetType="Button" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <Grid SnapsToDevicePixels="True">
            <Border x:Name="back" CornerRadius="7" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center" RecognizesAccessKey="False" />
            </Border>
            <Border x:Name="ring" CornerRadius="9" BorderThickness="2" BorderBrush="{TemplateBinding BorderBrush}" Margin="-3" Opacity="0" IsHitTestVisible="False" />
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="back" Property="Opacity" Value="0.82" /></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="back" Property="Opacity" Value="0.65" /></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="back" Property="Opacity" Value="0.45" /></Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ring" Property="Opacity" Value="1" /></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """);
    private readonly Action run;
    private bool isHeld;
    private double ready;
    /// <summary>Agrees to something. Then a program can't press it, and no click that was on its way when it came counts.</summary>
    public bool IsYes { get; init; }
    /// <summary>Allows something from now on: only the user's own hand, but at once.</summary>
    public bool Gives { get; init; }
    private bool NeedsHand => IsYes || Gives;
    internal static Guard? Guard { get; set; }

    public Knob(string title, Kind kind, Action run, string? sign = null, double height = 32, double size = 14)
    {
        this.run = run;
        Template = shape;
        (Height, MinWidth, Padding) = (height, height, sign == null ? new(14, 0, 14, 1) : new(0));
        (Background, Foreground) = kind switch { Kind.Main => (Look.Strong, Look.StrongText), Kind.Soft => (Look.Button, Look.Text), _ => (Brushes.Transparent, Look.Grey) };
        Content = sign == null ? Look.Label(title, size, FontWeights.SemiBold, Foreground) : Look.Icon(sign, size - 1, Foreground);
        if (sign != null) (Width, ToolTip) = (height, title);
        (VerticalAlignment, HorizontalContentAlignment, FocusVisualStyle, Cursor, BorderBrush) = (VerticalAlignment.Center, HorizontalAlignment.Center, null, Cursors.Arrow, Look.Blue);
        this.Named(title);
        Loaded += (_, _) => { if (NeedsHand) AutomationProperties.SetHelpText(this, "Only your own mouse or keyboard can press this"); };
    }
    /// <summary>It has just come up, or it was somewhere else a moment ago.</summary>
    public void Hold() => (ready, isHeld) = (Awake.Now + 0.7, false);
    /// <summary>It doesn't work yet.</summary>
    internal bool IsWaiting => Awake.Now < ready;
    private bool IsByHand => PresentationSource.FromVisual(this) is HwndSource s && Guard?.IsByHand(s.Handle) == true;
    private void Begin() => isHeld = !NeedsHand || Awake.Now >= ready && IsByHand;
    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e) { Begin(); base.OnMouseLeftButtonDown(e); }
    protected override void OnKeyDown(KeyEventArgs e) { if (!e.IsRepeat) Begin(); base.OnKeyDown(e); }
    protected override void OnClick()
    {
        if (NeedsHand && !(isHeld && IsByHand)) return;
        isHeld = false;
        base.OnClick();
        run();
    }
    /// <summary>The same by a key somewhere else, such as Enter in the field beside it.</summary>
    public void Press() { if (!NeedsHand || IsByHand) run(); }
    protected override AutomationPeer OnCreateAutomationPeer() => NeedsHand ? new ByHand(this) : base.OnCreateAutomationPeer();
    /// <summary>What a screen reader hears of it. It offers no way to press it, because any program could use that way too.</summary>
    private sealed class ByHand(Knob k) : ButtonAutomationPeer(k) { public override object? GetPattern(PatternInterface p) => p == PatternInterface.Invoke ? null : base.GetPattern(p); }
}

/// <summary>Where each yes in a window is on the screen. One that has just come up, or was somewhere else a moment ago, waits before it works: the second click of two was meant for what was there before.</summary>
internal sealed class YesPlaces
{
    private Dictionary<Knob, Point> places = [];
    /// <summary>After everything in there has got its place.</summary>
    public void Settle(FrameworkElement all)
    {
        all.UpdateLayout();
        Dictionary<Knob, Point> now = [];
        foreach (var k in Knobs(all).Where(k => k.IsYes && k.IsVisible))
        {
            var p = k.PointToScreen(new(0, 0));
            // Where it was last seen to be, so that many small moves count as one large one.
            if (places.TryGetValue(k, out var was) && Math.Abs(was.X - p.X) <= 1 && Math.Abs(was.Y - p.Y) <= 1) { now[k] = was; continue; }
            now[k] = p;
            k.Hold();
        }
        places = now;
    }
    /// <summary>None of them counts as seen any more.</summary>
    public void Forget() => places = [];
    public static IEnumerable<Knob> Knobs(DependencyObject o)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++)
        {
            var c = VisualTreeHelper.GetChild(o, i);
            if (c is Knob k) yield return k; else foreach (var x in Knobs(c)) yield return x;
        }
    }
}

/// <summary>Work that goes on. It moves by a step with everything that happens, and never by itself, so it costs nothing.</summary>
internal sealed class Ring : FrameworkElement
{
    private readonly double size;
    private readonly int steps;
    private readonly Brush color;
    public Ring(double size, int steps = 0, Brush? color = null) => (this.size, this.steps, this.color, Width, Height, VerticalAlignment) = (size, steps, color ?? Look.Blue, size, size, VerticalAlignment.Center);
    protected override void OnRender(DrawingContext d)
    {
        const double thick = 2;
        double r = size / 2 - thick / 2, from = steps * 45 % 360;
        Point at(double a) => new(size / 2 + r * Math.Cos(a * Math.PI / 180), size / 2 + r * Math.Sin(a * Math.PI / 180));
        d.DrawEllipse(null, new(Look.Line, thick), new(size / 2, size / 2), r, r);
        var g = new StreamGeometry();
        using (var c = g.Open()) { c.BeginFigure(at(from), false, false); c.ArcTo(at(from + 250), new(r, r), 0, true, SweepDirection.Clockwise, true, false); }
        d.DrawGeometry(null, new(color, thick) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round }, g);
    }
}
/// <summary>A part that is pressed as a whole.</summary>
internal sealed class Plate : Button
{
    private static readonly ControlTemplate shape = (ControlTemplate)XamlReader.Parse("""
        <ControlTemplate TargetType="Button" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <Border x:Name="ring" Background="Transparent" CornerRadius="7" BorderThickness="2" BorderBrush="Transparent"><ContentPresenter /></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ring" Property="BorderBrush" Value="{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}" /></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """);
    public Plate(UIElement inside, Action run)
    {
        (Template, Content, FocusVisualStyle, BorderBrush) = (shape, inside, null, Look.Blue);
        Click += (_, _) => run();
    }
}
