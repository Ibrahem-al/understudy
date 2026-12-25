using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Shown;

/// <summary>A window that is never shown. Shortcuts, the sign beside the clock and the next start of this app talk to it.</summary>
internal sealed class Ears : IDisposable
{
    private readonly HwndSource source;
    private readonly HWND handle;
    private readonly uint wake, bar;
    private readonly Dictionary<int, Action> shortcuts = [];
    /// <summary>Somebody has started the app once more, from the Start menu.</summary>
    public Action Woken { get; set; } = () => { };
    /// <summary>Colours, displays or text sizes have changed.</summary>
    public Action Changed { get; set; } = () => { };
    /// <summary>The sign was clicked, or its menu is wanted.</summary>
    public Action Clicked { get; set; } = () => { };
    public Action Menu { get; set; } = () => { };
    /// <summary>Windows is about to end: the user signs out or shuts down.</summary>
    public Action Ending { get; set; } = () => { };

    private static string Title => Setup.Ears;
    private static uint Wake => PInvoke.RegisterWindowMessage("Understudy.Wake");
    public Ears()
    {
        source = new HwndSource(new HwndSourceParameters(Title) { WindowStyle = unchecked((int)0x80000000), ExtendedWindowStyle = 0x80, Width = 0, Height = 0 }); // WS_POPUP, WS_EX_TOOLWINDOW
        handle = Win.H(source.Handle);
        (wake, bar) = (Wake, PInvoke.RegisterWindowMessage("TaskbarCreated"));
        source.AddHook(Hear);
    }
    /// <summary>Tells the copy that runs already. It may come to the front then, because the user has just started this one.</summary>
    public static bool WakeOther()
    {
        var h = PInvoke.FindWindowEx(default, default, null, Title);
        if (h.IsNull) return false;
        PInvoke.AllowSetForegroundWindow((uint)Win.Pid(h));
        return PInvoke.PostMessage(h, Wake, 0, 0);
    }
    private nint Hear(nint h, int message, nint w, nint l, ref bool isDone)
    {
        var m = (uint)message;
        if (m == wake) Woken();
        else if (m == bar) { if (isShown) Add(); } // Explorer has started anew
        else switch (m)
        {
            case PInvoke.WM_HOTKEY: if (shortcuts.TryGetValue((int)w, out var run)) run(); break;
            case PInvoke.WM_SETTINGCHANGE or PInvoke.WM_DISPLAYCHANGE or PInvoke.WM_THEMECHANGED or PInvoke.WM_SYSCOLORCHANGE: source.Dispatcher.BeginInvoke(Changed); break;
            case PInvoke.WM_ENDSESSION when w != 0: Ending(); break;
            // The setup asks for this before it puts a newer one in the place of this one.
            case PInvoke.WM_CLOSE: isDone = true; Application.Current.Shutdown(); break;
            case called:
                switch ((uint)(l & 0xFFFF)) { case 0x0400 or 0x0401: Clicked(); break; case PInvoke.WM_CONTEXTMENU: Menu(); break; } // NIN_SELECT, NIN_KEYSELECT
                break;
        }
        return 0;
    }

    /// <summary>False when another app has this shortcut already.</summary>
    public bool Listen(int id, string shortcut, Action run)
    {
        Drop(id);
        if (Shortcuts.Keys(shortcut) is not { } k || !PInvoke.RegisterHotKey(handle, id, (global::Windows.Win32.UI.Input.KeyboardAndMouse.HOT_KEY_MODIFIERS)k.Mods, k.Key)) return false;
        shortcuts[id] = run;
        return true;
    }
    public void Drop(int id) { if (shortcuts.Remove(id)) PInvoke.UnregisterHotKey(handle, id); }
    public bool Has(int id) => shortcuts.ContainsKey(id);

    // MARK: The sign beside the clock

    private const uint called = 0x8000 + 1;
    private bool isShown;
    private string about = Home.Name;
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Sign
    {
        public uint Size;
        public nint Window;
        public uint Id, Flags, Message;
        public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string InfoTitle;
        public uint InfoFlags;
        public Guid Item;
        public nint BalloonIcon;
    }
    [DllImport("shell32.dll", EntryPoint = "Shell_NotifyIconW", CharSet = CharSet.Unicode)] private static extern bool Tell(uint what, ref Sign s);
    private nint icon;
    private Sign Make() => new() { Size = (uint)Marshal.SizeOf<Sign>(), Window = source.Handle, Id = 1, Flags = 1 | 2 | 4 | 0x80, Message = called, Icon = icon, Tip = about.Cut(127), Info = "", InfoTitle = "", Version = 4 }; // NIF_MESSAGE, ICON, TIP, SHOWTIP
    private void Add()
    {
        var s = Make();
        // While Windows is still starting, there may be no place for it yet. Then it says when there is one.
        if (Tell(0, ref s)) Tell(4, ref s); // NIM_ADD, NIM_SETVERSION
    }
    public unsafe void ShowSign()
    {
        if (icon == 0)
        {
            var file = System.IO.Path.Combine(AppContext.BaseDirectory, "understudy.ico");
            fixed (char* f = file) icon = (nint)PInvoke.LoadImage(default, f, GDI_IMAGE_TYPE.IMAGE_ICON, PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_CXSMICON), PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_CYSMICON), IMAGE_FLAGS.LR_LOADFROMFILE).Value;
        }
        isShown = true;
        Add();
    }
    /// <summary>What shows when the mouse rests on it.</summary>
    public void Say(string s) { if (s == about) return; about = s; if (!isShown) return; var n = Make(); Tell(1, ref n); }
    public void Dispose()
    {
        if (isShown) { var s = Make(); Tell(2, ref s); }
        foreach (var id in shortcuts.Keys.ToList()) Drop(id);
        source.Dispose();
    }
}
