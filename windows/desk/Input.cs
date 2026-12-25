using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;
using Vk = Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace Understudy.Windows;

/// <summary>The user's own cursor and keyboard, moved by a task. Whoever calls this has asked the task's <see cref="Pass"/> right before.</summary>
internal static class Send
{
    /// <summary>When something was last sent from here. Windows counts that as use of the PC like any other.</summary>
    public static uint Last { get; private set; }

    private static INPUT Mouse(MOUSE_EVENT_FLAGS f, int x = 0, int y = 0, int data = 0) { var i = new INPUT { type = INPUT_TYPE.INPUT_MOUSE }; i.Anonymous.mi = new() { dwFlags = f, dx = x, dy = y, mouseData = unchecked((uint)data) }; return i; }
    private static INPUT Move(double x, double y)
    {
        static int m(SYSTEM_METRICS_INDEX i) => PInvoke.GetSystemMetrics(i);
        int l = m(SYSTEM_METRICS_INDEX.SM_XVIRTUALSCREEN), t = m(SYSTEM_METRICS_INDEX.SM_YVIRTUALSCREEN), w = Math.Max(1, m(SYSTEM_METRICS_INDEX.SM_CXVIRTUALSCREEN)), h = Math.Max(1, m(SYSTEM_METRICS_INDEX.SM_CYVIRTUALSCREEN));
        // Windows wants the place on all screens together in parts of 65536, and cuts off what is left over.
        static int part(double at, int from, int size) => (int)((((long)Math.Clamp(Math.Floor(at) - from, 0, size - 1) << 16) + size - 1) / size);
        return Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_MOVE | MOUSE_EVENT_FLAGS.MOUSEEVENTF_ABSOLUTE | MOUSE_EVENT_FLAGS.MOUSEEVENTF_VIRTUALDESK, part(x, l, w), part(y, t, h));
    }
    private static (INPUT Down, INPUT Up) Button(bool isRight)
    {
        // Who has swapped the buttons presses the other one for the same thing.
        var other = isRight != (PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_SWAPBUTTON) != 0);
        return other ? (Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_RIGHTDOWN), Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_RIGHTUP)) : (Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTDOWN), Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTUP));
    }
    private static void Do(params ReadOnlySpan<INPUT> all)
    {
        if (all.IsEmpty) return;
        var n = PInvoke.SendInput(all, Marshal.SizeOf<INPUT>());
        Last = PInvoke.GetTickCount();
        if (n != all.Length) throw new Failure("Windows doesn’t let us use the mouse or the keyboard in this window");
    }
    /// <summary>All at once, so nothing the user does comes in between.</summary>
    public static void Click(double x, double y, int count, bool isRight)
    {
        var (down, up) = Button(isRight);
        Do([Move(x, y), .. Enumerable.Repeat(new[] { down, up }, Math.Clamp(count, 1, 3)).SelectMany(p => p)]);
    }
    public static void Go(double x, double y) => Do(Move(x, y));
    public static void Hold(bool isRight, bool isDown) { var (down, up) = Button(isRight); Do(isDown ? down : up); }
    public static void Wheel(double x, double y, bool isUp) => Do(Move(x, y), Mouse(MOUSE_EVENT_FLAGS.MOUSEEVENTF_WHEEL, data: isUp ? 360 : -360));

    // MARK: Keys

    private static readonly Dictionary<string, Vk> names = new()
    {
        ["return"] = Vk.VK_RETURN, ["tab"] = Vk.VK_TAB, ["space"] = Vk.VK_SPACE, ["escape"] = Vk.VK_ESCAPE, ["esc"] = Vk.VK_ESCAPE, ["delete"] = Vk.VK_DELETE, ["backspace"] = Vk.VK_BACK, ["insert"] = Vk.VK_INSERT,
        ["left"] = Vk.VK_LEFT, ["right"] = Vk.VK_RIGHT, ["up"] = Vk.VK_UP, ["down"] = Vk.VK_DOWN, ["home"] = Vk.VK_HOME, ["end"] = Vk.VK_END, ["pageup"] = Vk.VK_PRIOR, ["pagedown"] = Vk.VK_NEXT, ["menu"] = Vk.VK_APPS,
        ["ctrl"] = Vk.VK_CONTROL, ["shift"] = Vk.VK_SHIFT, ["alt"] = Vk.VK_MENU,
    };
    private static readonly HashSet<Vk> extended = [Vk.VK_LEFT, Vk.VK_RIGHT, Vk.VK_UP, Vk.VK_DOWN, Vk.VK_HOME, Vk.VK_END, Vk.VK_PRIOR, Vk.VK_NEXT, Vk.VK_INSERT, Vk.VK_DELETE, Vk.VK_APPS];
    private static HKL Layout => PInvoke.GetKeyboardLayout(Win.Front is var f && !f.IsNull ? Win.Thread(f) : 0);
    private static INPUT Key(Vk k, bool isUp, HKL layout)
    {
        var i = new INPUT { type = INPUT_TYPE.INPUT_KEYBOARD };
        i.Anonymous.ki = new() { wVk = k, wScan = (ushort)PInvoke.MapVirtualKeyEx((uint)k, MAP_VIRTUAL_KEY_TYPE.MAPVK_VK_TO_VSC, layout), dwFlags = (isUp ? KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP : 0) | (extended.Contains(k) ? KEYBD_EVENT_FLAGS.KEYEVENTF_EXTENDEDKEY : 0) };
        return i;
    }
    /// <summary>Input that does nothing: the mouse stays where it is.</summary>
    public static void Nothing() { PInvoke.SendInput([new INPUT { type = INPUT_TYPE.INPUT_MOUSE }], Marshal.SizeOf<INPUT>()); Last = PInvoke.GetTickCount(); }
    private static INPUT Letter(char c, bool isUp)
    {
        var i = new INPUT { type = INPUT_TYPE.INPUT_KEYBOARD };
        i.Anonymous.ki = new() { wScan = c, dwFlags = KEYBD_EVENT_FLAGS.KEYEVENTF_UNICODE | (isUp ? KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP : 0) };
        return i;
    }
    /// <summary>The keys to hold and the one to press, or null when there is no such key.</summary>
    internal static (List<Vk> Mods, Vk Key)? Find(string text, HKL layout)
    {
        var k = Keys.Read(text);
        if (!k.IsKnown) return null;
        HashSet<string> mods = [.. k.Mods];
        Vk key;
        // The rules see both ways to delete as one, and here the two go in different directions.
        if (k.Key == "delete" && Rx.Has(text, @"backspace\s*$")) key = Vk.VK_BACK;
        else if (names.TryGetValue(k.Key, out var v)) key = v;
        else if (k.Key.Length is 2 or 3 && k.Key[0] == 'f' && int.TryParse(k.Key[1..], out var f) && f is >= 1 and <= 24) key = (Vk)((int)Vk.VK_F1 + f - 1);
        else if (k.Key.Length == 1)
        {
            var on = PInvoke.VkKeyScanEx(k.Key[0], layout);
            if (on != -1)
            {
                key = (Vk)(on & 0xFF);
                if ((on >> 8 & 1) != 0) mods.Add("shift");
                if ((on >> 8 & 6) == 6 && mods.Count == 0) return null; // needs AltGr: typed as a letter
            }
            // A Greek or Russian keyboard has no C, and Ctrl+C is on the same key all the same.
            else if (k.Key[0] is >= 'a' and <= 'z' or >= '0' and <= '9' && mods.Count > 0) key = (Vk)char.ToUpperInvariant(k.Key[0]);
            else return null;
        }
        else return null;
        return ([.. new[] { "ctrl", "alt", "shift" }.Where(mods.Contains).Select(m => names[m])], key);
    }
    /// <summary>Presses a shortcut. What was pressed is let go again whatever happens.</summary>
    public static async Task Press(string text, double hold, Action check)
    {
        var layout = Layout;
        if (Find(text, layout) is not { } k)
        {
            if (text.Trim() is not { Length: 1 } one) throw new Failure($"there is no key {Words.Quote(text.Cut(40))}");
            check();
            Do(Letter(one[0], false), Letter(one[0], true));
            return;
        }
        List<INPUT> up = [Key(k.Key, true, layout), .. Enumerable.Reverse(k.Mods).Select(m => Key(m, true, layout))];
        check();
        if (hold <= 0.05) { Do([.. k.Mods.Select(m => Key(m, false, layout)), Key(k.Key, false, layout), .. up]); return; }
        try
        {
            Do([.. k.Mods.Select(m => Key(m, false, layout)), Key(k.Key, false, layout)]);
            for (var end = Awake.Now + hold; Awake.Now < end;) { await Task.Delay(20); check(); }
        }
        finally { Do([.. up]); }
    }
    /// <summary>Types the characters themselves, whatever the keyboard has on its keys. <paramref name="check"/> is asked again and again.</summary>
    /// <param name="late">A field that takes in characters later than Return and other keys, and asks only then which ones they were, so that it gets the last one for each of them. What is on the keyboard is typed with its key there, and for all of it
    /// is waited until it has come.</param>
    public static async Task Type(string text, Action<int> check, HWND late = default)
    {
        var layout = Layout;
        // Other signs that can't be seen are commands in many fields, such as the one that pastes.
        text = new([.. text.ReplaceLineEndings("\n").Where(c => !char.IsControl(c) || c is '\n' or '\t')]);
        var window = !late.IsNull && Win.Top(late) is { IsNull: false } top ? top : Win.Front;
        void same(int typed)
        {
            check(typed);
            if (!window.IsNull && Win.Front != window) throw new Failure(typed == 0 ? "another window came to the front just now, so nothing was pressed" : $"another window came to the front, so typing stopped after {typed} characters");
        }
        if (!late.IsNull) { await OneByOne(text, same, late, layout); return; }
        for (var i = 0; i < text.Length;)
        {
            List<INPUT> some = [];
            same(i);
            for (var n = 0; n < 12 && i < text.Length; n++, i++)
                if (text[i] is '\n' or '\t') { var k = text[i] == '\n' ? Vk.VK_RETURN : Vk.VK_TAB; some.AddRange([Key(k, false, layout), Key(k, true, layout)]); }
                else if (char.IsHighSurrogate(text[i]) && i + 1 < text.Length) { some.AddRange([Letter(text[i], false), Letter(text[i + 1], false), Letter(text[i], true), Letter(text[i + 1], true)]); i++; }
                else some.AddRange([Letter(text[i], false), Letter(text[i], true)]);
            Do([.. some]);
            await Task.Delay(8);
        }
    }
    /// <summary>The text of the Notepad of Windows 11 is such a field: when the PC is slow, "hello there" that is sent at once becomes "hello eeeee", and a new line after it comes in the middle.</summary>
    internal static bool IsLate(string type) => type.StartsWith("RichEditD2D", StringComparison.Ordinal);
    private static async Task OneByOne(string text, Action<int> check, HWND field, HKL layout)
    {
        // With Caps Lock on, a key writes something else, and where people write Chinese or Japanese the keys go to what helps them with that.
        var hasKeys = IsLatin(layout) && (PInvoke.GetKeyState((int)Vk.VK_CAPITAL) & 1) == 0;
        int began = 0, first = Cursor(field);
        async Task arrived(int typed)
        {
            // A long text doesn't say where one is in it.
            if (first < 0) { for (var end = Awake.Now + 0.1; Awake.Now < end; await Task.Delay(4)) check(typed); return; }
            int at = Cursor(field), wanted = first + typed - began;
            for (var (end, moved) = (Awake.Now + 5, Awake.Now); at != wanted && Awake.Now < end && Awake.Now - moved < 0.6; await Task.Delay(4))
            {
                check(typed);
                if (Cursor(field) is var now && now != at) (at, moved) = (now, Awake.Now);
            }
            // It makes something else of what is typed, so it is counted from here.
            if (at != wanted) (began, first) = (typed, at);
        }
        for (var i = 0; i < text.Length;)
        {
            check(i);
            List<INPUT> some = [];
            // A new line would overtake what is still on its way.
            if (text[i] is '\n' or '\t') { await arrived(i); check(i); Do(Keyed(text[i++], hasKeys, layout)); continue; }
            for (var n = 0; n < 12 && i < text.Length && text[i] is not ('\n' or '\t') && Keyed(text[i], hasKeys, layout) is { } k; n++, i++) some.AddRange(k);
            if (some.Count > 0) { Do([.. some]); await Task.Delay(8); continue; }
            await arrived(i);
            check(i);
            var isPair = char.IsHighSurrogate(text[i]) && i + 1 < text.Length;
            Do(isPair ? [Letter(text[i], false), Letter(text[i + 1], false), Letter(text[i], true), Letter(text[i + 1], true)] : [Letter(text[i], false), Letter(text[i], true)]);
            i += isPair ? 2 : 1;
            await arrived(i);
        }
        // And so would the next key.
        await arrived(text.Length);
    }
    /// <summary>The key for a character, or null when it isn't sure that it writes just that. Not with Shift: such a field also asks late whether that is held, and then a capital letter becomes a small one.</summary>
    private static INPUT[]? Keyed(char c, bool hasKeys, HKL layout)
    {
        if (c is '\n' or '\t') { var k = c == '\n' ? Vk.VK_RETURN : Vk.VK_TAB; return [Key(k, false, layout), Key(k, true, layout)]; }
        if (!hasKeys || !(char.IsAsciiLetterOrDigit(c) || c is ' ' or '.' or ',')) return null;
        var on = PInvoke.VkKeyScanEx(c, layout);
        if (on == -1 || on >> 8 != 0) return null;
        var key = (Vk)(on & 0xFF);
        return [Key(key, false, layout), Key(key, true, layout)];
    }
    private static unsafe bool IsLatin(HKL layout)
    {
        try { return System.Globalization.CultureInfo.GetCultureInfo((int)(nint)layout.Value & 0xFFFF) is var c && c.TwoLetterISOLanguageName != "vi" && c.NativeName is { Length: > 0 } n && n[0] < 0x250; }
        catch (System.Globalization.CultureNotFoundException) { return false; }
    }
    /// <summary>Where the next character goes in a field, or -1 when it doesn't say.</summary>
    internal static unsafe int Cursor(HWND field) { nuint at; return PInvoke.SendMessageTimeout(field, PInvoke.EM_GETSEL, 0, 0, SEND_MESSAGE_TIMEOUT_FLAGS.SMTO_ABORTIFHUNG, 200, &at) != 0 && (uint)at != uint.MaxValue ? (int)((uint)at & 0xFFFF) : -1; }
}

