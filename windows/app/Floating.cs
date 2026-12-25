using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.UI.Controls;
using Windows.Win32.UI.HiDpi;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Shown;

/// <summary>A window without a frame that lies over all others: the pill and the box. Its place is only ever given by this program, so that none can push a button of it under the user's mouse.</summary>
internal abstract class Floating : Window
{
    protected HWND Handle { get; private set; }
    private bool isPlacing;
    /// <summary>Whether it may have the keyboard.</summary>
    protected bool TakesKeyboard { get; set; }

    protected Floating(string title)
    {
        (Title, WindowStyle, ResizeMode, ShowInTaskbar, Topmost, ShowActivated, SizeToContent, UseLayoutRounding, Background) = (title, WindowStyle.None, ResizeMode.NoResize, false, true, false, SizeToContent.Manual, true, Brushes.Transparent);
        (Left, Top, Width, Height, WindowStartupLocation) = (0, 0, 1, 1, WindowStartupLocation.Manual);
        Handle = Win.H(new WindowInteropHelper(this).EnsureHandle());
        var s = HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)!;
        s.CompositionTarget!.BackgroundColor = Colors.Transparent;
        s.AddHook(Hear);
        PInvoke.SetWindowLong(Handle, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE, (int)((WINDOW_EX_STYLE)Win.ExStyle(Handle) | WINDOW_EX_STYLE.WS_EX_TOOLWINDOW));
        Colour();
    }
    /// <summary>With the material that Windows 11 has for what comes and goes.</summary>
    public void Colour() => Glass.Put(Handle, DWM_SYSTEMBACKDROP_TYPE.DWMSBT_TRANSIENTWINDOW, true);
    protected void MayActivate(bool yes)
    {
        TakesKeyboard = yes;
        var x = (WINDOW_EX_STYLE)Win.ExStyle(Handle);
        PInvoke.SetWindowLong(Handle, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE, (int)(yes ? x & ~WINDOW_EX_STYLE.WS_EX_NOACTIVATE : x | WINDOW_EX_STYLE.WS_EX_NOACTIVATE));
    }
    private nint Hear(nint h, int message, nint w, nint l, ref bool isDone)
    {
        switch ((uint)message)
        {
            case PInvoke.WM_MOUSEACTIVATE when !TakesKeyboard: isDone = true; return 3; // MA_NOACTIVATE
            case PInvoke.WM_WINDOWPOSCHANGING when !isPlacing && IsVisible:
                unsafe { ((WINDOWPOS*)l)->flags |= SET_WINDOW_POS_FLAGS.SWP_NOMOVE | SET_WINDOW_POS_FLAGS.SWP_NOSIZE; }
                break;
        }
        return Message((uint)message, w, l, ref isDone);
    }
    protected virtual nint Message(uint message, nint w, nint l, ref bool isDone) => 0;

    /// <summary>The part of a display that no taskbar covers, and how many pixels a point has there.</summary>
    internal readonly record struct Screen(Box Work, double Scale)
    {
        public static unsafe Screen At(int? x = null, int? y = null)
        {
            var m = PInvoke.MonitorFromPoint(new(x ?? 0, y ?? 0), x == null ? MONITOR_FROM_FLAGS.MONITOR_DEFAULTTOPRIMARY : MONITOR_FROM_FLAGS.MONITOR_DEFAULTTONEAREST);
            var i = new MONITORINFO { cbSize = (uint)sizeof(MONITORINFO) };
            if (!PInvoke.GetMonitorInfo(m, &i)) return new(new(0, 0, SystemParameters.PrimaryScreenWidth, SystemParameters.PrimaryScreenHeight), 1);
            var scale = PInvoke.GetDpiForMonitor(m, MONITOR_DPI_TYPE.MDT_EFFECTIVE_DPI, out var dpi, out _).Succeeded ? dpi / 96.0 : 1;
            return new(new(i.rcWork.left, i.rcWork.top, i.rcWork.right - i.rcWork.left, i.rcWork.bottom - i.rcWork.top), scale);
        }
        /// <summary>Where the user is: the display with their mouse on it.</summary>
        public static Screen OfMouse => PInvoke.GetCursorPos(out var p) ? At(p.X, p.Y) : At();
    }
    /// <summary>In the middle of that display, with its upper edge at <paramref name="top"/> pixels, and as large as what is in it.</summary>
    protected Box Place(Screen on, double top)
    {
        // What has changed deep inside counts too, and it doesn't when the outermost thing is only asked how large it would be.
        UpdateLayout();
        var inside = (FrameworkElement)Content;
        inside.InvalidateMeasure();
        inside.Measure(new(on.Work.Width / on.Scale - 16, double.PositiveInfinity));
        double w = Math.Ceiling(inside.DesiredSize.Width * on.Scale), h = Math.Ceiling(inside.DesiredSize.Height * on.Scale);
        var at = new Box(Math.Round(on.Work.MidX - w / 2), Math.Round(top), w, Math.Min(h, on.Work.Bottom - top));
        if (Win.Frame(Handle) == at && IsVisible) return at;
        isPlacing = true;
        try
        {
            // Twice: on another display Windows changes the size by itself first.
            for (var k = 0; k < 2; k++) PInvoke.SetWindowPos(Handle, new HWND(-1), (int)at.X, (int)at.Y, (int)at.Width, (int)at.Height, SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE); // HWND_TOPMOST
        }
        finally { isPlacing = false; }
        return at;
    }
    /// <summary>Shows it, and draws all of it again when that is over, and twice more soon after. A window that has just got its size may otherwise be empty, or only have the parts in it that changed afterwards.</summary>
    protected void Appear()
    {
        Show();
        void draw() => PInvoke.InvalidateRect(Handle, default(RECT?), false);
        Dispatcher.BeginInvoke(draw, DispatcherPriority.ContextIdle);
        var (again, left) = (new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(150) }, 2);
        again.Tick += (_, _) => { draw(); if (--left == 0 || !IsVisible) again.Stop(); };
        again.Start();
    }
    /// <summary>How high something would be, in pixels.</summary>
    protected static double HeightOf(FrameworkElement e, Screen on) { e.Measure(new(on.Work.Width / on.Scale - 16, double.PositiveInfinity)); return e.DesiredSize.Height * on.Scale; }
    public Box? Frame => IsVisible ? Win.Frame(Handle) : null;
}

