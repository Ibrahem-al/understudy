namespace Understudy;

/// <summary>What a control lets others do without the cursor.</summary>
[Flags] public enum Can { None = 0, Press = 1, Toggle = 2, Select = 4, Open = 8, Write = 16, Scroll = 32, Default = 64 }

/// <summary>One thing in a window, as Windows describes it to screen readers. Read all at once, so it says how it was at that moment.</summary>
public sealed class Node
{
    /// <summary>The same for the same thing, as long as it is there.</summary>
    public string Key { get; init; } = "";
    /// <summary>Windows's own number for its kind.</summary>
    public int Type { get; init; }
    /// <summary>On a page: the role that the page gives it.</summary>
    public string Aria { get; init; } = "";
    public string Name { get; init; } = "";
    public string Help { get; init; } = "";
    public string? Value { get; init; }
    /// <summary>The program's or the page's own name for it.</summary>
    public string Id { get; init; } = "";
    public string Class { get; init; } = "";
    /// <summary>Where a link leads.</summary>
    public string? Url { get; init; }
    public string Language { get; init; } = "";
    /// <summary>On the screen, in its pixels.</summary>
    public Box Rect { get; set; }
    public bool IsEnabled { get; init; } = true;
    public bool HasKeyboard { get; set; }
    public bool IsSelected { get; init; }
    public bool IsPassword { get; init; }
    public bool IsReadOnly { get; init; }
    public bool IsDialog { get; init; }
    public bool? IsOn { get; init; }
    public bool? IsOpen { get; init; }
    public Can Can { get; init; }
    public Node? Parent { get; private set; }
    public List<Node> Children { get; } = [];
    /// <summary>The real thing, for the part that works with Windows.</summary>
    public object? Handle { get; init; }

    public Node Add(params ReadOnlySpan<Node> some) { foreach (var n in some) { n.Parent = this; Children.Add(n); } return this; }
    public IEnumerable<Node> Up() { for (var p = Parent; p != null; p = p.Parent) yield return p; }
    /// <summary>This and everything in it, in the order of the page.</summary>
    public IEnumerable<Node> All()
    {
        var left = new Stack<Node>([this]);
        while (left.TryPop(out var n)) { yield return n; for (var i = n.Children.Count - 1; i >= 0; i--) left.Push(n.Children[i]); }
    }
    public bool IsIn(Node other) { for (var p = this; p != null; p = p.Parent) if (p.Key == other.Key) return true; return false; }

    // Windows's numbers.
    public const int Button = 50000, Calendar = 50001, CheckBox = 50002, ComboBox = 50003, Edit = 50004, Link = 50005, Image = 50006, ListItem = 50007, List = 50008, Menu = 50009, MenuBar = 50010, MenuItem = 50011, Progress = 50012, Radio = 50013, ScrollBar = 50014,
        Slider = 50015, Spinner = 50016, StatusBar = 50017, Tabs = 50018, Tab = 50019, Text = 50020, ToolBar = 50021, ToolTip = 50022, Tree = 50023, TreeItem = 50024, Custom = 50025, Group = 50026, Thumb = 50027, Grid = 50028, DataItem = 50029, Document = 50030,
        SplitButton = 50031, Window = 50032, Pane = 50033, Header = 50034, HeaderItem = 50035, Table = 50036, TitleBar = 50037, Separator = 50038;
}

/// <summary>Turns what is in a window into the text the model reads, with a number for each control. A control keeps its number for as long as it is there.</summary>
public sealed class Reading(bool isPage)
{
    private readonly Dictionary<string, int> ids = [];
    private readonly Dictionary<int, Node> nodes = [];
    private List<Node> roots = [];
    /// <summary>Where places are counted from: the corner of the page, or of the window in front.</summary>
    public (double X, double Y) Origin { get; private set; }

    public int IdOf(Node n) { if (!ids.TryGetValue(n.Key, out var i)) ids[n.Key] = i = ids.Count + 1; nodes[i] = n; return i; }
    /// <summary>What is there now. Numbers of what has gone find nothing any more.</summary>
    public void Take(List<Node> all)
    {
        roots = all;
        nodes.Clear();
        foreach (var n in all.SelectMany(r => r.All())) if (ids.TryGetValue(n.Key, out var i)) nodes[i] = n;
        Origin = all.FirstOrDefault() is { } f ? (f.Rect.X, f.Rect.Y) : default;
    }
    public IReadOnlyList<Node> Roots => roots;
    /// <summary>Places in the text are told as they are in the picture of the window. A page in the user's browser has none.</summary>
    private double Scale => isPage || roots.FirstOrDefault() is not { } f ? 1 : Picture.ScaleOf(f.Rect.Width, f.Rect.Height);
    public Node? Of(int id) => nodes.GetValueOrDefault(id);
    public Node? Same(Node n) => roots.SelectMany(r => r.All()).FirstOrDefault(x => x.Key == n.Key);
    /// <summary>What has the keyboard, as far as it was seen.</summary>
    public Node? Focused => roots.SelectMany(r => r.All()).LastOrDefault(n => n.HasKeyboard);
    /// <summary>Leaves the keyboard only to the one that gets the keys. In some windows several things say that they have it, such as the empty panes around the text in Notepad and those in File Explorer.</summary>
    /// <param name="key">What Windows says has it, wherever that is. Null when it doesn't say, and then what they say themselves has to do.</param>
    public static void GiveKeyboard(IEnumerable<Node> roots, string? key) { if (key != null) foreach (var n in roots.SelectMany(r => r.All())) n.HasKeyboard = n.Key == key; }

