using System.Collections.Concurrent;
using System.Globalization;
using System.Runtime.InteropServices;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using Id = Windows.Win32.UI.Accessibility.UIA_PROPERTY_ID;

namespace Understudy.Windows;

/// <summary>Reads windows the way a screen reader does, with UI Automation. On a thread of its own, because a program that hangs answers late or never, and nothing else may wait for it.</summary>
internal sealed class Eyes
{
    /// <summary>For windows in general. An app or a page that a task works in has some of its own.</summary>
    public static Eyes Shared { get; } = new("everything");
    private readonly string name;
    private BlockingCollection<Action> line = null!;
    private IUIAutomation ui = null!;
    private IUIAutomationCacheRequest raw = null!, all = null!, alone = null!, bare = null!;

    public Eyes(string name) { this.name = name; Start(); }
    private void Start()
    {
        var mine = line = [];
        var t = new Thread(() =>
        {
            // When two threads ask for it in the same moment, Windows gives one of them something that doesn't work.
            for (var tries = 0; ; tries++)
            {
                try { lock (one) GetReady(); break; }
                catch (COMException) when (tries < 20) { Thread.Sleep(50); }
                catch (COMException e) { Later.Trouble(e); break; }
            }
            foreach (var a in mine.GetConsumingEnumerable()) a();
        }) { IsBackground = true, Name = "eyes: " + name };
        t.SetApartmentState(ApartmentState.MTA);
        t.Start();
    }
    private static readonly Lock one = new();
    private void GetReady()
    {
        var u = (IUIAutomation)new CUIAutomation8();
        if (u is IUIAutomation2 two) { two.ConnectionTimeout = 2000; two.TransactionTimeout = 8000; }
        IUIAutomationCacheRequest request(TreeScope scope, IEnumerable<Id> ids, bool isRaw = false)
        {
            var r = u.CreateCacheRequest();
            foreach (var i in ids) r.AddProperty(i);
            r.TreeScope = scope;
            r.TreeFilter = isRaw ? u.RawViewCondition : u.ControlViewCondition;
            return r;
        }
        (ui, raw, all, alone, bare) = (u, request(TreeScope.TreeScope_Element, few, true), request(TreeScope.TreeScope_Subtree, wanted), request(TreeScope.TreeScope_Element, wanted), request(TreeScope.TreeScope_Element | TreeScope.TreeScope_Children, few));
    }
    private bool isClosed;
    /// <summary>What is being done there is still finished, and then the thread ends.</summary>
    public void Close() { isClosed = true; line.CompleteAdding(); }

