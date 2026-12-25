using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using P = Windows.Win32.UI.Accessibility.UIA_PATTERN_ID;

namespace Understudy.Windows;

/// <summary>Reads and uses a window through what it offers to screen readers, and with the user's cursor and keyboard where that isn't enough and the task has them.</summary>
/// <param name="read">Where it is read, and <paramref name="act"/>, where things are pressed: what a button does can take as long as the dialog it opens.</param>
internal abstract class Reach(Eyes read, Eyes act, Pass pass) : IReach
{
    protected Eyes Eyes => read;
    protected Pass Pass => pass;
    /// <summary>It isn't needed any more, and neither are the two threads.</summary>
    public void Close() { read.Close(); act.Close(); }
    protected abstract bool IsPage { get; }
    /// <summary>The window it is in, which has to be in front for the cursor and the keyboard.</summary>
    protected abstract HWND Window { get; }
    public abstract Task<List<Node>> Look();
    public abstract Task<Node?> Focused();
    protected abstract bool IsHere(HWND h);
    protected bool IsFront => Win.Front is var f && !f.IsNull && IsHere(f);
    protected static IUIAutomationElement E(Node n) => (IUIAutomationElement)n.Handle!;
    internal static T? Has<T>(IUIAutomationElement e, P id) where T : class { try { return e.GetCurrentPattern(id) as T; } catch (COMException) { return null; } }

    /// <summary>Presses a button. One that also opens a list, like the way back in Firefox, only says so in the older way.</summary>
    internal static bool Run(IUIAutomationElement e)
    {
        if (Has<IUIAutomationInvokePattern>(e, P.UIA_InvokePatternId) is { } p) { p.Invoke(); return true; }
        if (Has<IUIAutomationLegacyIAccessiblePattern>(e, P.UIA_LegacyIAccessiblePatternId) is not { } old || string.IsNullOrEmpty(old.CurrentDefaultAction.ToString())) return false;
        old.DoDefaultAction();
        return true;
    }

    // MARK: Without the cursor