    // MARK: Kinds

    /// <summary>What it is, in a word the model and the rules know, or null for what only holds other things or shows a text.</summary>
    public string? Role(Node n) => isPage ? OnPage(n) : InApp(n);
    private static bool IsPressed(Node n) => (n.Can & (Can.Press | Can.Toggle)) != 0;
    private static bool IsWritten(Node n) => n.Can.HasFlag(Can.Write) && !n.IsReadOnly || n.IsPassword;
    private static string? InApp(Node n) => n.Type switch
    {
        Node.Button when !IsPressed(n) && n.Can.HasFlag(Can.Open) => "menu button",
        Node.Button or Node.SplitButton => "button", Node.CheckBox => "checkbox", Node.Radio => "radio", Node.ComboBox => IsWritten(n) ? "field" : "select", Node.Edit => "field", Node.Slider => "slider", Node.Link => "link", Node.MenuItem => "menu item",
        Node.Spinner => "stepper", Node.Tab => "tab", Node.ListItem or Node.DataItem or Node.TreeItem => "row", Node.Window => "window",
        Node.Document => IsWritten(n) ? "field" : null,
        Node.HeaderItem when IsPressed(n) => "button",
        Node.Pane or Node.Group or Node.Custom or Node.Text or Node.Image when IsWritten(n) => "field",
        Node.Pane or Node.Group or Node.Custom or Node.Text or Node.Image when n.Can.HasFlag(Can.Toggle) => "checkbox",
        Node.Pane or Node.Group or Node.Custom or Node.Text or Node.Image when n.Can.HasFlag(Can.Press) => "button",
        _ => null,
    };
    private static readonly HashSet<string> cells = Words.Set("cell gridcell columnheader rowheader"), blocks = Words.Set("heading paragraph article listitem list row table grid dialog alertdialog region main navigation banner contentinfo complementary form search blockquote figure separator option treeitem");
    private static bool IsCell(Node n) => cells.Contains(n.Aria);
    private static string? OnPage(Node n) => n.Type switch
    {
        Node.Link => "link",
        Node.Button when n.Aria == "switch" => "switch",
        Node.Button when !IsPressed(n) && n.Can.HasFlag(Can.Open) || n.Aria is "combobox" && n.Type == Node.Button => "button",
        Node.Button or Node.SplitButton => "button", Node.CheckBox => n.Aria == "switch" ? "switch" : "checkbox", Node.Radio => "radio", Node.ComboBox => IsWritten(n) ? "field" : "select", Node.Edit => n.IsReadOnly && !n.IsPassword ? null : "field",
        Node.Slider or Node.Spinner => "slider", Node.MenuItem => "menuitem", Node.Tab => "tab", Node.TreeItem => "treeitem",
        Node.ListItem when n.Can.HasFlag(Can.Select) || n.Aria == "option" => "option",
        Node.Document => null,
        _ when IsWritten(n) && !IsCell(n) => "field",
        _ when n.Aria == "row" && n.Can.HasFlag(Can.Press) => "row",
        _ when n.Can.HasFlag(Can.Toggle) => "checkbox",
        _ when n.Can.HasFlag(Can.Press) => "clickable",
        _ => null,
    };
    private bool HasControls(Node n) => n.Children.Any(c => Role(c) is not null and not "window" || HasControls(c));

    /// <summary>How much of a text is shown.</summary>
    public const int Shown = 3000;
    private static string Long(string s) => s.Length > Shown ? $"{s.Cut(Shown)}… (cut here: the first {Shown} of {s.Length} characters)" : s;
    private static string Clean(string? s) => s == null ? "" : Rx.Replace(s, @"\s+", " ", false).Trim();
    private static string Ellipsis(string s, int most) => s.Length > most ? s.Cut(most) + "…" : s;
    private static string FirstOf(params string?[] all) => all.FirstOrDefault(s => !string.IsNullOrWhiteSpace(s)) ?? "";

    /// <summary>What stands on it, or in it.</summary>
    public string Label(Node n) => Clean(FirstOf(n.Name, n.Type is Node.Edit or Node.Document or Node.ComboBox || IsWritten(n) ? "" : string.Join(' ', Texts(n)), n.Help));
    private static IEnumerable<string> Texts(Node n, int depth = 0)
    {
        if (depth > 0 && n.IsPassword) return [];
        var own = depth == 0 && n.Children.Count > 0 && n.Name == "" ? "" : FirstOf(n.Type is Node.Edit or Node.Document or Node.ComboBox ? n.Value : null, n.Name);
        // The title of a dialog and what it asks are two things, and both count.
        if (n.IsDialog || n.Type == Node.Window || n.Aria is "dialog" or "alertdialog") return new[] { n.Name }.Where(t => t != "").Concat(depth < 8 ? n.Children.SelectMany(c => Texts(c, depth + 1)) : []).Distinct();
        // A thing is named after what is in it, so that is only said once.
        return own != "" && (n.Children.Count == 0 || n.Type is not (Node.Group or Node.Pane or Node.Custom or Node.List or Node.Table or Node.Grid or Node.Document or Node.ListItem or Node.DataItem or Node.TreeItem)) ? [own]
            : depth < 8 ? (own != "" && !n.Children.Any(c => Texts(c, depth + 1).Any()) ? [own] : n.Children.SelectMany(c => Texts(c, depth + 1))) : [];
    }

    // MARK: An app

