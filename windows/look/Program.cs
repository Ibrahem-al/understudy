using System.Text;
using Understudy;
using Understudy.Windows;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;

// look                      the windows on the screen, the top one first
// look "part of a title"    everything in the first window with that title
// look --file x.exe         everything in all windows of that program
// ... --page                a page is told from a window by where its address is, and what the browser says of its state comes along
// ... --open "name"      opens the list with this name first, and shows all that is in it then, also what is not meant for screen readers
// look --apps               the programs in the Start menu, and what the rules say about each
Console.OutputEncoding = new UTF8Encoding(false);
static string line(Node n) => string.Join(' ', new[]
{
    kind(n.Type), n.Name == "" ? "" : Words.Quote(n.Name.Cut(120)), n.Value == null ? "" : $"value={Words.Quote(n.Value.Cut(200))}", n.Url == null ? "" : $"url={n.Url.Cut(200)}", n.Id == "" ? "" : $"id={n.Id.Cut(80)}", n.Class == "" ? "" : $"class={n.Class.Cut(100)}",
    n.Aria == "" ? "" : $"aria={n.Aria}", n.Help == "" ? "" : $"help={Words.Quote(n.Help.Cut(80))}", n.Can == Can.None ? "" : $"[{n.Can}]", n.HasKeyboard ? "KEYBOARD" : "", n.IsEnabled ? "" : "off", n.IsSelected ? "selected" : "", n.IsPassword ? "password" : "", n.IsReadOnly ? "readonly" : "",
    n.IsDialog ? "DIALOG" : "", n.IsOn is { } on ? $"on={on}" : "", n.IsOpen is { } open ? $"open={open}" : "", n.Handle is IUIAutomationElement e ? $"{(Eyes.Flag(e, UIA_PROPERTY_ID.UIA_IsTextPatternAvailablePropertyId) ? "text" : "")} {(Eyes.Text(e, UIA_PROPERTY_ID.UIA_LegacyIAccessibleDefaultActionPropertyId) is { Length: > 0 } act ? $"action={act}" : "")}".Trim() : "", n.Language, $"({n.Rect.X},{n.Rect.Y} {n.Rect.Width}x{n.Rect.Height})", $"#{n.Key}",
}.Where(s => s != ""));
static string kind(int t) => typeof(Node).GetFields().FirstOrDefault(f => f is { IsLiteral: true } && f.FieldType == typeof(int) && (int)f.GetRawConstantValue()! == t)?.Name ?? $"{t}";
static void print(Node n, int depth) { Console.WriteLine(new string(' ', depth * 2) + line(n)); foreach (var c in n.Children) print(c, depth + 1); }