    /// <summary>Asks right before whether it may, and does it. What takes longer has been pressed all the same: a button often answers only when the dialog is closed that it has opened.</summary>
    protected async Task<bool> Do(Func<bool> f)
    {
        try { return await act.Do(() => pass.Refusal is { } no ? throw new Failure(no) : f(), 1.2); }
        catch (Eyes.Gone) { return false; }
        catch (Busy) { return true; }
    }
    public Task<bool> Press(Node n) => Do(() =>
    {
        var e = E(n);
        bool toggle() { if (Has<IUIAutomationTogglePattern>(e, P.UIA_TogglePatternId) is not { } p) return false; p.Toggle(); return true; }
        bool select() { if (Has<IUIAutomationSelectionItemPattern>(e, P.UIA_SelectionItemPatternId) is not { } p) return false; p.Select(); return true; }
        bool open()
        {
            if (Has<IUIAutomationExpandCollapsePattern>(e, P.UIA_ExpandCollapsePatternId) is not { } p || p.CurrentExpandCollapseState is var s && s == ExpandCollapseState.ExpandCollapseState_LeafNode) return false;
            if (s == ExpandCollapseState.ExpandCollapseState_Collapsed) p.Expand(); else p.Collapse();
            return true;
        }
        bool invoke() { if (Has<IUIAutomationInvokePattern>(e, P.UIA_InvokePatternId) is not { } p) return false; p.Invoke(); return true; }
        // Old programs only say that there is something that happens with a double click or a press.
        bool legacy()
        {
            if (IsPage || n.Type is not (Node.Button or Node.Link or Node.MenuItem or Node.SplitButton or Node.CheckBox or Node.Radio) || Has<IUIAutomationLegacyIAccessiblePattern>(e, P.UIA_LegacyIAccessiblePatternId) is not { } p || string.IsNullOrEmpty(p.CurrentDefaultAction.ToString())) return false;
            p.DoDefaultAction();
            return true;
        }
        return n.Type switch
        {
            Node.CheckBox => toggle() || invoke() || legacy(),
            Node.Radio or Node.Tab => select() || invoke() || legacy(),
            Node.ComboBox => open() || invoke(),
            _ => n.IsOn != null && toggle() || invoke() || toggle() || open() || legacy(),
        };
    });
    public Task<bool> Select(Node n) => Do(() => { if (Has<IUIAutomationSelectionItemPattern>(E(n), P.UIA_SelectionItemPatternId) is not { } p) return false; p.Select(); return true; });
    public Task<bool> Open(Node n, bool isOpen) => Do(() =>
    {
        if (Has<IUIAutomationExpandCollapsePattern>(E(n), P.UIA_ExpandCollapsePatternId) is not { } p || p.CurrentExpandCollapseState is var s && s == ExpandCollapseState.ExpandCollapseState_LeafNode) return false;
        if (s != ExpandCollapseState.ExpandCollapseState_Collapsed == isOpen) return true;
        if (isOpen) p.Expand(); else p.Collapse();
        return true;
    });
    public virtual Task<bool> Write(Node n, string text) => Do(() =>
    {
        // Windows's own fields want both signs for a new line. A page has only one.
        if (Has<IUIAutomationValuePattern>(E(n), P.UIA_ValuePatternId) is not { } p || p.CurrentIsReadOnly) return false;
        using var s = new SysFreeStringSafeHandle(Marshal.StringToBSTR(IsPage ? text : text.ReplaceLineEndings("\r\n")), true);
        p.SetValue(s);
        return true;
    });
    /// <summary>Something that gets the keyboard may bring its window along, so this is only for who may have the front.</summary>
    public async Task<bool> Focus(Node n)
    {
        await ToFront();
        return await Do(() => { E(n).SetFocus(); return true; });
    }
    public virtual Task<bool> Raise(Node window) => throw new Failure("there is only this window");
    public async Task<bool> Scroll(Node? n, bool isUp, bool toEnd)
    {
        try
        {
            // Looked up first, because it can mean to read the whole window.
            var (first, end) = await Within(n == null);
            var from = n != null ? E(n) : first;
            // Nothing opens here that could keep it waiting, so when there is no answer nobody knows whether it has moved.
            return await act.Do(() =>
            {
                if (pass.Refusal is { } no) throw new Failure(no);
                for (var e = from; e != null; e = read.Around(e))
                {
                    if (Has<IUIAutomationScrollPattern>(e, P.UIA_ScrollPatternId) is { } p && p.CurrentVerticallyScrollable)
                    {
                        var was = p.CurrentVerticalScrollPercent;
                        if (toEnd) p.SetScrollPercent(-1, isUp ? 0 : 100); // -1: stays as it is
                        else p.Scroll(ScrollAmount.ScrollAmount_NoAmount, isUp ? ScrollAmount.ScrollAmount_LargeDecrement : ScrollAmount.ScrollAmount_LargeIncrement);
                        if (toEnd || Math.Abs(p.CurrentVerticalScrollPercent - was) > 0.0001 || !(isUp ? was <= 0 : was >= 99.99)) return true;
                    }
                    if (Eyes.Key(e) == end) break;
                }
                return false;
            }, 5);
        }
        catch (Eyes.Gone) { return false; }
    }
    public Task<bool> BringIntoView(Node n) => Do(() => { if (Has<IUIAutomationScrollItemPattern>(E(n), P.UIA_ScrollItemPatternId) is not { } p) return false; p.ScrollIntoView(); return true; });
    /// <summary>What can be scrolled when nothing is named, if that <paramref name="isAsked"/>, and the key of the outermost thing that belongs to it.</summary>
    protected abstract Task<(IUIAutomationElement? First, string End)> Within(bool isAsked);

    // MARK: What one sees

    public async Task<bool> IsSeen(Node n)
    {
        if (n.Rect.IsEmpty) return false;
        if (pass.MayTouch && !IsFront) await ComeForward();
        int x = (int)n.Rect.MidX, y = (int)n.Rect.MidY;
        var top = Win.Top(PInvoke.WindowFromPoint(new(x, y)));
        // Behind another program's window nobody can say what one would see there. What lies in the window itself still counts, and before a click it comes to the front.
        if (top.IsNull || !IsHere(top)) return !pass.MayTouch && Win.Frame(Window).Has(x, y) && n.Up().All(p => p.Rect.IsEmpty || p.Type is not (Node.Pane or Node.List or Node.Document or Node.Window or Node.Tree or Node.Grid) || p.Rect.Has(x, y));
        return await read.Do(() =>
        {
            for (var (e, k) = (read.At(x, y), 0); e != null && k < 60; (e, k) = (read.Parent(e), k + 1)) if (Eyes.Key(e) == n.Key) return true;
            return false;
        });
    }
    public async Task<int> Selected()
    {
        if (await Focused() is not { Handle: not null } f) return 0;
        return await read.Do(() =>
        {
            try
            {
                if (Has<IUIAutomationTextPattern>(E(f), P.UIA_TextPatternId)?.GetSelection() is not { } all) return 0;
                var n = 0;
                for (var i = 0; i < all.Length && n < 100_000; i++) n += all.GetElement(i).GetText(100_000).ToString().Length;
                return n;
            }
            catch (COMException) { return 0; }
        });
    }
    public bool HasCopiedSecret => Copied.IsSecret;

    // MARK: With the user's cursor and keyboard