    private static readonly HashSet<int> skipped = [Node.ScrollBar, Node.Thumb, Node.TitleBar, Node.Separator, Node.ToolTip];
    /// <summary>So many parts of a window are read.</summary>
    private const int most = 700;
    /// <summary>All of the windows, the one in front first. <paramref name="others"/> are only named.</summary>
    public View App(IReadOnlyList<Node> windows, IReadOnlyList<Node> others)
    {
        var v = new View();
        int count = 0;
        var scale = Scale;
        // A window that holds too much is read the way they see it: without what is scrolled away, and what has the keyboard comes first.
        bool isBig = false, isCut = false;
        HashSet<Node> way = [];
        // The part of a long row of things that lies where the window is.
        List<Node> near(List<Node> all, Box seen)
        {
            int first = all.FindIndex(n => n.Rect.Meets(seen)), last = all.FindLastIndex(n => n.Rect.Meets(seen));
            // What only holds other things may have no size of its own.
            if (all.Count <= 40) return [.. all.Where(n => n.Rect.IsEmpty || n.Rect.Meets(seen))];
            // Some between them have none, such as the day between two messages, or a row that isn't loaded.
            if (first >= 0) return all[first..(last + 1)];
            if (all.Exists(n => !n.Rect.IsEmpty)) return [];
            // Their places don't tell. Then both ends, because a chat begins at one of them, and no more than there is room for: the newest must not be what is cut off.
            isCut = true;
            var room = most - count - 10;
            if (room <= 0) return [];
            static int size(Node n) => 1 + n.Children.Sum(size);
            static List<Node> some(IEnumerable<Node> rows, int room) { var n = 0; return [.. rows.TakeWhile(r => (n += size(r)) <= room)]; }
            var end = some(Enumerable.Reverse(all), room * 3 / 4);
            end.Reverse();
            return [.. some(all.Take(all.Count - end.Count), room / 4), .. end];
        }
        IEnumerable<Node> parts(IReadOnlyList<Node> all, Box seen) => isBig ? all.Where(way.Contains).Concat(near([.. all], seen).Where(n => !way.Contains(n))) : all;
        void walk(Node n, int depth, Box seen)
        {
            if (++count >= most) { isCut = true; return; }
            if (depth >= 40 || skipped.Contains(n.Type)) return;
            if (n.Can.HasFlag(Can.Scroll) && !n.Rect.IsEmpty) seen = seen.And(n.Rect);
            var pad = new string(' ', Math.Min(depth / 2, 6));
            if (depth > 0 && (n.IsDialog || n.Type == Node.Window)) v.Lines.Add(pad + "-- dialog on top --");
            if (n.Type != Node.Window && Role(n) is { } kind)
            {
                var i = IdOf(n);
                var label = Label(n);
                IEnumerable<Node> inside = n.Children;
                bool named = label != "", hasControls = kind == "row" && HasControls(n);
                var line = $"{pad}[{i} {kind}";
                if (kind == "row") { var t = string.Join(" | ", Texts(n).Select(Clean).Where(s => s != "").Distinct()); if (t == "") t = label; line += $" \"{t.Cut(200)}\""; named = t != ""; inside = hasControls ? n.Children.SelectMany(Controls) : []; }
                else if (named) line += $" \"{label.Cut(90)}\"";
                if (n.IsOn is { } on && kind != "row") line += on ? " (on)" : " (off)"; else if (kind is "checkbox") line += " (off)";
                if (kind is "field" or "select") { line += $" = \"{(IsKept(n) ? n.Value is { Length: > 0 } ? "•••" : "" : Long(n.Value ?? "").Replace("\r\n", "\n").Replace('\r', '\n').Replace("\n", "\\n"))}\""; named = true; inside = kind == "field" ? (n.Type == Node.ComboBox && n.IsOpen == true ? n.Children.Where(c => c.Type != Node.Edit) : []) : n.IsOpen == true ? n.Children : []; }
                else if (kind is "slider" or "stepper") line += $" = {(string.IsNullOrEmpty(n.Value) ? "?" : n.Value)}";
                else if (kind is not "row" and not "menu item") inside = HasControls(n) ? n.Children : [];
                if (n.IsPassword) line += " (password)";
                if (n.IsSelected || kind == "radio" && n.IsOn == null && n.IsSelected) line += " (selected)";
                if (n.IsOpen is { } open && kind is "row" or "button" or "menu button" && n.IsOpen == true) line += " (open)";
                if (!n.IsEnabled) line += " (disabled)";
                var r = Place(n.Rect);
                if (!named && double.IsFinite(r.MidX) && Math.Abs(r.MidX) < 1e5 && Math.Abs(r.MidY) < 1e5) line += $" (no label, at {(int)(r.MidX * scale)},{(int)(r.MidY * scale)})";
                v.Lines.Add(line + "]");
                v.Items.Add(new(i, r, named));
                foreach (var c in parts([.. inside], seen)) walk(c, depth + 1, seen);
                return;
            }
            if (n.Type is Node.Text or Node.HeaderItem or Node.StatusBar && Clean(FirstOf(n.Name, n.Value)) is { Length: > 0 } text) { if (n.Type != Node.StatusBar || n.Children.Count == 0) v.Lines.Add(pad + Long(text)); }
            else if (n.Type == Node.Image && Clean(n.Name) is { Length: > 0 } picture) v.Lines.Add($"{pad}(picture: {picture.Cut(90)})");
            else if (n.Type == Node.Progress) v.Lines.Add($"{pad}(progress: {FirstOf(n.Value, n.Name)})");
            else if (n.Type is Node.Document or Node.Edit && n.Children.Count == 0 && !string.IsNullOrEmpty(n.Value)) v.Lines.Add(pad + Long(n.Value));
            foreach (var c in parts(n.Children, seen)) walk(c, depth + 1, seen);
        }
        void read()
        {
            foreach (var w in windows) { v.Lines.Add(w.Type == Node.Menu ? "-- menu on top --" : w.IsDialog ? $"-- dialog on top -- Window \"{Clean(w.Name)}\"" : $"Window \"{Clean(w.Name)}\""); walk(w, 0, w.Rect.IsEmpty ? new(-1e6, -1e6, 2e6, 2e6) : w.Rect); }
        }
        read();
        if (isCut)
        {
            (isBig, isCut, count, v) = (true, false, 0, new());
            for (var n = Focused; n != null && way.Count < 40; n = n.Parent) way.Add(n);
            read();
            v.Lines.Add($"(This window holds more than can be read at once. {(isCut ? "Only a part of what is on show is listed here" : "Only what is on show is listed here")}, so something can be there that this list doesn't have. Scroll, or use the app's own search, to get to the rest.)");
        }
        if (windows.Count == 0) v.Lines.Add("(no open window)");
        if (others.Count > 0) { v.Lines.Add("Its other windows, by name only. Click one to bring it to the front:"); foreach (var o in others.Take(20)) v.Lines.Add($"[{IdOf(o)} window \"{Clean(o.Name).Cut(120)}\"]"); }
        return v;
    }
    private IEnumerable<Node> Controls(Node n) => Role(n) != null ? [n] : n.Children.SelectMany(Controls);
    private Box Place(Box r) => r with { X = r.X - Origin.X, Y = r.Y - Origin.Y };

