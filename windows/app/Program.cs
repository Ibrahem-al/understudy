using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Understudy.Windows;
using Windows.Win32;

namespace Understudy.Shown;

internal static class Program
{
    /// <summary>With <c>--window</c>, as from the Start menu, its window opens. Started by a command or at sign-in, only the sign beside the clock shows.</summary>
    [STAThread]
    private static int Main(string[] args)
    {
        var isSeen = args.Contains("--window");
        Door.Install();
        if (!Wire.TakesOver().GetAwaiter().GetResult()) { if (isSeen) Ears.WakeOther(); return 0; }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Trouble.Keep();
        app.DispatcherUnhandledException += (_, e) => { Trouble.Write(e.Exception); e.Handled = true; };
        app.Startup += (_, _) =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            var c = new Controller();
            app.Exit += (_, _) => c.Dispose();
            c.Start(isSeen);
        };
        return app.Run();
    }
}

/// <summary>What went wrong, for whoever has to find out why. Only the kind of error and where in the program: messages could hold something of the user's.</summary>
internal static class Trouble
{
    private static readonly Lock gate = new();
    public static string File => Home.Path("log.txt");
    public static void Keep()
    {
        Later.Trouble = Write;
        AppDomain.CurrentDomain.UnhandledException += (_, e) => { if (e.ExceptionObject is Exception x) Write(x); };
        TaskScheduler.UnobservedTaskException += (_, e) => { Write(e.Exception); e.SetObserved(); };
    }
    public static void Write(Exception e)
    {
        lock (gate) try
        {
            if (new FileInfo(File) is { Exists: true, Length: > 200_000 }) System.IO.File.Move(File, Home.Path("log.old.txt"), true);
            System.IO.File.AppendAllText(File, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {Kinds(e)}\n{e.StackTrace}\n\n");
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
    }
    private static string Kinds(Exception? e) => e == null ? "" : $"{e.GetType().FullName} 0x{e.HResult:X8}{(e.InnerException is { } i ? " ← " + Kinds(i) : "")}";
}

/// <summary>Puts the engine, the box, the pill, the window and the sign beside the clock together.</summary>
internal sealed class Controller : IDisposable
{
    private readonly Pc pc = new();
    private readonly Engine engine;
    private readonly Guard guard;
    private readonly Ears ears = new();
    private readonly Pill pill;
    private readonly Entry entry;
    private readonly MainWindow window;
    private readonly Out come = new();
    /// <summary>Tasks that aren't over yet, to see when one ends.</summary>
    private HashSet<int> open;
    private readonly Dispatcher home = Dispatcher.CurrentDispatcher;
    private readonly DispatcherTimer minutes;
    private const int box = 1, back = 2;
    private bool isComing, hasPages, hasShortcut;
    private string browser = "";
    private bool isBrowserFine = true;

    public Controller()
    {
        Look.Follow();
        Application.Current.ThemeMode = Look.IsDark ? ThemeMode.Dark : ThemeMode.Light;
        guard = Knob.Guard = new Guard(SynchronizationContext.Current!);
        engine = new Engine(pc, Home.Folder, Connect());
        open = [.. engine.Desk.Jobs.Where(j => !j.IsOver).Select(j => j.Id)];
        (pill, entry, window) = (new(), new(), new());
        minutes = new(TimeSpan.FromMinutes(1), DispatcherPriority.Background, (_, _) => Soon(), home);
        engine.Desk.Changed = Soon;
        engine.Commands.Changed = Soon;

        pill.Pressed = Tapped;
        pill.Leaves = () => { if (entry.IsVisible) entry.Open(); else PInvoke.SetForegroundWindow(PInvoke.GetShellWindow()); };
        entry.Entered = async (text, task) => { try { await entry.HasLeft(); engine.Entered(text, task); } catch (Exception e) { Trouble.Write(e); } };
        entry.Opened = () => { come.Unfold(); Listen(); Quietly(engine.GetReady); };
        entry.WasClosed = come.Close;
        entry.Moved = Soon;
        entry.ToPill = pill.TakeKeyboard;
        entry.Lines = () => engine.Desk.Lines;
        entry.StopAll = engine.StopWork;
        // Newest first, each only once.
        entry.Earlier = () => [.. engine.Desk.Jobs.Where(j => j.ByUser).Reverse().Select(j => j.Goal).Distinct().Take(50)];
        entry.Pressed = (p, id) =>
        {
            var d = engine.Desk;
            switch (p)
            {
                // Places in line are counted among those that wait.
                case TaskRow.Press.Up or TaskRow.Press.Down when d.Waiting.FindIndex(j => j.Id == id) is >= 0 and var i: d.Move(id, i + 1 + (p == TaskRow.Press.Up ? -1 : 1)); break;
                case TaskRow.Press.Pause: d.Pause(id); break;
                case TaskRow.Press.Resume: d.Resume(id); break;
                case TaskRow.Press.Stop: d.Stop(id); break;
            }
        };
        window.Make = s => s switch { Section.Home => engine.Home(hasShortcut), Section.Access => engine.Access(), Section.Check => engine.Check(Facts), _ => engine.Options(Facts) };
        window.Pressed = Pressed;
        window.Tapped = Tapped;
        window.IsVisibleChanged += (_, _) => Listen();

        guard.Clicked += (x, y) =>
        {
            if (entry.Frame is { } e && e.Has(x, y) || pill.Frame is { } p && p.Has(x, y) || window.IsVisible && Win.Frame(Win.H(new WindowInteropHelper(window).Handle)).Has(x, y)) return;
            if (come.Click()) Soon();
        };
        ears.Clicked = () => entry.Toggle();
        ears.Menu = Menu;
        ears.Woken = () => { LookUp(); window.Open(window.IsVisible ? window.Now : First); window.Come(); };
        ears.Ending = engine.ShutDown;
        ears.Changed = () =>
        {
            var was = (Look.IsDark, Look.IsClear);
            Look.Follow();
            if (was != (Look.IsDark, Look.IsClear)) { Application.Current.ThemeMode = Look.IsDark ? ThemeMode.Dark : ThemeMode.Light; pill.Colour(); entry.Colour(); window.Colour(); }
            entry.Again();
            pill.Again();
            Soon();
        };
    }
    /// <summary>A test copy may have a stand-in for Claude, on this PC only. The real key is never there then.</summary>
    private static Func<string?, Purse, Claude>? Connect() =>
        Home.Test != null && Environment.GetEnvironmentVariable("UNDERSTUDY_TEST_API") is { } s && Uri.TryCreate(s, UriKind.Absolute, out var u) && u is { Scheme: "http", Host: "127.0.0.1" } ? (key, purse) => new Claude(key, purse, null, u) : null;

    public void Start(bool isSeen)
    {
        SetShortcut();
        ears.ShowSign();
        Wire.Serve(engine.Commands.Run);
        pc.Programs.Read(0).Go();
        LookUp();
        Update();
        if (engine.Desk.CutOff.Count > 0) { come.Add(Out.CutOff); Soon(); Hide(Out.CutOff, 60).Go(); }
        if (isSeen) { window.Open(First); window.Come(); }
    }
    /// <summary>What the window opens with. In the beginning there is something to set up.</summary>
    private Section First => engine.Desk.Jobs.Count == 0 && pc.Key() == null ? Section.Check : window.Now;
    private void SetShortcut() => hasShortcut = ears.Listen(box, engine.Settings.Shortcut, entry.Toggle);
    /// <summary>What the page "Ready?" says. Looked up when it opens, because it takes a moment.</summary>
    private void LookUp()
    {
        (browser, isBrowserFine) = Browsers.Theirs();
        hasPages = HiddenPage.IsThere;
    }
    private Ready Facts => new(pc.Key() != null, hasShortcut, browser, isBrowserFine, hasPages, Win.IsAdmin, Startup.IsOn, new Client((_, _, _) => null!, () => { }, new("", "", false), Door.Command).Command);

    // MARK: What shows

    /// <summary>Several things that change at the same moment are drawn once.</summary>
    private void Soon()
    {
        if (isComing) return;
        isComing = true;
        home.BeginInvoke(() => { isComing = false; Update(); }, DispatcherPriority.Normal);
    }
    private void Update()
    {
        foreach (var j in engine.Desk.Jobs)
        {
            if (!j.IsOver) open.Add(j.Id);
            else if (open.Remove(j.Id) && j.State != JobState.Stopped && j.ByUser)
            {
                come.Add(j.Id);
                if (j.Background != true) Hide(j.Id, (j.Opened ? 5 : 15) + j.Answer.Length / 12.0).Go();
            }
        }
        var cards = come.Arrange(engine.Cards(come.Results), engine.Waiting);
        if (entry.IsVisible) entry.Update();
        pill.Show(cards, entry.Frame);
        window.Draw();
        engine.WatchScreen();
        // One key takes the screen back, as long as somebody has it.
        var isGiven = engine.Desk.Turn != null || engine.Desk.IsScreenOpen;
        if (isGiven != ears.Has(back)) { if (isGiven) ears.Listen(back, Shortcuts.TakeBack, engine.TakeBack); else ears.Drop(back); }
        minutes.IsEnabled = window.IsVisible || engine.Desk.OpenUntil != null;
        var n = engine.Desk.Lines.Count;
        ears.Say(engine.Waiting.Count > 0 ? $"{Home.Name}: something waits for you" : n > 0 ? $"{Home.Name}: {n} {(n == 1 ? "task" : "tasks")}" : Home.Name);
        Listen();
    }
    /// <summary>To the mouse and the keyboard, only while something can be answered or closed by them.</summary>
    private void Listen() => guard.Listen(entry.IsVisible || window.IsVisible || pill.Cards.Any(c => c.GoesAway || c.Buttons.Any(b => b.IsYes)));
    /// <summary>Results go by themselves when there was time to read them, and not while the mouse is on them.</summary>
    private async Task Hide(int id, double seconds)
    {
        for (; ; seconds = 5)
        {
            await Task.Delay(TimeSpan.FromSeconds(seconds));
            if (!come.Results.Contains(id)) return;
            if (!pill.HasMouse) { come.Drop(id); Soon(); return; }
        }
    }

    // MARK: What the user presses

    private void Tapped(Tag t)
    {
        switch (t.Tap)
        {
            case Tap.Copy: if (engine.Desk.Job(t.Id) is { } j) { Copy(j.Answer); come.Close(); } break;
            // All that came out, and nothing older after it.
            case Tap.Dismiss: come.Close(); break;
            case Tap.Unfold: if (pill.Cards.Any(c => c.Kind is CardKind.Waits or CardKind.Held)) come.Unfold(); else entry.Open(); break;
            case Tap.Page or Tap.Further or Tap.FurtherCutOff: engine.Press(t); come.Drop(t.Id); break;
            default: engine.Press(t); break;
        }
        Soon();
    }
    private void Pressed(PageAct a, string typed)
    {
        switch (a.Do)
        {
            case Do.Card when a.Tag is { Tap: Tap.Copy } t: if (engine.Desk.Job(t.Id) is { } j) Copy(j.Answer); break;
            case Do.Shortcut: engine.Settings = engine.Settings with { Shortcut = a.Text }; SetShortcut(); break;
            case Do.AtLogin: Startup.Set(a.Id == 1); break;
            case Do.Key when a.Id == 1: Key(typed).Go(); break;
            case Do.Key: if (Vault.Write(null)) engine.ForgetKey(); break;
            case Do.CheckKey: Check().Go(); break;
            case Do.KeyPage: pc.InBrowser(new("https://platform.claude.com/settings/keys")).Go(); break;
            case Do.Connect: Copy(Pages.Connect(a.Text, Facts.Command)); break;
            case Do.Look: window.Open(Section.Settings); break;
            default: engine.Press(a); break;
        }
        Soon();
    }
    private async Task Key(string pasted)
    {
        if (await engine.TakeKey(pasted, k => Vault.Write(k)) is { } key) Quietly(() => { if (Clipboard.ContainsText() && Claude.Cleaned(Clipboard.GetText()) == key) Clipboard.Clear(); });
        Soon();
    }
    private async Task Check() { await engine.CheckKey(); Soon(); }
    private static void Copy(string s) { try { Clipboard.SetText(s); } catch (System.Runtime.InteropServices.COMException) { } } // another program has it open
    private static void Quietly(Action a) { try { a(); } catch (Exception e) { Trouble.Write(e); } }

    private void Menu()
    {
        MenuItem item(string title, Action run, string key = "") { var m = new MenuItem { Header = title.Replace("_", "__"), InputGestureText = key }; m.Click += (_, _) => run(); return m; }
        var menu = new ContextMenu { Placement = System.Windows.Controls.Primitives.PlacementMode.MousePoint };
        menu.Items.Add(item($"Open {Home.Name}", ears.Woken));
        menu.Items.Add(item("New task…", entry.Open, hasShortcut ? Shortcuts.Shown(engine.Settings.Shortcut) : ""));
        menu.Items.Add(new Separator());
        if (engine.Desk.Turn != null || engine.Desk.IsScreenOpen) menu.Items.Add(item("Take my screen back", engine.TakeBack, ears.Has(back) ? Shortcuts.Shown(Shortcuts.TakeBack) : ""));
        var stop = item("Stop everything", engine.StopAll);
        stop.IsEnabled = engine.Desk.Lines.Count > 0 || engine.Commands.Busy.Count > 0 || engine.Desk.Turn != null;
        menu.Items.Add(stop);
        menu.Items.Add(new Separator());
        menu.Items.Add(item($"Quit {Home.Name}", () => Application.Current.Shutdown()));
        menu.IsOpen = true;
        // Only a window that has the keyboard notices a click elsewhere, and closes the menu then.
        if (PresentationSource.FromVisual(menu) is HwndSource s) PInvoke.SetForegroundWindow(Win.H(s.Handle));
    }
    public void Dispose()
    {
        engine.ShutDown();
        guard.Dispose();
        ears.Dispose();
        pc.Dispose();
    }
}

/// <summary>Whether the app starts when the user signs in to Windows. Off until they switch it on.</summary>
internal static class Startup
{
    private const string key = @"Software\Microsoft\Windows\CurrentVersion\Run", name = "Understudy";
    public static bool IsOn { get { using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key); return Home.Test == null && k?.GetValue(name) is string; } }
    public static void Set(bool isOn)
    {
        if (Home.Test != null) return;
        using var k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(key);
        if (isOn) k.SetValue(name, $"\"{Environment.ProcessPath}\""); else k.DeleteValue(name, false);
    }
}
