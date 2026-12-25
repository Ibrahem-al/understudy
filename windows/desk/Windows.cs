using System.Diagnostics;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.Security;
using Windows.Win32.System.Threading;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Windows;

/// <summary>The windows on the screen, and whose they are.</summary>
internal static class Win
{
    internal static readonly int Us = Environment.ProcessId;
    /// <summary>Windows's own surfaces. Nobody works in these: the Start menu, the taskbar, search, the lock screen, notifications.</summary>
    private static readonly HashSet<string> shell = new(StringComparer.OrdinalIgnoreCase) { "startmenuexperiencehost.exe", "searchhost.exe", "searchapp.exe", "shellexperiencehost.exe", "lockapp.exe", "logonui.exe", "consent.exe", "textinputhost.exe", "widgets.exe", "credentialuibroker.exe" };
    private static readonly HashSet<string> desktop = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland", "XamlExplorerHostIslandWindow", "ForegroundStaging", "MultitaskingViewFrame"];

    public static unsafe HWND H(long h) => new((void*)(nint)h);
    public static unsafe long N(HWND h) => (nint)h.Value;
    public static bool IsThere(HWND h) => PInvoke.IsWindow(h);
    public static string Class(HWND h) { Span<char> b = stackalloc char[256]; var n = PInvoke.GetClassName(h, b); return n > 0 ? new(b[..n]) : ""; }
    public static string Title(HWND h) { Span<char> b = stackalloc char[1024]; var n = PInvoke.GetWindowText(h, b); return n > 0 ? new(b[..n]) : ""; }
    public static unsafe int Pid(HWND h) { uint p = 0; _ = PInvoke.GetWindowThreadProcessId(h, &p); return (int)p; }
    public static unsafe uint Thread(HWND h) { uint p = 0; return PInvoke.GetWindowThreadProcessId(h, &p); }
    public static HWND Owner(HWND h) => PInvoke.GetWindow(h, GET_WINDOW_CMD.GW_OWNER);
    /// <summary>The window that this dialog, menu or panel belongs to in the end.</summary>
    public static HWND Root(HWND h) { for (var k = 0; k < 20 && Owner(h) is var o && !o.IsNull && PInvoke.IsWindowVisible(o); k++) h = o; return h; }
    /// <summary>The top window that a part of one belongs to.</summary>
    public static HWND Top(HWND h) => PInvoke.GetAncestor(h, GET_ANCESTOR_FLAGS.GA_ROOT);
    public static bool IsMinimised(HWND h) => PInvoke.IsIconic(h);
    /// <summary>Apps that sleep, and windows on another virtual desktop, are there for Windows but not for the eye.</summary>
    public static unsafe bool IsCloaked(HWND h) { uint v = 0; return PInvoke.DwmGetWindowAttribute(h, DWMWINDOWATTRIBUTE.DWMWA_CLOAKED, &v, sizeof(uint)).Succeeded && v != 0; }
    /// <summary>The frame as one sees it. What Windows itself says has an invisible edge around it.</summary>
    public static unsafe Box Frame(HWND h)
    {
        RECT r;
        if (PInvoke.DwmGetWindowAttribute(h, DWMWINDOWATTRIBUTE.DWMWA_EXTENDED_FRAME_BOUNDS, &r, (uint)sizeof(RECT)).Failed && !PInvoke.GetWindowRect(h, &r)) return default;
        return new(r.left, r.top, r.right - r.left, r.bottom - r.top);
    }
    public static uint Style(HWND h) => (uint)PInvoke.GetWindowLong(h, WINDOW_LONG_PTR_INDEX.GWL_STYLE);
    public static uint ExStyle(HWND h) => (uint)PInvoke.GetWindowLong(h, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE);
    public static HWND Front => PInvoke.GetForegroundWindow();

    /// <summary>Everything that can be seen, the top one first.</summary>
    public static List<HWND> All()
    {
        List<HWND> all = [];
        PInvoke.EnumWindows((h, _) => { if (PInvoke.IsWindowVisible(h) && !IsCloaked(h)) all.Add(h); return true; }, 0);
        return all;
    }
    public static bool IsDesktop(HWND h) => desktop.Contains(Class(h)) || shell.Contains(System.IO.Path.GetFileName(File(Pid(h)) ?? ""));
    /// <summary>One that a person would call a window: with a size, on the taskbar or with a title, and not a tooltip or a menu.</summary>
    public static bool IsProper(HWND h)
    {
        if (!Owner(h).IsNull && PInvoke.IsWindowVisible(Owner(h))) return false;
        var x = (WINDOW_EX_STYLE)ExStyle(h);
        if (x.HasFlag(WINDOW_EX_STYLE.WS_EX_TOOLWINDOW) || x.HasFlag(WINDOW_EX_STYLE.WS_EX_NOACTIVATE) && !x.HasFlag(WINDOW_EX_STYLE.WS_EX_APPWINDOW)) return false;
        // File Explorer draws the desktop, the taskbar and the Run dialog too. Only its folders are windows of an app.
        if (System.IO.Path.GetFileName(File(Pid(h)) ?? "").Equals("explorer.exe", StringComparison.OrdinalIgnoreCase) && Class(h) is not ("CabinetWClass" or "ExploreWClass")) return false;
        return !IsDesktop(h) && (Title(h) != "" || IsMinimised(h) || Frame(h) is { Width: > 60, Height: > 40 });
    }

    // MARK: Programs