    // MARK: A page

    /// <summary>What a page shows, in lines as one sees them. <paramref name="all"/>: also what one has to scroll to.</summary>
    public View Page(Node page, Box window, bool all = false)
    {
        var v = new View();
        var line = new System.Text.StringBuilder();
        Box? last = null;
        int above = 0, below = 0, rows = 0;
        var margin = window.Height * 0.6;
        void flush()
        {
            var t = Rx.Replace(Clean(line.ToString()), @"^\| ?|\|$", "", false).Trim();
            if (t != "") v.Lines.Add(all ? t : Ellipsis(t, 1200));
            line.Clear();
            last = null;
        }
        void put(string s, Box r)
        {
            // What stands beside each other is one line, and what stands below it is the next.
            if (rows == 0 && last is { } l && !(Math.Min(l.Bottom, r.Bottom) - Math.Max(l.Y, r.Y) > 0.5 * Math.Min(l.Height, r.Height) && (r.X >= l.X - 2 || l.Height > r.Height * 1.5))) flush();
            line.Append(' ').Append(s);
            last = r;
        }
        void walk(Node n, int depth)
        {
            if (depth > 200 || n.Type is Node.ScrollBar or Node.Thumb) return;
            var r = n.Rect;
            if (!all && r.Height > 0 && depth > 0)
            {
                if (r.Bottom < window.Y - margin) { above++; return; }
                if (r.Y > window.Bottom + margin) { below++; return; }
            }
            bool isRow = n.Aria == "row", isBlock = !IsCell(n) && rows == 0 && (blocks.Contains(n.Aria) || n.Type is Node.ListItem or Node.List or Node.Table or Node.Grid or Node.TreeItem or Node.Document || n.IsDialog);
            if (isBlock) flush();
            if (n.IsDialog && depth > 0) { v.Lines.Add("-- dialog on top --"); }
            if (IsCell(n)) line.Append(" | ");
            if (n.Aria == "heading") line.Append("# ");
            if (isRow) rows++;
            if (Role(n) is { } role)
            {
                // Something large that can be pressed as a whole, such as a post, is read like the rest of the page.
                var inner = role != "field" && role != "select" && HasControls(n) || role == "clickable" && n.Children.Count > 0 && Label(n).Length > 90;
                var label = inner || role == "row" ? "" : Label(n);
                var i = IdOf(n);
                v.Items.Add(new(i, Place(r), label != "" || inner || role == "row"));
                if (inner || role == "row") { put($"[{i} {role}]", r with { Height = Math.Min(r.Height, 20) }); foreach (var c in n.Children) walk(c, depth + 1); }
                else put(Describe(n, i, role, label), r);
            }
            else if (n.Type == Node.Text && n.Children.Count == 0 || n.Type is Node.Edit && n.IsReadOnly) { if (Clean(FirstOf(n.Name, n.Value)) is { Length: > 0 } t) put(t, r); }
            else if (n.Type == Node.Image && n.Children.Count == 0) { if (Clean(n.Name) is { Length: > 0 } t) put($"(picture: {t.Cut(90)})", r); }
            else if (n.Type == Node.Progress) { if (Clean(FirstOf(n.Value, n.Name)) is { Length: > 0 } t) put(t, r); }
            else if (n.Children.Count == 0) { if (n.Type is Node.Text or Node.HeaderItem or Node.DataItem && Clean(FirstOf(n.Name, n.Value)) is { Length: > 0 } t) put(t, r); }
            else foreach (var c in n.Children) walk(c, depth + 1);
            if (isRow) { rows--; if (rows == 0) flush(); }
            if (isBlock) flush();
        }
        walk(page, 0);
        flush();
        if (above > 0) v.Lines.Insert(0, "(more above: scroll up)");
        if (!all && v.Lines.Count > 400) { v.Lines.RemoveRange(400, v.Lines.Count - 400); below++; }
        if (below > 0) v.Lines.Add("(more below: scroll down)");
        return v;
    }
    private string Describe(Node n, int i, string role, string label)
    {
        var o = $"[{i} {role}";
        if (label != "") o += $" \"{Ellipsis(label, 90)}\"";
        if (role == "field") o += $" = \"{(IsKept(n) ? n.Value is { Length: > 0 } ? "•••" : "" : Ellipsis(Clean(n.Value), 300))}\"" + (n.IsPassword ? " (password)" : "");
        if (role == "select")
        {
            var options = n.All().Where(x => x.Type == Node.ListItem).Select(x => Clean(x.Name)).ToList();
            o += $" = \"{Clean(n.Value)}\"" + (options.Count > 0 ? $" options: {Ellipsis(string.Join(", ", options), 700)}" : "");
        }
        if (role == "slider" && !string.IsNullOrEmpty(n.Value)) o += $" = {n.Value}";
        if (n.IsOn is { } on) o += on ? " (on)" : " (off)"; else if (role is "checkbox" or "switch") o += " (off)";
        if (n.IsSelected && !(role == "radio" && n.IsOn != null)) o += role == "radio" ? " (on)" : " (selected)"; else if (role == "radio" && n.IsOn == null) o += " (off)";
        if (n.IsOpen == true) o += " (expanded)";
        if (!n.IsEnabled) o += " (disabled)";
        if (label == "" && role is not ("field" or "select" or "checkbox" or "radio")) o += $" (no label, at {(int)(n.Rect.MidX - Origin.X)},{(int)(n.Rect.MidY - Origin.Y)})";
        return o + "]";
    }
    /// <summary>What we write around a control ourselves, which is nothing the page says.</summary>
    private const string ours = """\[\d+ (?:button|link|tab|menuitem|checkbox|radio|switch|option|slider|treeitem|field|select|clickable|row)(?=[ \]])|" options: |(?: \((?:on|off|disabled|password|selected|expanded|no label, at -?\d+,-?\d+)\))+\]""";
    /// <summary>Every line with this text, also out of view, with its neighbours while there are few.</summary>
    public (int Count, List<string> Lines) Find(Node page, Box window, string text)
    {
        var q = Clean(text).ToLowerInvariant();
        if (q == "") return (0, []);
        var all = Page(page, window, true).Lines;
        List<int> hits = [];
        var count = 0;
        for (var i = 0; i < all.Count; i++) { var n = Rx.Replace(all[i], ours, " ", false).ToLowerInvariant().Split(q).Length - 1; if (n > 0) { hits.Add(i); count += n; } }
        var near = hits.Count <= 12 ? 1 : 0;
        List<string> found = [];
        var last = -1;
        foreach (var h in hits.Take(60))
            for (var i = Math.Max(last + 1, h - near); i <= Math.Min(all.Count - 1, h + near); i++)
            {
                if (last >= 0 && i > last + 1 && near > 0) found.Add("…");
                var l = all[i];
                var k = Math.Max(0, l.ToLowerInvariant().IndexOf(q, StringComparison.Ordinal) - 200);
                found.Add(l.Length <= 500 ? l : (k > 0 ? "…" : "") + l.Substring(k, Math.Min(500, l.Length - k)) + (k + 500 < l.Length ? "…" : ""));
                last = i;
            }
        if (hits.Count > 60) found.Add($"({hits.Count - 60} more lines with it)");
        return (count, found);
    }

