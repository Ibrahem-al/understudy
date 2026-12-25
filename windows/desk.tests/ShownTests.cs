using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Understudy.Shown;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.UI.Accessibility;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Tests;

using Knob = Understudy.Shown.Knob;

/// <summary>The pill, the box and the window, with tasks that are only made up. Nothing of the app runs behind them.</summary>
public class ShownTests : Real
{
    /// <summary>Colours and windows belong to one thread for as long as the program runs.</summary>
    private static readonly Lazy<Dispatcher> home = new(() =>
    {
        var ready = new TaskCompletionSource<Dispatcher>();
        var t = new Thread(() =>
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            ready.SetResult(app.Dispatcher);
            app.Run();
        }) { IsBackground = true, Name = "shown" };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        return ready.Task.Result;
    });
    private static void Shown(Func<Task> what)
    {
        Go(() => Task.CompletedTask);
        ExceptionDispatchInfo? bad = null;
        home.Value.InvokeAsync(async () => { try { await what().WaitAsync(TimeSpan.FromSeconds(60)); } catch (Exception e) { bad = ExceptionDispatchInfo.Capture(e); } }).Task.Unwrap().Wait();
        bad?.Throw();
    }
    private static void Dress(bool isDark) { Look.Fixed = isDark; Look.Follow(); Application.Current.ThemeMode = isDark ? ThemeMode.Dark : ThemeMode.Light; }
    /// <summary>What is on the screen there, with a little around it.</summary>
    private async Task Shot(string name, Window w)
    {
        await Task.Delay(400);
        var f = Win.Frame(Win.H(new WindowInteropHelper(w).Handle));
        // All of it is drawn: along its right edge there is only its ground, which is hardly clear.
        bool isDrawn()
        {
            var strip = new FormatConvertedBitmap(Pictures.Screen(new(f.Right - 12, f.Y, 1, f.Height)), PixelFormats.Bgra32, null, 0);
            var p = new byte[strip.PixelHeight * 4];
            strip.CopyPixels(p, 4, 0);
            var c = Look.Ground.Color;
            return p.Chunk(4).Count(x => Math.Abs(x[0] - c.B) < 40 && Math.Abs(x[1] - c.G) < 40 && Math.Abs(x[2] - c.R) < 40) > strip.PixelHeight * 0.6;
        }
        var isThere = await Until(() => Task.FromResult(isDrawn()));
        Shots.Screen(name, new(f.X - 24, f.Y - 24, f.Width + 48, f.Height + 48));
        Expect(isThere, $"{name} shows something else there");
    }
    private static readonly Card ask = new(CardKind.Ask, "OK to go on?", "Send the message “See you at nine” to the hiking club?", "Allow click [12 button “Send”] on mail.example.") { Buttons = [new("Allow", new(Tap.Yes, 1), true), new("Don’t allow", new(Tap.No, 1))] },
        good = new(CardKind.Good, "find out what a pen costs at shop.example", "The cheapest pen is 5 dollars.") { Buttons = [new("Copy", new(Tap.Copy, 2)), new("Open page", new(Tap.Page, 2)), new("", new(Tap.Dismiss, 2))] },
        turn = new(CardKind.Screen, "Claude is using your screen", "testing the race track in Roblox Studio") { Buttons = [new("Stop", new(Tap.TakeBack))] },
        quiet = new(CardKind.Hidden, "Understudy is working", "find a table for four · reading a page") { Count = 2 };

    [Fact] public void ThePill() => Shown(async () =>
    {
        foreach (var isDark in new[] { true, false })
        {
            Dress(isDark);
            var (look, front) = (isDark ? "dark" : "light", Win.Front);
            var p = new Pill();
            try
            {
                p.Show([quiet]);
                await Shot($"pill-quiet-{look}.png", p);
                Expect(p.Frame is { } small && small.Width < 160 && small.Height < 60, $"{p.Frame}");
                p.Show([ask]);
                await Shot($"pill-question-{look}.png", p);
                Expect(p.Frame is { } f && Math.Abs(f.MidX - SystemParameters.PrimaryScreenWidth / 2 * Scale(p)) < 3, $"{p.Frame}");
                p.Show([turn, good]);
                await Shot($"pill-turn-result-{look}.png", p);
                p.Show([new(CardKind.Bad, "write a poem about every single city", string.Concat(Enumerable.Repeat("Here is one more line of a very long answer, and it goes on for quite a while. ", 60))) { Buttons = [new("Copy", new(Tap.Copy, 2)), new("", new(Tap.Dismiss, 2))] }]);
                await Shot($"pill-long-{look}.png", p);
                Expect(p.Frame is { } l && l.Bottom <= SystemParameters.PrimaryScreenHeight * Scale(p), $"{p.Frame}");
                p.Show([ask with { Picture = Picture() }, new(CardKind.Waits, "Waits for your answer", "x") { Count = 1 }]);
                await Shot($"pill-picture-{look}.png", p);
                // It never takes the keyboard.
                Expect(Win.Front != Win.H(new WindowInteropHelper(p).Handle) && (front.IsNull || Win.Front == front), Win.Title(Win.Front));
                p.Show([]);
                Expect(!p.IsVisible);
            }
            finally { p.Hide(); p.Close(); }
        }
    });
    private static double Scale(Visual v) => VisualTreeHelper.GetDpi(v).DpiScaleX;
    private static byte[] Picture()
    {
        var v = new DrawingVisual();
        using (var d = v.RenderOpen()) { d.DrawRectangle(Brushes.White, null, new(0, 0, 356, 252)); d.DrawRectangle(Brushes.RoyalBlue, null, new(120, 160, 120, 40)); d.DrawRectangle(null, new(Brushes.Red, 4), new(114, 154, 132, 52)); }
        var t = new RenderTargetBitmap(356, 252, 96, 96, PixelFormats.Pbgra32);
        t.Render(v);
        return Pictures.Png(t);
    }

    /// <summary>What can be pressed in a window of ours.</summary>
    private static Knob The(DependencyObject o, string name) => YesPlaces.Knobs(o).First(k => AutomationProperties.GetName(k) == name);
    private static async Task ClickOn(FrameworkElement e)
    {
        var p = e.PointToScreen(new(e.ActualWidth / 2, e.ActualHeight / 2));
        Send.Click(p.X, p.Y, 1, false);
        await Task.Delay(300);
    }
    /// <summary>Only the user's own hand says yes. Not a click that a program sends, not Enter that a program sends, and not what windows offer to screen readers.</summary>
    [Fact] public void NoProgramCanSayYes() => Shown(async () =>
    {
        Dress(true);
        using var guard = Knob.Guard = new Guard(SynchronizationContext.Current!);
        guard.Listen(true);
        List<Tag> pressed = [];
        var p = new Pill { Pressed = pressed.Add };
        try
        {
            p.Show([ask]);
            await Task.Delay(1200);
            Knob yes = The(p, "Allow"), no = The(p, "Don’t allow");
            await ClickOn(yes);
            Expect(pressed.Count == 0, "a click from a program said yes");
            p.TakeKeyboard();
            yes.Focus();
            await Send.Press("enter", 0, () => { });
            await Send.Press("space", 0, () => { });
            await Task.Delay(300);
            Expect(pressed.Count == 0, "a key from a program said yes");
            Expect(UIElementAutomationPeer.CreatePeerForElement(yes).GetPattern(PatternInterface.Invoke) == null);
            Expect(UIElementAutomationPeer.CreatePeerForElement(no).GetPattern(PatternInterface.Invoke) != null);
            // The same through another program's eyes.
            var h = Win.H(new WindowInteropHelper(p).Handle);
            var there = await Eyes.Shared.Do(() => Eyes.Node(Eyes.Shared.Whole(h), false));
            IUIAutomationElement its(string name) => (IUIAutomationElement)there.All().First(n => n.Type == Node.Button && n.Name == name).Handle!;
            var (canYes, canNo) = await Eyes.Shared.Do(() => (Understudy.Windows.Reach.Has<IUIAutomationInvokePattern>(its("Allow"), UIA_PATTERN_ID.UIA_InvokePatternId) != null, Understudy.Windows.Reach.Has<IUIAutomationInvokePattern>(its("Don’t allow"), UIA_PATTERN_ID.UIA_InvokePatternId) != null));
            Expect(!canYes && canNo, $"{canYes} {canNo}");
            // The older way says of every button that it can be pressed. With this one nothing comes of it.
            await Eyes.Shared.Do(() => { try { Understudy.Windows.Reach.Has<IUIAutomationLegacyIAccessiblePattern>(its("Allow"), UIA_PATTERN_ID.UIA_LegacyIAccessiblePatternId)?.DoDefaultAction(); } catch (Exception e) when (e is COMException or InvalidOperationException or NotImplementedException) { } });
            await Task.Delay(300);
            Expect(pressed.Count == 0, "the older way for screen readers said yes");
            // A message that somebody only puts into our line has no source.
            var at = yes.TranslatePoint(new(yes.ActualWidth / 2, yes.ActualHeight / 2), p);
            var l = (nint)((int)(at.Y * Scale(p)) << 16 | (int)(at.X * Scale(p)));
            PInvoke.PostMessage(h, PInvoke.WM_LBUTTONDOWN, 1, l);
            PInvoke.PostMessage(h, PInvoke.WM_LBUTTONUP, 0, l);
            await Task.Delay(300);
            Expect(pressed.Count == 0, "a message that was put in line said yes");
            // No may be said by anybody.
            await ClickOn(no);
            Expect(pressed is [{ Tap: Tap.No }], string.Join(' ', pressed));
            // And nobody else moves it, so that no button gets under the user's mouse.
            var f = p.Frame;
            PInvoke.SetWindowPos(h, default, 5, 300, 200, 100, 0);
            await Task.Delay(100);
            Expect(p.Frame == f, $"{f} {p.Frame}");
        }
        finally { p.Hide(); p.Close(); Knob.Guard = null; }
    });
    /// <summary>A finger that a program makes up, as Windows lets it.</summary>
    private static class Finger
    {
        [StructLayout(LayoutKind.Sequential)] private struct Contact
        {
            public int Type; public uint Id, Frame, Flags; public nint Device, Target; public int X, Y, HimetricX, HimetricY, RawX, RawY, RawHimetricX, RawHimetricY; public uint Time, History; public int Input; public uint Keys; public ulong Counter; public int Change, None;
            public uint TouchFlags, Mask; public int Left, Top, Right, Bottom, RawLeft, RawTop, RawRight, RawBottom; public uint Orientation, Pressure;
        }
        [DllImport("user32.dll", SetLastError = true)] private static extern bool InitializeTouchInjection(uint count, uint feedback);
        [DllImport("user32.dll", SetLastError = true)] private static extern bool InjectTouchInput(uint count, [In] Contact[] all);
        private static readonly Lazy<bool> isReady = new(() => InitializeTouchInjection(1, 3));
        /// <summary>Null when it was sent, otherwise Windows's number for why not.</summary>
        public static async Task<int?> Tap(FrameworkElement e)
        {
            if (!isReady.Value) return Marshal.GetLastWin32Error();
            var p = e.PointToScreen(new(e.ActualWidth / 2, e.ActualHeight / 2));
            var (x, y) = ((int)p.X, (int)p.Y);
            foreach (var flags in new uint[] { 0x10006, 0x20006, 0x40000 }) // down, still there, up
            {
                if (!InjectTouchInput(1, [new() { Type = 2, Flags = flags, X = x, Y = y, Mask = 7, Left = x - 2, Top = y - 2, Right = x + 2, Bottom = y + 2, Orientation = 90, Pressure = 32000 }])) return Marshal.GetLastWin32Error();
                await Task.Delay(60);
            }
            await Task.Delay(600);
            return null;
        }
    }
    /// <summary>A finger that a program makes up doesn't say yes either. It can say no, which shows that it gets there.</summary>
    [Fact] public void NoMadeUpFingerCanSayYes() => Shown(async () =>
    {
        Dress(true);
        using var guard = Knob.Guard = new Guard(SynchronizationContext.Current!);
        guard.Listen(true);
        List<Tag> pressed = [];
        List<string> came = [];
        var p = new Pill { Pressed = pressed.Add };
        void note(string what) { PInvoke.GetCurrentInputMessageSource(out var s); came.Add($"{what}: {s.deviceType} {s.originId}"); }
        p.PreviewTouchDown += (_, _) => note("touch");
        p.PreviewStylusDown += (_, _) => note("stylus");
        p.PreviewMouseLeftButtonDown += (_, _) => note("mouse");
        try
        {
            p.Show([ask]);
            await Task.Delay(1200);
            var no = await Finger.Tap(The(p, "Allow"));
            Shots.Note($"a made-up finger: {(no == null ? "sent" : $"not sent, {no}")}; {string.Join(", ", came)}; pressed {string.Join(' ', pressed)}");
            Expect(pressed.Count == 0, "a made-up finger said yes");
            if (no != null) return; // this Windows has none
            await Finger.Tap(The(p, "Don’t allow"));
            Shots.Note($"and on the other button: {string.Join(", ", came)}; pressed {string.Join(' ', pressed)}");
            Expect(pressed is [{ Tap: Tap.No }], $"{string.Join(", ", came)} | {string.Join(' ', pressed)}");
        }
        finally { p.Hide(); p.Close(); Knob.Guard = null; }
    });
    /// <summary>Two questions, and the first one goes: the second moves up to where the first "Allow" was. It waits then, so the second click of two doesn't answer it. The same when the window comes to the front.</summary>
    [Fact] public void TheWindowWaitsBeforeAYes() => Shown(async () =>
    {
        Dress(true);
        IReadOnlyList<Card> asks = [ask, ask with { Text = "Delete the page “Old tents”?", Buttons = [new("Allow", new(Tap.Yes, 2), true), new("Don’t allow", new(Tap.No, 2))] }];
        var w = new MainWindow { Make = _ => new("Things need you") { Asks = asks, Parts = [new("Now", [Pages.Line(new(1, "find a table for four", "paused", JobState.Paused, true)), .. Enumerable.Range(2, 14).Select(i => Pages.Line(new(i, $"compare tent number {i}", "reading a page", JobState.Working, true)))])] } };
        var other = new Window { Title = "Other", Width = 300, Height = 200, Left = 20, Top = 500 };
        List<Knob> all() => [.. YesPlaces.Knobs(w).Where(k => k.IsYes)];
        async Task ready() => Expect(await Until(() => Task.FromResult(all().All(k => !k.IsWaiting)), 3), "they still wait");
        try
        {
            w.Come();
            Expect(all() is { Count: 3 } n && n.All(k => k.IsWaiting), $"{all().Count}");
            await Win.ComeForward(Win.H(new WindowInteropHelper(w).Handle));
            await ready();
            // Something else changes, and nothing has moved.
            w.Draw();
            Expect(all().All(k => !k.IsWaiting));
            var second = all()[1];
            var was = all()[0].PointToScreen(new(0, 0));
            asks = [asks[1]];
            w.Draw();
            Expect(all()[0] == second && Math.Abs(second.PointToScreen(new(0, 0)).Y - was.Y) < 2, $"{was} {second.PointToScreen(new(0, 0))}");
            Expect(all() is { Count: 2 } left && left.All(k => k.IsWaiting), "one has moved and works at once");
            await ready();
            other.Show();
            await Win.ComeForward(Win.H(new WindowInteropHelper(other).Handle));
            Expect(await Until(() => Task.FromResult(!w.IsActive)));
            await Win.ComeForward(Win.H(new WindowInteropHelper(w).Handle));
            Expect(await Until(() => Task.FromResult(w.IsActive)) && all().All(k => k.IsWaiting), "it came to the front and works at once");
            // Another program moves it or makes it larger, or it is scrolled: each time something else lies under the mouse.
            var h = Win.H(new WindowInteropHelper(w).Handle);
            var f = Win.Frame(h);
            var list = Inside<ScrollViewer>(w).First();
            foreach (var (how, what) in new (string, Action)[]
            {
                ("moved", () => PInvoke.SetWindowPos(h, default, (int)f.X + 60, (int)f.Y + 30, 0, 0, SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOZORDER | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE)),
                ("made smaller", () => PInvoke.SetWindowPos(h, default, 0, 0, (int)f.Width - 80, (int)(450 * Scale(w)), SET_WINDOW_POS_FLAGS.SWP_NOMOVE | SET_WINDOW_POS_FLAGS.SWP_NOZORDER | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE)),
                ("scrolled", () => list.ScrollToVerticalOffset(12)),
            })
            {
                await ready();
                what();
                Expect(await Until(() => Task.FromResult(all().All(k => k.IsWaiting)), 0.6), $"it was {how} and works at once");
            }
            Expect(list.VerticalOffset > 0, "there was nothing to scroll");
        }
        finally { other.Close(); w.Hide(); }
    });
    private static IEnumerable<T> Inside<T>(DependencyObject o) where T : DependencyObject => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => c is T t ? [t] : Inside<T>(c));
    private static readonly List<TaskLine> lines = [new(1, "find a table for four on Friday evening", "reading a page", JobState.Working, true), new(2, "compare the three tents", "waiting for your answer", JobState.Asking, true), new(3, "export the race track as a file", "Claude, for Roblox Studio on your screen: next in line", JobState.Waiting, false, false, true, true), new(4, "write to the hiking club", "number 2 in line", JobState.Paused, true, true, false, true)];
    [Fact] public void TheBox() => Shown(async () =>
    {
        using var guard = Knob.Guard = new Guard(SynchronizationContext.Current!);
        guard.Listen(true);
        var before = new Window { Title = "Before", Width = 300, Height = 200, Left = 20, Top = 500 };
        before.Show();
        await Win.ComeForward(Win.H(new WindowInteropHelper(before).Handle));
        foreach (var isDark in new[] { true, false })
        {
            Dress(isDark);
            List<string> entered = [];
            var look = isDark ? "dark" : "light";
            var b = new Entry { Entered = (s, i) => entered.Add($"{s}|{i}"), Earlier = () => ["the newest", "an older one"] };
            var p = new Pill();
            try
            {
                b.Open();
                await Shot($"box-empty-{look}.png", b);
                Expect(b.IsActive, "it has the keyboard");
                b.Lines = () => lines;
                b.Update();
                await Send.Type("when does the last train leave? Grüße 你好", _ => { });
                Expect(await Until(() => Task.FromResult(b.Text == "when does the last train leave? Grüße 你好")), b.Text);
                await Shot($"box-tasks-{look}.png", b);
                p.Show([ask], b.Frame);
                await Shot($"box-question-{look}.png", p);
                Expect(p.Frame is { } f && b.Frame is { } g && f.Y >= g.Bottom, $"{b.Frame} {p.Frame}");
                p.Show([]);
                // Enter that a program sends starts nothing, and what was typed is still there.
                await Send.Press("enter", 0, () => { });
                await Task.Delay(300);
                Expect(entered.Count == 0 && b.Text != "" && b.IsVisible, string.Join(' ', entered));
                await Shot($"box-refused-{look}.png", b);
                b.Text = "";
                await Send.Press("up", 0, () => { });
                await Send.Press("up", 0, () => { });
                await Task.Delay(200);
                Expect(b.Text == "an older one", b.Text);
                await Send.Press("escape", 0, () => { });
                Expect(await Until(() => Task.FromResult(!b.IsVisible && before.IsActive)), $"{b.IsVisible} {Win.Title(Win.Front)}");
                Expect(b.Text == "an older one", "what was typed stays");
            }
            finally { p.Hide(); p.Close(); b.Hide(); }
        }
        before.Close();
        Knob.Guard = null;
    });
    [Fact] public void TheWindow() => Shown(async () =>
    {
        var ready = new Ready(false, true, "Google Chrome", true, true, false, false, "understudy");
        var folder = Path.Combine(Path.GetTempPath(), $"us-shown-{Guid.NewGuid()}");
        var pc = new Pc();
        var e = new Engine(pc, folder, (_, _) => new PretendClaude(PretendClaude.Call(("done", """{"success":true,"answer":"The last train leaves at 23:40 from platform 4.\nThe one before that at 22:10."}"""))).Client());
        try
        {
            var id = e.Desk.Add("when does the last train leave?", "You", true, background: true).Id;
            Expect(await Until(() => Task.FromResult(e.Desk.Job(id)!.IsOver), 20), $"{e.Desk.Job(id)}");
            e.Desk.Add("write to the hiking club that the tour is on Saturday", "You", true, later: true);
            e.Desk.Add("export the race track as a file", "Claude", false, owner: "c", place: Place.Studio, after: id);
            var asked = e.Desk.AskAlone(Asks.Help, "Claude", "Please sign in to the shop, then I can go on.", "", owner: "c");
            foreach (var isDark in new[] { true, false })
            {
                Dress(isDark);
                var look = isDark ? "dark" : "light";
                List<PageAct> pressed = [];
                var w = new MainWindow { Make = s => s switch { Section.Home => e.Home(), Section.Access => e.Access(), Section.Check => e.Check(ready), _ => e.Options(ready) }, Pressed = (a, _) => pressed.Add(a) };
                foreach (var s in Enum.GetValues<Section>())
                {
                    w.Open(s);
                    w.Come();
                    await Win.ComeForward(Win.H(new WindowInteropHelper(w).Handle));
                    await Shot($"window-{s}-{look}.png".ToLowerInvariant(), w);
                }
                // The list opens, and allowing more from now on takes the user's own hand too.
                using var guard = Knob.Guard = new Guard(SynchronizationContext.Current!);
                w.Open(Section.Access);
                w.UpdateLayout();
                // The mouse is still where it was in the round before, and what lies under it now is only known a moment later.
                await Task.Delay(200);
                await ClickOn(The(w, "Ask each time"));
                static bool isListed() => PresentationSource.CurrentSources.OfType<HwndSource>().Any(x => x.RootVisual is FrameworkElement { IsVisible: true } r && r.GetType().Name == "PopupRoot");
                Expect(await Until(() => Task.FromResult(isListed())), $"no list, {Win.Title(Win.Front)}");
                await Shot($"window-list-{look}.png", w);
                await Send.Press("down", 0, () => { });
                await Send.Press("enter", 0, () => { });
                await Task.Delay(200);
                Expect(pressed.Count == 0, string.Join(' ', pressed));
                await Send.Press("escape", 0, () => { });
                Expect(await Until(() => Task.FromResult(!isListed())), "the list is still open");
                Expect(w.IsVisible, "that has closed the window too");
                w.Hide();
                Knob.Guard = null;
            }
            e.Desk.Answer(e.Desk.Questions[0].Id, false);
            await asked;
        }
        finally { e.ShutDown(); pc.Dispose(); Directory.Delete(folder, true); }
    });
}