    private static HANDLE Open(int pid) => PInvoke.OpenProcess(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)pid);
    public static unsafe string? File(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return null;
        try
        {
            Span<char> b = new char[1024];
            var n = (uint)b.Length;
            fixed (char* c = b) return PInvoke.QueryFullProcessImageName(p, PROCESS_NAME_FORMAT.PROCESS_NAME_WIN32, c, &n) ? new(b[..(int)n]) : null;
        }
        finally { PInvoke.CloseHandle(p); }
    }
    /// <summary>The identifier of an app from the Store, or null.</summary>
    public static unsafe string? Store(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return null;
        try
        {
            Span<char> b = stackalloc char[300];
            var n = (uint)b.Length;
            fixed (char* c = b) return PInvoke.GetApplicationUserModelId(p, &n, c) == WIN32_ERROR.ERROR_SUCCESS && n > 1 ? new(b[..(int)(n - 1)]) : null;
        }
        finally { PInvoke.CloseHandle(p); }
    }
    /// <summary>How the rules call this program: its file, or "app:" and the identifier for one from the Store. Windows's own settings are known by their file.</summary>
    public static string? Program(int pid) => File(pid) is var f && f?.EndsWith(@"\SystemSettings.exe", StringComparison.OrdinalIgnoreCase) == true ? f : Store(pid) is { } s ? "app:" + s : f;
    /// <summary>The program that really draws a window. Windows puts some apps from the Store into a frame of its own.</summary>
    public static int Real(HWND h)
    {
        var pid = Pid(h);
        if (Class(h) != "ApplicationFrameWindow") return pid;
        var inner = 0;
        PInvoke.EnumChildWindows(h, (c, _) => { if (Class(c) != "Windows.UI.Core.CoreWindow" || Pid(c) == pid) return true; inner = Pid(c); return false; }, 0);
        return inner != 0 ? inner : pid;
    }
    /// <summary>How much Windows trusts a program: 0x2000 is usual, 0x3000 is "as administrator", and less is a sandbox. Null when it doesn't tell.</summary>
    public static uint? Trust(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return null;
        try { return Trust(p); } finally { PInvoke.CloseHandle(p); }
    }
    internal static unsafe uint? Trust(HANDLE p)
    {
        HANDLE t;
        if (!PInvoke.OpenProcessToken(p, TOKEN_ACCESS_MASK.TOKEN_QUERY, &t)) return null;
        try
        {
            uint n = 0;
            Span<byte> b = stackalloc byte[128];
            fixed (byte* d = b)
            {
                if (!PInvoke.GetTokenInformation(t, TOKEN_INFORMATION_CLASS.TokenIntegrityLevel, d, (uint)b.Length, &n)) return null;
                var sid = ((TOKEN_MANDATORY_LABEL*)d)->Label.Sid;
                return *PInvoke.GetSidSubAuthority(sid, (uint)(*PInvoke.GetSidSubAuthorityCount(sid) - 1));
            }
        }
        finally { PInvoke.CloseHandle(t); }
    }
    private static readonly uint ours = Trust(Us) ?? 0x2000;
    /// <summary>Whether this program itself runs as administrator.</summary>
    public static bool IsAdmin => ours >= 0x3000;
    /// <summary>Whether it runs with more rights than this. Windows lets nobody use such a window from outside, and that stays so.</summary>
    public static bool IsAbove(int pid) => pid != 0 && (Trust(pid) is not { } t || t > ours);
    public static Failure Above(string title) => new($"{title} runs as administrator, and Windows lets no other program use such a window. The user has to do that part themselves");
    public static bool HasEnded(int pid) { try { using var p = Process.GetProcessById(pid); return p.HasExited; } catch (ArgumentException) { return true; } catch (System.ComponentModel.Win32Exception) { return false; } }

    // MARK: Coming to the front

    /// <summary>Puts a window before the user, and looks whether it came. Windows only allows that to who has the front or was just used by the user, so it is asked for on behalf of the window that has it.</summary>
    public static async Task<bool> ComeForward(HWND h, double limit = 1.5)
    {
        if (!IsThere(h)) return false;
        if (IsMinimised(h)) PInvoke.ShowWindow(h, SHOW_WINDOW_CMD.SW_RESTORE);
        bool isThere() => Front is var f && (f == h || !f.IsNull && Root(f) == Root(h));
        for (var end = Awake.Now + limit; ; await Task.Delay(40))
        {
            if (isThere()) return true;
            if (Awake.Now > end) return false;
            if (PInvoke.SetForegroundWindow(h) && isThere()) return true;
            // Windows only lets the program change what is in front that the last input came from.
            Send.Nothing();
            if (PInvoke.SetForegroundWindow(h) && isThere()) return true;
            uint mine = PInvoke.GetCurrentThreadId(), other = Front is var f && !f.IsNull ? Thread(f) : 0;
            if (other == 0 || other == mine || IsAbove(Pid(Front))) continue;
            PInvoke.AttachThreadInput(mine, other, true);
            try { PInvoke.BringWindowToTop(h); PInvoke.SetForegroundWindow(h); } finally { PInvoke.AttachThreadInput(mine, other, false); }
        }
    }
    /// <summary>Lays a window behind another one, without giving it the keyboard.</summary>
    public static void PutBehind(HWND h, HWND front) => PInvoke.SetWindowPos(h, front, 0, 0, 0, 0, SET_WINDOW_POS_FLAGS.SWP_NOMOVE | SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE);
    public static void AskToClose(HWND h) => PInvoke.PostMessage(h, PInvoke.WM_CLOSE, 0, 0);
}