    // MARK: What a step is about

    /// <summary>The thing at a place, counted from the corner: of several the innermost, and of those the one on top.</summary>
    public Node? At(double x, double y)
    {
        double px = x + Origin.X, py = y + Origin.Y;
        // What lies on top comes later. A list or a menu can reach out of what it belongs to.
        for (var i = roots.Count - 1; i >= 0; i--)
        {
            if (!roots[i].Rect.Has(px, py)) continue;
            Node? best = null;
            foreach (var n in roots[i].All()) if (n.Rect.Has(px, py) && !skipped.Contains(n.Type) && (best == null || n.IsIn(best) || n.Rect.Width * n.Rect.Height <= best.Rect.Width * best.Rect.Height)) best = n;
            for (var (p, k) = (best, 0); p != null && k < 6; p = p.Parent, k++) if (Role(p) is { } r) return r is "window" or "row" ? best : p;
            return best;
        }
        return null;
    }
    public Node? Target(Act a) => a.Id is { } i ? Of(i) : a.X is { } x && a.Y is { } y ? At(x, y) : a.Kind is "type" or "key" ? Focused : null;

    /// <summary>The dialog something is in, or null.</summary>
    public static Node? DialogOf(Node n) => n.IsDialog ? n : n.Up().FirstOrDefault(p => p.IsDialog || p.Aria is "dialog" or "alertdialog");
    /// <summary>All of its text, up to a length.</summary>
    public static string TextOf(Node n, int most) { var b = new System.Text.StringBuilder(); foreach (var t in Texts(n)) { if (b.Length > most) break; b.Append(t).Append(' '); } return Clean(b.ToString()).Cut(most); }

    /// <summary>The one entry of an editable dropdown with this name, or null.</summary>
    public Node? Option(Node n, string text)
    {
        if (isPage || n.Type != Node.ComboBox || Role(n) != "field") return null;
        var target = Menus.Bare(text);
        if (target == "") return null;
        static IEnumerable<Node> items(IEnumerable<Node> some) => some.SelectMany(r => r.All()).Where(x => x.Type is Node.ListItem or Node.MenuItem);
        var pool = items([n]).Concat(n.IsOpen == true ? items(roots.Skip(1)) : []).DistinctBy(x => x.Key).Where(o => Menus.Bare(Label(o)) == target).ToList();
        return pool is [var one] ? one : null;
    }

