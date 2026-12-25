using System.Text;
using Understudy;
using Understudy.Windows;

// look                      the windows on the screen, the top one first
// look "part of a title"    everything in the first window with that title
// look --file x.exe         everything in all windows of that program
// ... --page                a page is told from a window by where its address is
// look --apps               the programs in the Start menu, and what the rules say about each
Console.OutputEncoding = new UTF8Encoding(false);
static string line(Node n) => string.Join(' ', new[]
{
    kind(n.Type), n.Name == "" ? "" : Words.Quote(n.Name.Cut(120)), n.Value == null ? "" : $"value={Words.Quote(n.Value.Cut(200))}", n.Url == null ? "" : $"url={n.Url.Cut(200)}", n.Id == "" ? "" : $"id={n.Id.Cut(80)}", n.Class == "" ? "" : $"class={n.Class.Cut(100)}",
    n.Aria == "" ? "" : $"aria={n.Aria}", n.Help == "" ? "" : $"help={Words.Quote(n.Help.Cut(80))}", n.Can == Can.None ? "" : $"[{n.Can}]", n.HasKeyboard ? "KEYBOARD" : "", n.IsEnabled ? "" : "off", n.IsSelected ? "selected" : "", n.IsPassword ? "password" : "", n.IsReadOnly ? "readonly" : "",
    n.IsDialog ? "DIALOG" : "", n.IsOn is { } on ? $"on={on}" : "", n.IsOpen is { } open ? $"open={open}" : "", n.Language, $"({n.Rect.X},{n.Rect.Y} {n.Rect.Width}x{n.Rect.Height})", $"#{n.Key}",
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
}