if (args is ["--apps"])
{
    var programs = new Programs();
    await programs.Read();
    Rules.Apps = programs;
    foreach (var e in programs.All.OrderBy(a => a.Title)) Console.WriteLine($"{e.Title} | {e.Path} | {string.Join(", ", e.Names)}{(e.IsBrowser ? " | browser" : "")}{(e.IsInstalled ? "" : " | not installed")} | {Rules.TheirApp(e.Path) ?? "may be used"}");
    return;
}
var isPage = args.Contains("--page");
args = [.. args.Where(a => a != "--page")];
var o = Array.IndexOf(args, "--open");
var open = o >= 0 ? args[o + 1] : null;
if (open != null) args = [.. args.Where((_, k) => k != o && k != o + 1)];
var all = Win.All();
if (args.Length == 0) { foreach (var h in all) Console.WriteLine($"{Win.N(h):X} {Win.Class(h)} {Words.Quote(Win.Title(h))} {Win.Program(Win.Real(h))} {Win.Frame(h)}{(Win.IsProper(h) ? "" : " (no window of an app)")}{(Win.IsMinimised(h) ? " minimised" : "")}"); return; }
var some = args is ["--file", var f] ? all.Where(h => (Win.File(Win.Real(h)) ?? "").EndsWith(f, StringComparison.OrdinalIgnoreCase)).ToList() : [.. all.Where(h => Win.Title(h).Contains(args[0], StringComparison.OrdinalIgnoreCase)).Take(1)];
if (some.Count == 0) { Console.Error.WriteLine("no such window"); Environment.ExitCode = 1; return; }
foreach (var h in some)
{
    Console.WriteLine($"=== {Win.Class(h)} {Words.Quote(Win.Title(h))} owner={Win.N(Win.Owner(h)):X}");
    // The first look only wakes a browser up: it builds all this for whoever asks.
    await Eyes.Shared.Do(() => Eyes.Shared.Whole(h));
    await Task.Delay(1500);
    print(await Eyes.Shared.Do(() => Eyes.Node(Eyes.Shared.Whole(h), isPage)), 0);
    if (open != null) Console.WriteLine(await Eyes.Shared.Do(() =>
    {
        if (Eyes.Node(Eyes.Shared.Whole(h), isPage).All().FirstOrDefault(n => n.Type == Node.ComboBox && n.Name == open) is not { Handle: IUIAutomationElement e }) return $"no list {open}";
        if (Reach.Has<IUIAutomationExpandCollapsePattern>(e, UIA_PATTERN_ID.UIA_ExpandCollapsePatternId) is not { } p) return "it doesn't open";
        p.Expand();
        Thread.Sleep(1500);
        var all = new StringBuilder($"^^^ {open} is {p.CurrentExpandCollapseState} now\n");
        var walker = ((IUIAutomation)new CUIAutomation8()).RawViewWalker;
        void walk(IUIAutomationElement x, int depth)
        {
            all.AppendLine($"{new string(' ', depth * 2)}{x.CurrentControlType} {Words.Quote(x.CurrentName.ToString())} aria={x.CurrentAriaRole} control={x.CurrentIsControlElement} off={x.CurrentIsOffscreen} select={Reach.Has<IUIAutomationSelectionItemPattern>(x, UIA_PATTERN_ID.UIA_SelectionItemPatternId) != null}");
            for (var c = walker.GetFirstChildElement(x); c != null && depth < 6; c = walker.GetNextSiblingElement(c)) walk(c, depth + 1);
        }
        walk(e, 0);
        foreach (var w in Win.All().Where(w => Win.Pid(w) == Win.Pid(h))) all.AppendLine($"{Win.N(w):X} {Win.Class(w)} {Words.Quote(Win.Title(w))} {Win.Frame(w)}");
        p.Collapse();
        return all.ToString();
    }));
    if (!isPage) continue;
    // The page has a window of its own in some browsers.
    List<HWND> inner = [];
    PInvoke.EnumChildWindows(h, (c, _) => { inner.Add(c); return true; }, 0);
    foreach (var c in inner)
    {
        var n = await Eyes.Shared.Do(() => { try { return Eyes.Node(Eyes.Shared.Few(c), true); } catch (Exception) { return null; } });
        Console.WriteLine($"--- {Win.N(c):X} {Win.Class(c)} {(PInvoke.IsWindowVisible(c) ? "" : "hidden ")}{Win.Frame(c)} {(n == null ? "" : line(n))}");
    }
    foreach (var n in (await Eyes.Shared.Do(() => Eyes.Node(Eyes.Shared.Whole(h), true))).All().Where(n => n.Type is Node.Document or Node.Tab || n.Class is "ReloadButton" || n.Id is "reload-button" or "stop-button" or "tabbrowser-tabs"))
        Console.WriteLine($"+++ {line(n)}\n    " + await Eyes.Shared.Do(() => string.Join(" | ", new[] { UIA_PROPERTY_ID.UIA_AriaPropertiesPropertyId, UIA_PROPERTY_ID.UIA_LegacyIAccessibleStatePropertyId, UIA_PROPERTY_ID.UIA_ItemStatusPropertyId, UIA_PROPERTY_ID.UIA_FullDescriptionPropertyId, UIA_PROPERTY_ID.UIA_FrameworkIdPropertyId, UIA_PROPERTY_ID.UIA_ProviderDescriptionPropertyId }.Select(p => { try { return $"{((IUIAutomationElement)n.Handle!).GetCurrentPropertyValue(p)}"; } catch (Exception e) { return $"0x{e.HResult:X}"; } }))));
}