    /// <summary>What the rules need to know about it.</summary>
    /// <param name="marked">What was on show when the window was last marked, or null.</param>
    public Control? About(Act a, string app, HashSet<string>? marked)
    {
        var n = Target(a);
        if (n == null)
        {
            // Return may press a window's button even when nothing in it says that it has the keyboard.
            if (isPage || a.Kind is not ("type" or "key") || a.Id != null || roots.FirstOrDefault() is not { } w || TextOf(w, 1500) is var all && Submits(w, a, all, LanguageOf(w)) is not ({ } main, var may, var maybe)) return null;
            return new Control(submits: main, around: all, language: LanguageOf(w)) { IsGuess = may, IsMay = maybe };
        }
        // The text on a button says less than the button.
        if (a.Kind.Contains("click")) for (var (p, k) = (n, 0); p != null && k < 6; p = p.Parent, k++) if (Role(p) is { } r && r != "window") { if (r != "row" || p == n) n = p; break; }
        var role = Role(n) ?? "";
        var label = Label(n);
        var dialog = DialogOf(n);
        var isField = role == "field" || n.IsPassword;
        if (a.Kind == "set" && a.Text is { } pick && Option(n, pick) != null) role = "select";
        var words = string.Join(' ', label, n.Id, n.Help);
        var (around, language) = (isPage ? Around(n) : dialog != null ? TextOf(dialog, 1500) : "", LanguageOf(n));
        var (submits, isGuess, isMay) = isField || a.Kind is "type" or "key" ? Submits(n, a, around, language) : default;
        var c = new Control(role, (label != "" ? label : Symbol(n)).Cut(200), n.IsPassword || isPage && (a.Kind == "key" || a.Kind == "type" && Rules.IsLines(a.Text)) && (FormOf(n)?.All() ?? (Rules.Searches(label) ? [] : Near(n))).Any(x => x.IsPassword), isField && IsCard(words), isField && (isPage ? IsLong(n) && IsMessage(words) : Rules.IsMessage(label, app)),
            submits, around, dialog != null, language);
        return c with { IsGuess = isGuess, IsMay = isMay, IsOld = marked == null || marked.Contains(n.Key) };
    }
    private static string LanguageOf(Node n) => new[] { n }.Concat(n.Up()).Select(p => p.Language).FirstOrDefault(l => l != "") ?? "";
    /// <summary>A button with only a picture on it often says in its own name what it does.</summary>
    private static string Symbol(Node n) => Rx.Make("(trash|delete|remove|send|share)").Match(n.Id + " " + n.Class) is { Success: true } m ? m.Value : "";
    private static bool IsLong(Node n) => n.Aria is "textbox" or "" && (n.Type != Node.Edit || n.Rect.Height > 34 || (n.Value ?? "").Contains('\n')) || n.Type is Node.Document or Node.Group;
    /// <summary>What isn't told: a password, and what a field for a card or an account has in it. What somebody writes about a card is.</summary>
    private bool IsKept(Node n) => n.IsPassword || (n.Value ?? "").Any(char.IsDigit) && IsCard(string.Join(' ', Label(n), n.Id, n.Help));
    private static bool IsCard(string s) => Rx.Has(s, @"card.?(number|no\b)|\bcvv|\bcvc|\bcc-(number|csc|exp)|security.?code|\biban\b|routing.?number|account.?number|kartennummer|prüfziffer|num[eé]ro de carte|cryptogramme|n[uú]mero de (la )?tarjeta|n[uú]mero do cart|numero (della )?carta|kaartnummer|kortnummer|kontonummer|numer karty|číslo karty|kart numaras|номер карт|رقم البطاقة|מספר כרטיס|カード番号|卡号|卡號|카드 ?번호");
    private static bool IsMessage(string s) => Rx.Has(s, "message|comment|reply|post|chat|write|tweet|happening|e?mail|nachricht|kommentar|antwort|mensaje|comentario|respuesta|mensagem|comentário|messaggio|commento|risposta|bericht|reactie|besked|svar|meddelande|melding|viesti|komment|wiadomo|zpráv|správ|mesaj|yorum|üzenet|μήνυμα|σχόλι|сообщени|комментар|повідомлен|коментар|ответ|pesan|komentar|tin nhắn|bình luận|رسالة|تعليق|הודעה|תגובה|संदेश|टिप्पणी|ข้อความ|メッセージ|コメント|返信|消息|评论|評論|留言|訊息|메시지|댓글");
    private static Node? FormOf(Node n) => n.Up().FirstOrDefault(p => p.Aria is "form" or "search" || p.Aria is "dialog" or "alertdialog");
    /// <summary>What stands on a page after a field and before it, as far as a short text goes. Chrome and Edge tell nobody of a form without a name, nor of a box that is only there for the looks, and so the button that
    /// belongs to a field is only one of those near it.</summary>
    private static List<Node> Near(Node n)
    {
        List<Node> all = [], near = [];
        void go(Node x) { all.Add(x); foreach (var c in x.Children) if (c.Type != Node.Document) go(c); }
        go(n.Up().FirstOrDefault(p => p.Type == Node.Document) ?? n.Up().LastOrDefault() ?? n);
        foreach (var step in new[] { 1, -1 })
            for (int i = all.IndexOf(n) + step, length = 0; i >= 0 && i < all.Count && length <= 1500; i += step) { near.Add(all[i]); if (all[i].Children.Count == 0) length += all[i].Name.Length; }
        return near;
    }
    /// <summary>The button that Return would press here. Windows doesn't say which one that is, so of those that belong to it the one that does the most.</summary>
    private (string? Name, bool IsGuess, bool IsMay) Submits(Node n, Act a, string around, string language)
    {
        // Many a button only works once there is something in the field, and this step puts something in it.
        var fills = a.Kind is "type" or "set" && a.Text?.Any(x => !Rules.IsLines(x.ToString())) == true;
        IEnumerable<string> some(IEnumerable<Node> all) => all.Where(x => x.Type is Node.Button or Node.SplitButton && (x.IsEnabled || fills) && !IsWindowButton(x)).Select(Label).Where(l => l != "");
        List<string> buttons(Node p) => [.. some(p.All()).Take(40)];
        if (isPage)
        {
            if (FormOf(n) is { } form)
            {
                var own = buttons(form);
                var main = Rules.Strictest(own, around, language);
                var box = DialogOf(n);
                var inDialog = box != null && box != form;
                // A button for this form may stand outside of it, such as in a dialog's footer (<button form="f">).
                if (own.All(Rules.IsAside) || inDialog && (main.Name == null || Rules.Press(main.Name, "button", around, language).Is != Is.Ask))
                {
                    var isSearch = Rules.Searches(Label(n));
                    var sameLineOnly = isSearch && (!inDialog || !own.All(Rules.IsAside));
                    bool inOther(Node x) => x.IsIn(form) || DialogOf(x) != box || x.Up().Any(p => p.Aria is "form" or "search" && p != form);
                    bool onLine(Node x) => !sameLineOnly || Math.Abs(x.Rect.MidY - n.Rect.MidY) < 40;
                    var outside = Near(n).Where(x => !inOther(x) && onLine(x)).SelectMany(x => some([x]));
                    if (inDialog) outside = outside.Concat(some(box!.All().Where(x => !inOther(x) && onLine(x))).Take(40));
                    if (Rules.Risky([.. outside.Distinct()], around, language, app: false).Name is { } outsideRisky) return (outsideRisky, !sameLineOnly, true);
                }
                return (main.Name, main.IsGuess, main.IsGuess);
            }
            // Without one it can be any button near it. Return in a search is for the search, so there it is only the nearest box with a button in it, and what stands on the same line.
            var near = Near(n).Where(x => !Rules.Searches(Label(n)) || Math.Abs(x.Rect.MidY - n.Rect.MidY) < 40).SelectMany(x => some([x]));
            foreach (var p in n.Up().Take(8)) { if (p.Type == Node.Document || TextOf(p, 1600).Length > 1500) break; if (buttons(p) is { Count: > 0 } box) { near = box.Concat(near); break; } }
            var found = Rules.Beside([.. near.Distinct()], Label(n), around, language);
            return (found.Name, found.IsGuess, found.Name != null);
        }
        if (DialogOf(n) is not { } dialog) { var beside = Beside(n, fills, language); return (beside.Name, beside.IsGuess, beside.IsGuess); }
        // In a dialog it can be any one of several.
        var all = buttons(dialog);
        if (all.Count > 1 && Rules.Risky(all, around, language).Name is { } risky) return (risky, true, true);
        var strict = Rules.Strictest(all, around, language);
        return (strict.Name, strict.IsGuess, strict.IsGuess);
    }
    /// <summary>What holds things of its own, so that a button in there has nothing to do with a field elsewhere in the window.</summary>
    private static readonly HashSet<int> apart = [Node.TitleBar, Node.MenuBar, Node.Menu, Node.ToolBar, Node.StatusBar, Node.Tabs, Node.List, Node.Tree, Node.Grid, Node.Table, Node.ListItem, Node.DataItem, Node.TreeItem, Node.Header, Node.ComboBox, Node.Spinner, Node.ScrollBar];
    private const string leads = @"search|find|filter|address|location|\bpath\b|\burl\b|go to|go\b.{0,12}\b(file|line|page|folder)|quick open|such|buscar|cherch|cerca|zoek|sök|søg|szukaj|filtr|adress|dirección|indirizzo";
    /// <summary>A window that is no dialog can have a button for Return too, and Windows doesn't say which one that is. So when one of those beside a field needs a yes, it may be that one. Return in a search
    /// or an address is for what belongs to that field, and in a text of several lines it is a new line.</summary>
    private (string? Name, bool IsGuess) Beside(Node n, bool fills, string language)
    {
        if (Role(n) is not ("field" or "checkbox" or "radio" or "select" or "slider" or "stepper") || IsTall(n)) return default;
        var isSearch = Rx.Has(string.Join(' ', Label(n), n.Id, n.Class), leads) || Rules.Searches(Label(n));
        string? other = null;
        IEnumerable<Node> buttons(Node p, Node? but) => p.Children.Where(c => c != but).SelectMany(c => c.Type is Node.Button or Node.SplitButton ? (c.IsEnabled || fills) && !IsWindowButton(c) ? [c] : [] : apart.Contains(c.Type) ? [] : buttons(c, null));
        var last = n;
        foreach (var p in n.Up())
        {
            var some = buttons(p, last).Select(Label).Where(l => l != "").Take(60).ToList();
            // The strictest one counts, also when it stands further away.
            var (name, isSure) = Rules.Risky(some, "", language);
            if (isSure) return (name, true);
            if (!isSearch) other ??= name;
            if (isSearch && some.Count > 0 || apart.Contains(p.Type) || p.Type == Node.Window) break;
            last = p;
        }
        return (other, other != null);
    }
    /// <summary>Whether it is for a text of several lines, as far as one can tell.</summary>
    internal static bool IsTall(Node n) => n.Type == Node.Document || n.Rect.Height > 100 || n.Value?.AsSpan().TrimEnd("\r\n").IndexOfAny('\n', '\r') >= 0;
    /// <summary>A button of the window itself or of a scroll bar, which no key presses.</summary>
    private static bool IsWindowButton(Node n) => n.Parent?.Type is Node.TitleBar or Node.ScrollBar || n.Id is "Minimize" or "Maximize" or "Restore" or "Close" or "Minimize-Restore" or "Maximize-Restore";
    private string Around(Node n)
    {
        var t = "";
        foreach (var p in new[] { n }.Concat(n.Up()).Take(14))
        {
            var s = TextOf(p, 3001);
            if (s.Length > 3000) break;
            if (s != "") t = s;
            if (p.IsDialog || p.Aria is "dialog" or "alertdialog" || Rx.Has(s, "cookie|already exists|overwrit")) break;
        }
        return t;
    }

