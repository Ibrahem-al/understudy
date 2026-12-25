using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Windows;

/// <summary>Whether it is the user's own hand that has just pressed something in a window of ours. Only that can say yes.</summary>
/// <remarks>
/// Windows marks what programs send with <c>SendInput</c>, and it can't be sent without the mark. This asks for the mark twice: Windows is asked where the message comes from that is being handled right now, and while
/// something can be agreed to, this also listens to the mouse and the keyboard and looks whether a real press was made within this second, and for the mouse, in this window. So a message that another program has only
/// put into our line doesn't count either, and neither does a button that is pressed through what windows offer to screen readers.
/// What this can't tell apart: a device that is plugged in and says it is a keyboard, a program with a driver of its own, and somebody at the other end of a remote desktop. And it can't know keys that the user has moved
/// around with a program such as AutoHotkey or PowerToys: they carry the mark, so a yes needs the mouse or a key that wasn't moved.
/// </remarks>
public sealed class Guard : IDisposable
{
    private readonly SynchronizationContext home;
    private readonly Lock gate = new();
    private Ear? ear;
    private sealed class Ear { public uint Thread; public bool IsOver, IsReady; }
    private double pressed = double.NegativeInfinity;
    private (int X, int Y)? at;
    /// <summary>A real press of a mouse button, anywhere, with its place.</summary>
    public event Action<int, int>? Clicked;
    /// <summary>A test copy has nobody with a hand. It never has the user's key and list of tasks.</summary>
    private static readonly bool isTest = Home.Test != null && Environment.GetEnvironmentVariable("UNDERSTUDY_TEST_HAND") == "1";

    public Guard(SynchronizationContext home) => this.home = home;
    public bool IsListening { get { lock (gate) return ear != null; } }
    public void Listen(bool isOn)
    {
        lock (gate)
        {
            if (isOn == (ear != null)) return;
            if (ear is { } e) { e.IsOver = true; ear = null; if (e.Thread != 0) PInvoke.PostThreadMessage(e.Thread, PInvoke.WM_QUIT, 0, 0); return; }
            var mine = ear = new();
            new Thread(() => Hear(mine)) { IsBackground = true, Name = "guard", Priority = ThreadPriority.Highest }.Start();
        }
    }
    public void Dispose() => Listen(false);

    private void Hear(Ear mine)
    {
        lock (gate) { if (mine.IsOver) return; mine.Thread = PInvoke.GetCurrentThreadId(); }
        HOOKPROC mouse = (code, w, l) =>
        {
            if (code >= 0 && (uint)w.Value is PInvoke.WM_LBUTTONDOWN or PInvoke.WM_LBUTTONUP or PInvoke.WM_RBUTTONDOWN or PInvoke.WM_MBUTTONDOWN)
            {
                var m = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(l);
                if ((m.flags & 3) == 0 || isTest) // neither LLMHF_INJECTED nor from a program with fewer rights
                {
                    lock (gate) (pressed, at) = (Awake.Now, (m.pt.X, m.pt.Y));
                    if ((uint)w.Value != PInvoke.WM_LBUTTONUP) home.Post(_ => Clicked?.Invoke(m.pt.X, m.pt.Y), null);
                }
            }
            return PInvoke.CallNextHookEx(default(HHOOK), code, w, l);
        };
        // That a key was pressed, and never which.
        HOOKPROC keys = (code, w, l) =>
        {
            if (code >= 0 && (((uint)Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(l).flags & 0x12) == 0 || isTest)) lock (gate) (pressed, at) = (Awake.Now, null);
            return PInvoke.CallNextHookEx(default(HHOOK), code, w, l);
        };
        using var module = PInvoke.GetModuleHandle((string?)null);
        using var a = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_MOUSE_LL, mouse, module, 0);
        using var b = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_KEYBOARD_LL, keys, module, 0);
        if (a.IsInvalid || b.IsInvalid) Later.Trouble(new Failure("Windows doesn’t tell when the user uses their mouse or keyboard")); else lock (gate) mine.IsReady = true;
        while (PInvoke.GetMessage(out var m, default, 0, 0) > 0) { PInvoke.TranslateMessage(m); PInvoke.DispatchMessage(m); }
        GC.KeepAlive(mouse);
        GC.KeepAlive(keys);
    }

    /// <summary>Asked while the message of the press is being handled. <paramref name="window"/> is ours.</summary>
    public bool IsByHand(nint window)
    {
        if (isTest) return true;
        if (!PInvoke.GetCurrentInputMessageSource(out var s) || s.originId != INPUT_MESSAGE_ORIGIN_ID.IMO_HARDWARE) return false;
        // Fingers and pens don't come by the mouse's way.
        if (s.deviceType is INPUT_MESSAGE_DEVICE_TYPE.IMDT_TOUCH or INPUT_MESSAGE_DEVICE_TYPE.IMDT_PEN) return true;
        lock (gate)
        {
            if (ear is not { IsReady: true }) return true;
            return Awake.Now - pressed < 1 && (at is not { } p || Win.Frame(Win.H(window)).Has(p.X, p.Y));
        }
    }
}