/// <summary>Hears that the user uses their mouse or keyboard, and never which keys. What programs send is marked by Windows and doesn't count. It listens on a thread of its own, because Windows waits for it with every
/// move of the mouse.</summary>
public sealed class Hands : IHands, IDisposable
{
    private readonly SynchronizationContext home;
    public Action Touched { private get; set; } = () => { };
    public Action<bool> Pressed { private get; set; } = _ => { };
    public Action Ended { private get; set; } = () => { };
    public Action Arrived { private get; set; } = () => { };
    private sealed class Ear { public uint Thread; public bool IsOver; }
    private readonly Lock gate = new();
    private Ear? ear;
    private double began = double.PositiveInfinity, pressed = double.NegativeInfinity, used = Awake.Now;

    /// <param name="home">Where it is told, one after the other.</param>
    public Hands(SynchronizationContext home) => this.home = home;
    public bool IsListening { get { lock (gate) return ear != null; } }
    public void Listen(bool isOn)
    {
        lock (gate)
        {
            if (isOn == (ear != null)) return;
            if (ear is { } e) { e.IsOver = true; ear = null; began = double.PositiveInfinity; if (e.Thread != 0) PInvoke.PostThreadMessage(e.Thread, PInvoke.WM_QUIT, 0, 0); return; }
            var mine = ear = new();
            new Thread(() => Hear(mine)) { IsBackground = true, Name = "hands", Priority = ThreadPriority.Highest }.Start();
        }
    }
    public void Dispose() => Listen(false);