    /// <summary>Does this on the thread for it. One that takes too long is left alone there, and the next gets a new thread.</summary>
    public async Task<T> Do<T>(Func<T> f, double limit = 15)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        var mine = line;
        try
        {
            mine.Add(() =>
            {
                try { done.TrySetResult(f()); }
                catch (COMException e) { done.TrySetException(Plain(e)); }
                catch (Exception e) when (e is InvalidCastException or ArgumentException or NotImplementedException or UnauthorizedAccessException or TimeoutException or NotSupportedException or NullReferenceException) { done.TrySetException(new Gone(e.GetType().Name)); }
                catch (Exception e) { done.TrySetException(e); }
            });
        }
        catch (InvalidOperationException) { throw new Stopped(); }
        if (await Task.WhenAny(done.Task, Task.Delay(TimeSpan.FromSeconds(limit))) == done.Task) return await done.Task;
        if (line == mine && !isClosed) { mine.CompleteAdding(); Start(); }
        _ = done.Task.ContinueWith(t => t.Exception, TaskContinuationOptions.OnlyOnFaulted);
        throw new Busy("the window isn’t answering right now");
    }
    public Task Do(Action f) => Do(() => { f(); return true; });
    private static Exception Plain(COMException e) => (uint)e.HResult switch
    {
        0x80040200 => new Failure("it is disabled"), // UIA_E_ELEMENTNOTENABLED
        0x80040201 or 0x80010108 or 0x800706BA or 0x80010105 or 0x800706BE => new Gone("it has gone"), // the element, or the program that had it
        0x80131505 or 0x80040202 => new Busy("the window isn’t answering right now"),
        0x80070005 => new Failure("Windows doesn’t let us do that in this window"),
        _ => new Gone($"0x{e.HResult:X8}"),
    };
    /// <summary>What was meant isn't there any more, or can't do that.</summary>
    internal sealed class Gone(string what) : Exception(what);

    // MARK: What it asks for

    private static readonly Id[] few = [Id.UIA_ControlTypePropertyId, Id.UIA_NamePropertyId, Id.UIA_ClassNamePropertyId, Id.UIA_AutomationIdPropertyId, Id.UIA_RuntimeIdPropertyId, Id.UIA_BoundingRectanglePropertyId, Id.UIA_IsOffscreenPropertyId, Id.UIA_NativeWindowHandlePropertyId, Id.UIA_SelectionItemIsSelectedPropertyId, Id.UIA_ValueValuePropertyId, Id.UIA_IsValuePatternAvailablePropertyId, Id.UIA_IsDialogPropertyId, Id.UIA_IsEnabledPropertyId];
    private static readonly Id[] wanted =
    [
        .. few, Id.UIA_HelpTextPropertyId, Id.UIA_HasKeyboardFocusPropertyId, Id.UIA_IsPasswordPropertyId, Id.UIA_AriaRolePropertyId, Id.UIA_CulturePropertyId, Id.UIA_ValueIsReadOnlyPropertyId,
        Id.UIA_ToggleToggleStatePropertyId, Id.UIA_ExpandCollapseExpandCollapseStatePropertyId, Id.UIA_IsInvokePatternAvailablePropertyId, Id.UIA_IsTogglePatternAvailablePropertyId, Id.UIA_IsSelectionItemPatternAvailablePropertyId,
        Id.UIA_IsExpandCollapsePatternAvailablePropertyId, Id.UIA_IsScrollPatternAvailablePropertyId, Id.UIA_IsTextPatternAvailablePropertyId, Id.UIA_IsLegacyIAccessiblePatternAvailablePropertyId, Id.UIA_LegacyIAccessibleDefaultActionPropertyId,
        Id.UIA_LegacyIAccessibleValuePropertyId, Id.UIA_WindowIsModalPropertyId, Id.UIA_IsWindowPatternAvailablePropertyId,
    ];
    internal static bool Flag(IUIAutomationElement e, Id p) { try { return e.GetCachedPropertyValue(p) is true; } catch (COMException) { return false; } }
    internal static string Text(IUIAutomationElement e, Id p) { try { return e.GetCachedPropertyValue(p) as string ?? ""; } catch (COMException) { return ""; } }
    internal static int Number(IUIAutomationElement e, Id p) { try { return e.GetCachedPropertyValue(p) is int i ? i : 0; } catch (COMException) { return 0; } }
    internal static string Key(IUIAutomationElement e) { try { return e.GetCachedPropertyValue(Id.UIA_RuntimeIdPropertyId) is int[] a ? string.Join('.', a) : ""; } catch (COMException) { return ""; } }
    internal static Box Rect(IUIAutomationElement e) { try { return e.GetCachedPropertyValue(Id.UIA_BoundingRectanglePropertyId) is double[] { Length: 4 } r && !double.IsInfinity(r[0]) ? new(r[0], r[1], Math.Max(0, r[2]), Math.Max(0, r[3])) : default; } catch (COMException) { return default; } }
    /// <summary>What lies directly in it. Only for something that came with its children.</summary>
    internal static IEnumerable<IUIAutomationElement> Inside(IUIAutomationElement e)
    {
        IUIAutomationElementArray? c;
        try { c = e.GetCachedChildren(); } catch (COMException) { yield break; }
        if (c == null) yield break;
        for (int i = 0, n = c.Length; i < n; i++) yield return c.GetElement(i);
    }

    /// <summary>A few facts about a window and what lies directly in it.</summary>
    internal IUIAutomationElement Few(HWND h) => ui.ElementFromHandleBuildCache(h, bare) ?? throw new Gone("no window");
    internal IUIAutomationElement Few(IUIAutomationElement e) => e.BuildUpdatedCache(bare) ?? throw new Gone("no element");
    /// <summary>It with everything in it, read at one moment.</summary>
    internal IUIAutomationElement Whole(HWND h) => ui.ElementFromHandleBuildCache(h, all) ?? throw new Gone("no window");
    internal IUIAutomationElement Whole(IUIAutomationElement e) => e.BuildUpdatedCache(all) ?? throw new Gone("no element");
    internal IUIAutomationElement? Focused() { try { return ui.GetFocusedElementBuildCache(alone); } catch (COMException) { return null; } }
    internal IUIAutomationElement? At(int x, int y) { try { return ui.ElementFromPointBuildCache(new System.Drawing.Point(x, y), alone); } catch (COMException) { return null; } }
    internal IUIAutomationElement? Parent(IUIAutomationElement e) { try { return ui.ControlViewWalker.GetParentElementBuildCache(e, alone); } catch (COMException) { return null; } }

    /// <summary>The same, also when that is only a box that screen readers pass over. In Edge and Chrome a list that scrolls often is one.</summary>
    internal IUIAutomationElement? Around(IUIAutomationElement e) { try { return ui.RawViewWalker.GetParentElementBuildCache(e, raw); } catch (COMException) { return null; } }

    /// <summary>For a test: what lies around a thing with this name, and which of it can be scrolled.</summary>
    internal string Way(IUIAutomationElement page, string name)
    {
        List<string> all = [];
        for (var (e, k) = (page.FindFirst(TreeScope.TreeScope_Descendants, ui.CreatePropertyCondition(Id.UIA_NamePropertyId, name)), 0); e != null && k < 12; (e, k) = (Around(e), k + 1))
            all.Add($"{e.CurrentControlType} {e.CurrentClassName} “{e.CurrentName}”{(Reach.Has<IUIAutomationScrollPattern>(e, UIA_PATTERN_ID.UIA_ScrollPatternId) is { } p ? $" scrolls {p.CurrentVerticallyScrollable} {p.CurrentVerticalScrollPercent}" : "")}");
        return string.Join('\n', all);
    }

    /// <summary>For a test: everything around the page, also what screen readers pass over.</summary>
    internal string Tree(HWND window)
    {
        List<string> all = [];
        void add(IUIAutomationElement e, int depth)
        {
            if (all.Count > 250 || depth > 24) return;
            var r = e.CurrentBoundingRectangle;
            all.Add($"{new string(' ', depth)}{e.CurrentControlType} {e.CurrentClassName} #{e.CurrentAutomationId} “{e.CurrentName.ToString().Cut(40)}” {r.left},{r.top} to {r.right},{r.bottom}");
            if ((int)e.CurrentControlType == Understudy.Node.Document && r.bottom - r.top > 200) return;
            for (var c = ui.RawViewWalker.GetFirstChildElement(e); c != null; c = ui.RawViewWalker.GetNextSiblingElement(c)) try { add(c, depth + 1); } catch (COMException x) { all.Add($"0x{x.HResult:X}"); }
        }
        add(ui.ElementFromHandle(window), 0);
        return string.Join('\n', all);
    }

    private const int most = 30_000;
    /// <summary>As the rest of the program knows it, with everything that came along.</summary>
    internal static Node Node(IUIAutomationElement e, bool isPage, bool isDialog = false)
    {
        var left = most;
        // In Firefox everything that lies in something with an answer to a click says that it can be pressed.
        var tells = true;
        if (isPage || isDialog) try { tells = e.CurrentFrameworkId.ToString() != "Gecko"; } catch (COMException) { }
        return Node(e, isPage, isDialog, 0, tells ? null : false, ref left);
    }
    /// <param name="isIn">In Firefox: whether it lies in something that can be pressed.</param>
    private static Node Node(IUIAutomationElement e, bool isPage, bool isDialog, int depth, bool? isIn, ref int left)
    {
        left--;
        var type = Number(e, Id.UIA_ControlTypePropertyId);
        bool hasValue = Flag(e, Id.UIA_IsValuePatternAvailablePropertyId), isReadOnly = Flag(e, Id.UIA_ValueIsReadOnlyPropertyId), isPassword = Flag(e, Id.UIA_IsPasswordPropertyId), hasToggle = Flag(e, Id.UIA_IsTogglePatternAvailablePropertyId),
            hasLegacy = Flag(e, Id.UIA_IsLegacyIAccessiblePatternAvailablePropertyId), canOpen = Flag(e, Id.UIA_IsExpandCollapsePatternAvailablePropertyId), hasSelection = Flag(e, Id.UIA_IsSelectionItemPatternAvailablePropertyId);
        // A text field of a password says nothing of what is in it, and it isn't asked.
        var value = isPassword ? "" : hasValue ? Text(e, Id.UIA_ValueValuePropertyId) : null;
        var legacy = hasLegacy ? Text(e, Id.UIA_LegacyIAccessibleDefaultActionPropertyId) : "";
        var name = Text(e, Id.UIA_NamePropertyId);
        // The words of a question that Firefox shows for a page.
        if (isIn == false && !isPage && type == Understudy.Node.Group && name != "" && !Inside(e).Any()) type = Understudy.Node.Text;
        // Firefox reads the dot before an entry of a list with it.
        if (isIn != null && name.StartsWith("• ", StringComparison.Ordinal)) name = name[2..];
        string? url = null;
        if (type == Understudy.Node.Link)
        {
            url = value is { Length: > 0 } ? value : hasLegacy ? Text(e, Id.UIA_LegacyIAccessibleValuePropertyId) : null;
            if (url == null || !url.Contains(':')) url = null;
            value = null;
        }
        // A page says where it is this way.
        else if (type == Understudy.Node.Document && isPage && string.IsNullOrEmpty(value) && hasLegacy) value = Text(e, Id.UIA_LegacyIAccessibleValuePropertyId);
        // Some lists that open say what is chosen only this way, and some fields only what is written in them.
        else if (!isPage && !hasValue && type == Understudy.Node.ComboBox) value = Chosen(e);
        else if (!isPage && !hasValue && !isPassword && type is Understudy.Node.Edit or Understudy.Node.Document && Flag(e, Id.UIA_IsTextPatternAvailablePropertyId)) value = Written(e);
        var can = Can.None;
        // In Firefox the words around a field can be pressed as well, which only leads into the field.
        var isWords = isPage && type == Understudy.Node.Group && Text(e, Id.UIA_AriaRolePropertyId) == "" && Inside(e).Any(c => Number(c, Id.UIA_ControlTypePropertyId) is Understudy.Node.Edit or Understudy.Node.ComboBox or Understudy.Node.CheckBox or Understudy.Node.Radio or Understudy.Node.Slider or Understudy.Node.Spinner);
        var isEcho = isIn == true && type is Understudy.Node.Text or Understudy.Node.Group or Understudy.Node.Image or Understudy.Node.Pane or Understudy.Node.Custom or Understudy.Node.ListItem or Understudy.Node.List or Understudy.Node.Table or Understudy.Node.DataItem;
        // What only holds entries isn't one. If it listens for a press, that is about what lies in it.
        var isHolder = isIn != null && type is Understudy.Node.Menu or Understudy.Node.MenuBar or Understudy.Node.ToolBar or Understudy.Node.Tabs or Understudy.Node.Tree or Understudy.Node.List or Understudy.Node.Table or Understudy.Node.Grid;
        if (Flag(e, Id.UIA_IsInvokePatternAvailablePropertyId) && !isWords && !isEcho && !isHolder || !isPage && legacy != "" && type is Understudy.Node.Button or Understudy.Node.Link or Understudy.Node.MenuItem or Understudy.Node.SplitButton) can |= Can.Press;
        if (hasToggle) can |= Can.Toggle;
        if (hasSelection) can |= Can.Select;
        var state = canOpen ? Number(e, Id.UIA_ExpandCollapseExpandCollapseStatePropertyId) : 3;
        if (canOpen && state != 3) can |= Can.Open;
        // A list on a page, or a closed dropdown in an app, often says that it can be written into when it can't. Only what holds a text or an edit box can.
        var isList = type == Understudy.Node.ComboBox && !Flag(e, Id.UIA_IsTextPatternAvailablePropertyId) && (isPage || !Inside(e).Any(c => Number(c, Id.UIA_ControlTypePropertyId) == Understudy.Node.Edit && !Flag(c, Id.UIA_ValueIsReadOnlyPropertyId)));
        if ((hasValue && !isReadOnly && !isList || isPassword) && type is Understudy.Node.Edit or Understudy.Node.Document or Understudy.Node.ComboBox or Understudy.Node.Spinner or Understudy.Node.Custom or Understudy.Node.Group or Understudy.Node.Text && !(type == Understudy.Node.Document && isPage && depth == 0)) can |= Can.Write;
        if (Flag(e, Id.UIA_IsScrollPatternAvailablePropertyId)) can |= Can.Scroll;
        var toggle = hasToggle ? Number(e, Id.UIA_ToggleToggleStatePropertyId) : -1;
        var n = new Node
        {
            Key = Key(e), Type = type, Aria = Text(e, Id.UIA_AriaRolePropertyId).ToLowerInvariant(), Name = name, Help = Text(e, Id.UIA_HelpTextPropertyId), Value = value, Id = Text(e, Id.UIA_AutomationIdPropertyId), Class = Text(e, Id.UIA_ClassNamePropertyId), Url = url,
            Language = Language(Number(e, Id.UIA_CulturePropertyId)), Rect = Rect(e), IsEnabled = Flag(e, Id.UIA_IsEnabledPropertyId), HasKeyboard = Flag(e, Id.UIA_HasKeyboardFocusPropertyId), IsSelected = hasSelection && Flag(e, Id.UIA_SelectionItemIsSelectedPropertyId),
            IsPassword = isPassword, IsReadOnly = hasValue && isReadOnly, IsOn = toggle switch { 1 => true, 0 or 2 => false, _ => null }, IsOpen = state switch { 0 => false, 1 or 2 => true, _ => null }, Can = can, Handle = e,
            IsDialog = isDialog || Flag(e, Id.UIA_IsDialogPropertyId) || type == Understudy.Node.Window && depth > 0 && (Flag(e, Id.UIA_WindowIsModalPropertyId) || Text(e, Id.UIA_ClassNamePropertyId) == "#32770"),
        };
        if (depth < 120) foreach (var c in Inside(e)) { if (left <= 0) break; n.Add(Node(c, isPage, false, depth + 1, isIn == null ? null : isIn == true || can.HasFlag(Can.Press), ref left)); }
        return n;
    }
    private static string? Chosen(IUIAutomationElement e)
    {
        try { return (e.GetCurrentPattern(UIA_PATTERN_ID.UIA_SelectionPatternId) as IUIAutomationSelectionPattern)?.GetCurrentSelection() is { Length: > 0 } s ? s.GetElement(0).CurrentName.ToString() : null; } catch (COMException) { return null; }
    }
    private static string? Written(IUIAutomationElement e)
    {
        try { return (e.GetCurrentPattern(UIA_PATTERN_ID.UIA_TextPatternId) as IUIAutomationTextPattern)?.DocumentRange.GetText(200_000).ToString(); } catch (COMException) { return null; }
    }
    private static readonly ConcurrentDictionary<int, string> languages = [];
    private static string Language(int id) => id is 0 or 0x7F or 0x1000 ? "" : languages.GetOrAdd(id, i => { try { return CultureInfo.GetCultureInfo(i).TwoLetterISOLanguageName; } catch (CultureNotFoundException) { return ""; } });
}