    /// <summary>The row or box a control belongs to: the smallest one that says more than its buttons do, and then as much as belongs to this control alone. A list that is drawn anew can use the
    /// same button for another row, and then only this tells.</summary>
    public string Row(Act a)
    {
        var me = Target(a) ?? (a.Kind == "menu" ? Focused : null) ?? (a.Id == null && a.Kind is "type" or "key" or "menu" ? roots.FirstOrDefault() : null);
        if (me == null) return "";
        if (a.Kind.Contains("click")) for (var (p, k) = (me, 0); p != null && k < 6; p = p.Parent, k++) if (Role(p) is { } r && r is not ("window" or "row")) { me = p; break; }
        (string Text, string More, bool IsBare, bool HasTwin, bool IsWhole) told(Node p)
        {
            var text = new System.Text.StringBuilder();
            var more = new System.Text.StringBuilder();
            bool isBare = false, hasTwin = false;
            var count = 0;
            void go(Node n, bool isInside)
            {
                if (++count > 4000 || text.Length > 6000) return;
                var role = Role(n);
                var isControl = isInside || role is not null and not ("row" or "field" or "clickable" or "window");
                if (n.Key != me.Key && n.Type == me.Type && n.Name == me.Name && n.Help == me.Help && n.Value == me.Value) hasTwin = true;
                var own = n.IsPassword ? "" : n.Children.Count == 0 || role is "field" or "select" ? FirstOf(role is "field" or "select" ? n.Value : null, n.Name) : "";
                if (own != "") { text.Append(own).Append(' '); if (!isControl && Rx.Is(own, @"[\p{L}\p{N}]")) isBare = true; }
                if (n.Url is { } u) more.Append(' ').Append(u.Cut(300));
                if (n.IsOn is { } on) more.Append(on ? " on" : " off");
                foreach (var c in n.Children) go(c, isControl);
            }
            go(p, false);
            // Time goes by while the user reads the question.
            return (Words.Timeless(Clean(text.ToString())), Clean(more.ToString()), isBare, hasTwin, count <= 4000 && text.Length <= 6000);
        }
        static string all((string Text, string More, bool, bool, bool) s) => s.Text.Cut(5000) + (s.More != "" ? " | " + s.More : "");
        if (DialogOf(me) is { } d && told(d) is { IsWhole: true } box && box.Text.Length <= 1500) return all(box);
        // With a list in front of the keys it is about what is selected there.
        if (me.Type is Node.List or Node.Tree or Node.Grid or Node.Table) return string.Join(" | ", me.All().Where(n => n.IsSelected).Take(20).Select(n => all(told(n))));
        var own = told(me);
        if (Role(me) is "row" or "option" or "treeitem" || me.Type == Node.Window) return all(own);
        var best = "";
        var isKnown = false;
        foreach (var p in me.Up().Take(14))
        {
            // A whole window or page says too much: anything in it can change.
            if (p.Type is Node.Window or Node.Document || p.Parent == null) { if (best == "" && told(p) is { IsWhole: true } w) best = all(w); break; }
            var t = told(p);
            if (best != "" && !t.IsWhole) break;
            if (t.HasTwin) { if (best == "") best = all(t); if (best != "") break; continue; }
            if (t.Text.Length <= own.Text.Length + 1 && t.More.Length <= own.More.Length + 1) continue;
            var isRow = p.Type is Node.ListItem or Node.DataItem or Node.TreeItem || p.Aria is "row" or "listitem" or "article" or "option" or "treeitem";
            if (best != "" && t.Text.Length > (isRow || !isKnown ? 3000 : 400)) break;
            (best, isKnown) = (all(t), isKnown || t.IsBare);
            if (isRow) break;
        }
        return best;
    }

    /// <summary>What a drag ends on.</summary>
    public string Drop(double x, double y) => At(x, y) is not { } n ? "" : string.Join(' ', new[] { n.Name, n.Help }.Concat(n.Type is Node.List or Node.Tree or Node.Grid or Node.Table or Node.Window or Node.Pane or Node.Document ? [] : Texts(n)).Where(s => s != "").Distinct()).Cut(300);
    public HashSet<string> Marked() => [.. roots.SelectMany(r => r.All()).Take(20_000).Select(n => n.Key)];
}