    private void Hear(Ear mine)
    {
        // This makes the line for messages. Without one, the word to stop would be lost.
        PInvoke.PeekMessage(out _, default, 0, 0, PEEK_MESSAGE_REMOVE_TYPE.PM_NOREMOVE);
        lock (gate) { if (mine.IsOver) return; mine.Thread = PInvoke.GetCurrentThreadId(); }
        var hand = new Hand();
        (int X, int Y)? at = null;
        HashSet<uint> down = [];
        double told = 0;
        void hear(Hand.Kind k, double distance = 0, bool isOurs = false)
        {
            var now = Awake.Now;
            used = now;
            if (k != Hand.Kind.Move) { pressed = now; home.Post(_ => Pressed(isOurs), null); }
            switch (hand.Hear(k, now, distance))
            {
                case Hand.Verdict.Touched: if (k != Hand.Kind.Move || now - told > 0.05) { told = now; home.Post(_ => Touched(), null); } break;
                case Hand.Verdict.Ended: home.Post(_ => { Touched(); Ended(); }, null); break;
            }
        }
        // These are kept here as long as Windows calls them.
        HOOKPROC mouse = (code, w, l) =>
        {
            if (code >= 0)
            {
                var m = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(l);
                var was = at;
                at = (m.pt.X, m.pt.Y);
                if ((m.flags & 1) == 0) // not LLMHF_INJECTED
                {
                    if ((uint)w.Value == PInvoke.WM_MOUSEMOVE) { if (was is { } o) hear(Hand.Kind.Move, Math.Sqrt(Math.Pow(m.pt.X - o.X, 2) + Math.Pow(m.pt.Y - o.Y, 2))); }
                    else if ((uint)w.Value is PInvoke.WM_LBUTTONDOWN or PInvoke.WM_RBUTTONDOWN or PInvoke.WM_MBUTTONDOWN or PInvoke.WM_XBUTTONDOWN or PInvoke.WM_MOUSEWHEEL or PInvoke.WM_MOUSEHWHEEL) hear(Hand.Kind.Press, isOurs: Win.Pid(PInvoke.WindowFromPoint(m.pt)) == Win.Us);
                }
            }
            return PInvoke.CallNextHookEx(default(HHOOK), code, w, l);
        };
        HOOKPROC keys = (code, w, l) =>
        {
            if (code >= 0)
            {
                var k = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(l);
                if (((uint)k.flags & 0x10) == 0) // not LLKHF_INJECTED
                {
                    if ((uint)w.Value is PInvoke.WM_KEYUP or PInvoke.WM_SYSKEYUP) down.Remove(k.vkCode);
                    // A key that is held comes again and again, and that isn't pressing it twice.
                    else if (down.Add(k.vkCode)) hear(k.vkCode == (uint)Vk.VK_ESCAPE ? Hand.Kind.Escape : Hand.Kind.Press, isOurs: Win.Pid(Win.Front) == Win.Us);
                    else used = pressed = Awake.Now;
                }
            }
            return PInvoke.CallNextHookEx(default(HHOOK), code, w, l);
        };
        WINEVENTPROC front = (_, _, _, _, _, _, _) => home.Post(_ => Arrived(), null);
        using var module = PInvoke.GetModuleHandle((string?)null);
        using var a = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_MOUSE_LL, mouse, module, 0);
        using var b = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_KEYBOARD_LL, keys, module, 0);
        using var c = PInvoke.SetWinEventHook(PInvoke.EVENT_SYSTEM_FOREGROUND, PInvoke.EVENT_SYSTEM_FOREGROUND, null, front, 0, 0, PInvoke.WINEVENT_OUTOFCONTEXT);
        if (a.IsInvalid || b.IsInvalid) Later.Trouble(new Failure("Windows doesn’t tell when the user uses their mouse or keyboard"));
        Used();
        lock (gate) if (!mine.IsOver) began = Awake.Now;
        while (PInvoke.GetMessage(out var m, default, 0, 0) > 0) { PInvoke.TranslateMessage(m); PInvoke.DispatchMessage(m); }
        GC.KeepAlive(mouse);
        GC.KeepAlive(keys);
        GC.KeepAlive(front);
    }

    /// <summary>When they last used the PC, as far as is known. While nobody listens here Windows says it, but it counts what programs send too, so what was sent from here is left out.</summary>
    private double Used()
    {
        lock (gate)
        {
            if (ear != null && Awake.Now >= began) return used;
            var i = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<LASTINPUTINFO>() };
            if (!PInvoke.GetLastInputInfo(ref i) || unchecked(i.dwTime - Send.Last + 60) < 120) return used;
            return used = Math.Max(used, Awake.Now - unchecked(PInvoke.GetTickCount() - i.dwTime) / 1000.0);
        }
    }
    public double SincePressed => Awake.Now - (Awake.Now - began > 0.8 ? pressed : Math.Max(pressed, Used()));
    public double Away => Awake.Now - Used();
    public bool IsDown
    {
        get
        {
            // 0x07 to 0xFE: every button and key there is, but not the one that stands for a typed letter.
            for (var k = 1; k < 0xFF; k++) if (k != 0xE7 && (PInvoke.GetAsyncKeyState(k) & 0x8000) != 0) return true;
            return false;
        }
    }
}