/// <summary>The materials and the corners of Windows 11.</summary>
internal static class Glass
{
    public static unsafe void Put(HWND h, DWM_SYSTEMBACKDROP_TYPE kind, bool isFloating)
    {
        void set(DWMWINDOWATTRIBUTE a, int v) => PInvoke.DwmSetWindowAttribute(h, a, &v, sizeof(int));
        set(DWMWINDOWATTRIBUTE.DWMWA_USE_IMMERSIVE_DARK_MODE, Look.IsDark ? 1 : 0);
        if (isFloating)
        {
            set(DWMWINDOWATTRIBUTE.DWMWA_WINDOW_CORNER_PREFERENCE, (int)DWM_WINDOW_CORNER_PREFERENCE.DWMWCP_ROUND);
            var line = Look.Line.Color;
            set(DWMWINDOWATTRIBUTE.DWMWA_BORDER_COLOR, line.B << 16 | line.G << 8 | line.R);
        }
        var all = new MARGINS { cxLeftWidth = -1, cxRightWidth = -1, cyTopHeight = -1, cyBottomHeight = -1 };
        PInvoke.DwmExtendFrameIntoClientArea(h, &all);
        set(DWMWINDOWATTRIBUTE.DWMWA_SYSTEMBACKDROP_TYPE, (int)(Look.IsClear ? kind : DWM_SYSTEMBACKDROP_TYPE.DWMSBT_NONE));
    }
}