    public abstract Task<bool> ComeForward();
    /// <summary>Brings a window to the front for a step, and leaves a note that it wasn't the user.</summary>
    protected async Task<bool> Bring(HWND h)
    {
        if (Win.Root(Win.Front) != Win.Root(h)) pass.Brings();
        return await Win.ComeForward(h);
    }
    private void Check()
    {
        if (pass.Refusal is { } no) throw new Failure(no);
        if (!pass.MayTouch) throw new NeedsHands();
    }
    /// <summary>In front, or else nothing is pressed.</summary>
    protected async Task<HWND> ToFront()
    {
        Check();
        if (Win.Front is var f && !f.IsNull && IsHere(f)) return f;
        if (!await ComeForward()) throw new Failure("its window doesn’t come to the front, so nothing was pressed");
        Check();
        return Win.Front is var now && !now.IsNull && IsHere(now) ? now : throw new Failure("another window came to the front just now, so nothing was pressed");
    }
    /// <summary>What lies at this place has to be the window itself. Never our own: a yes there is the user's.</summary>
    private void CheckPlace(double x, double y)
    {
        Check();
        var h = Win.Top(PInvoke.WindowFromPoint(new((int)x, (int)y)));
        if (h.IsNull || Win.Pid(h) == Win.Us || !IsHere(h)) throw new Failure("another window lies at that place, so nothing was pressed");
    }
    public async Task Click(double x, double y, int count, bool isRight)
    {
        await ToFront();
        CheckPlace(x, y);
        Send.Click(x, y, count, isRight);
    }
    public async Task Drag(double x, double y, double toX, double toY, bool isRight, double seconds)
    {
        await ToFront();
        CheckPlace(x, y);
        Send.Go(x, y);
        await Task.Delay(20);
        CheckPlace(x, y);
        Send.Hold(isRight, true);
        try
        {
            await Task.Delay(40);
            for (double began = Awake.Now, part = 0; part < 1;)
            {
                Check();
                part = Math.Min(1, (Awake.Now - began) / seconds);
                Send.Go(x + (toX - x) * part, y + (toY - y) * part);
                await Task.Delay(12);
            }
            await Task.Delay(60);
            Check();
        }
        // Let go where it began means: nothing was dragged.
        catch { Send.Go(x, y); throw; }
        finally { Send.Hold(isRight, false); }
    }
    public async Task Wheel(double x, double y, bool isUp)
    {
        await ToFront();
        CheckPlace(x, y);
        Send.Wheel(x, y, isUp);
    }
    private void CheckFront(int typed = 0, HWND expected = default)
    {
        Check();
        if (!IsFront || !expected.IsNull && Win.Front != expected) throw new Failure(typed == 0 ? "another window came to the front just now, so nothing was pressed" : $"another window came to the front, so typing stopped after {typed} characters");
    }
    public async Task Key(string key, double hold)
    {
        var window = await ToFront();
        if (Keys.IsForThePc(key) is { } no) throw new Failure(no);
        var pressed = false;
        await Send.Press(key, hold, () =>
        {
            if (!pressed) { CheckFront(0, window); pressed = true; }
            else { Check(); if (!IsFront) throw new Failure("another window came to the front while the key was held"); }
        });
    }
    public async Task Type(string text)
    {
        var window = await ToFront();
        var late = await Eyes.Do(() => Eyes.Focused() is { } e && Send.IsLate(Eyes.Text(e, UIA_PROPERTY_ID.UIA_ClassNamePropertyId)) ? Win.H(Eyes.Number(e, UIA_PROPERTY_ID.UIA_NativeWindowHandlePropertyId)) : default);
        await Send.Type(text, i => CheckFront(i, window), late);
    }
}

/// <summary>What programs say about the clipboard: password managers mark what they copy, so that nothing keeps it. What is in it isn't read.</summary>
internal static class Copied
{
    private static readonly uint[] always = [.. new[] { "ExcludeClipboardContentFromMonitorProcessing", "Clipboard Viewer Ignore" }.Select(PInvoke.RegisterClipboardFormat)], unless = [.. new[] { "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard" }.Select(PInvoke.RegisterClipboardFormat)];
    public static unsafe bool IsSecret
    {
        get
        {
            if (always.Any(f => PInvoke.IsClipboardFormatAvailable(f))) return true;
            if (!unless.Any(f => PInvoke.IsClipboardFormatAvailable(f)) || !PInvoke.OpenClipboard(default)) return false;
            try
            {
                foreach (var f in unless)
                {
                    var g = new HGLOBAL((nint)PInvoke.GetClipboardData(f).Value);
                    if (g.IsNull || PInvoke.GlobalLock(g) is var p && p == null) continue;
                    try { if (*(uint*)p == 0) return true; } finally { PInvoke.GlobalUnlock(g); }
                }
                return false;
            }
            finally { PInvoke.CloseClipboard(); }
        }
    }
}
