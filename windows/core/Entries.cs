using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary>Puts one entry into a settings file or takes it out, and leaves every other letter as it was. These files are JSON with comments and with commas at the end, which plain JSON doesn't have.</summary>
public static class Entries
{
    private sealed class Item { public int From, To; public JsonNode? Value; public bool IsObject; public List<Member> Members = []; }
    private sealed class Member { public int From, To; public string Key = ""; public Item Item = null!; public int? Comma; }
    private const string blank = " \t\r\n\uFEFF";

    private ref struct Parser(string text)
    {
        private int at = 0;
        private readonly Failure Wrong(string what) => new($"{what} at character {at}");
        private readonly bool Is(string s) => string.CompareOrdinal(text, at, s, 0, s.Length) == 0;
        private void Space()
        {
            while (true)
            {
                while (at < text.Length && blank.Contains(text[at])) at++;
                if (Is("//")) while (at < text.Length && text[at] != '\n') at++;
                else if (Is("/*")) at = text.IndexOf("*/", at + 2, StringComparison.Ordinal) is >= 0 and var end ? end + 2 : throw Wrong("a comment without an end");
                else return;
            }
        }
        private string Text()
        {
            var from = at;
            if (at >= text.Length || text[at++] != '"') throw Wrong("no text");
            while (true)
            {
                if (at >= text.Length) throw Wrong("a text without an end");
                if (text[at] == '"') break;
                at += text[at] == '\\' ? 2 : 1;
            }
            at++;
            try { return JsonSerializer.Deserialize<string>(text[from..at])!; } catch (JsonException) { throw Wrong("a text that isn't JSON"); }
        }
        private Item One(int depth)
        {
            if (depth > 200) throw Wrong("too much inside each other");
            Space();
            var i = new Item { From = at };
            var c = at < text.Length ? text[at] : '\0';
            if (c is '{' or '[')
            {
                i.IsObject = c == '{';
                var o = i.IsObject ? new JsonObject() : null;
                var a = i.IsObject ? null : new JsonArray();
                i.Value = (JsonNode?)o ?? a;
                for (at++; ;)
                {
                    Space();
                    if (at < text.Length && text[at] == (i.IsObject ? '}' : ']')) break;
                    var m = new Member { From = at };
                    if (i.IsObject) { m.Key = Text(); Space(); if (at >= text.Length || text[at++] != ':') throw Wrong("no colon"); }
                    m.Item = One(depth + 1);
                    m.To = at;
                    // Named twice, the last one counts.
                    if (o != null) o[m.Key] = m.Item.Value; else a!.Add(m.Item.Value);
                    i.Members.Add(m);
                    Space();
                    if (at < text.Length && text[at] == ',') m.Comma = at++;
                    else if (at >= text.Length || text[at] != (i.IsObject ? '}' : ']')) throw Wrong("no comma");
                }
                at++;
            }
            else if (c == '"') i.Value = Text();
            else
            {
                var word = System.Text.RegularExpressions.Regex.Match(text.Substring(at, Math.Min(60, text.Length - at)), @"^(true|false|null|-?\d+(\.\d+)?([eE][+-]?\d+)?)");
                if (!word.Success) throw Wrong("something that isn't JSON");
                try { i.Value = JsonNode.Parse(word.Value); } catch (JsonException) { throw Wrong("something that isn't JSON"); }
                at += word.Length;
            }
            i.To = at;
            return i;
        }
        public Item Whole()
        {
            var i = One(0);
            Space();
            if (at != text.Length) throw Wrong("something after the end");
            return i.IsObject ? i : throw Wrong("no object");
        }
    }
    private static Item Parse(string text) => new Parser(text).Whole();
    private static string Full(string text) => text.Trim([.. blank]) == "" ? "{}\n" : text;

    private static JsonNode? At(JsonNode? o, IEnumerable<string> keys, out bool isThere)
    {
        isThere = true;
        foreach (var k in keys) if (o is JsonObject x && x.TryGetPropertyValue(k, out var inside)) o = inside; else { isThere = false; return null; }
        return o;
    }
    /// <summary>The program that an entry starts. Null when there is no such entry.</summary>
    public static string? Program(string text, params string[] keys)
    {
        var o = At(Parse(Full(text)).Value, keys, out var isThere);
        if (!isThere) return null;
        var c = o is JsonObject x ? x["command"] is JsonArray { Count: > 0 } a ? a[0] : x["command"] : null;
        return c is JsonValue v && v.TryGetValue(out string? s) && s != "" ? s : Something;
    }
    public const string Something = "(something else)";
    public static bool HasObject(string text, params string[] keys) => At(Parse(Full(text)).Value, keys, out _) is JsonObject;

    private static int LineStart(string text, int at) => at == 0 ? 0 : text.LastIndexOf('\n', at - 1) + 1;
    /// <summary>What stands before something in its line, if that is only space. Null when it doesn't begin a line of its own.</summary>
    private static string? Indent(string text, int at) { var from = LineStart(text, at); return from > 0 && string.IsNullOrWhiteSpace(text[from..at]) ? text[from..at] : null; }

    public static string Put(string old, JsonNode value, params string[] keys)
    {
        var text = Full(old);
        Item root = Parse(text), node = root;
        var i = 0;
        for (; i < keys.Length - 1 && node.Members.LastOrDefault(m => m.Key == keys[i]) is { } m; i++) node = m.Item.IsObject ? m.Item : throw new Failure($"\"{keys[i]}\" isn't an object");
        if (node.Members.Any(m => m.Key == keys[i])) throw new Failure($"\"{keys[i]}\" is there already");
        var v = value.DeepClone();
        for (var k = keys.Length - 1; k > i; k--) v = new JsonObject { [keys[k]] = v };
        // As the rest of the file is written.
        var line = text.Contains("\r\n") ? "\r\n" : "\n";
        var unit = (root.Members.Count > 0 ? Indent(text, root.Members[0].From) : null) is { Length: > 0 and < 20 } u && u.All(c => c == u[0]) && u[0] is ' ' or '\t' ? u : "  ";
        string written(string own, bool hasLines)
        {
            var form = new JsonSerializerOptions { WriteIndented = hasLines, NewLine = line, IndentCharacter = unit[0], IndentSize = unit.Length, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
            return $"\"{keys[i]}\": " + v.ToJsonString(form).Replace(line, line + own);
        }
        string fresh;
        if (node.Members.LastOrDefault() is { } last)
        {
            var own = Indent(text, last.From);
            var end = last.Comma + 1 ?? last.To;
            fresh = text[..end] + (last.Comma == null ? "," : "") + (own == null ? " " : line + own) + written(own ?? "", own != null) + (last.Comma == null ? "" : ",") + text[end..];
        }
        else
        {
            // Nothing is in it but perhaps a comment, and that stays.
            var start = LineStart(text, node.From);
            var outer = text[start..node.From] is var before ? before[..(before.Length - before.TrimStart().Length)].Replace("\uFEFF", "") : "";
            var inside = text[(node.From + 1)..(node.To - 1)];
            fresh = text[..(node.From + 1)] + line + outer + unit + written(outer + unit, true) + (string.IsNullOrWhiteSpace(inside) ? line + outer : inside) + text[(node.To - 1)..];
        }
        // Only when it says what it should, and nothing else has changed.
        var wanted = root.Value!.DeepClone();
        var o = wanted.AsObject();
        foreach (var k in keys[..^1]) { if (o[k] is not JsonObject) o[k] = new JsonObject(); o = o[k]!.AsObject(); }
        o[keys[^1]] = value.DeepClone();
        return Checked(fresh, wanted);
    }
    public static string Remove(string text, params string[] keys)
    {
        if (string.IsNullOrWhiteSpace(text)) return text;
        Item root = Parse(text), node = root;
        foreach (var k in keys[..^1]) if (node.Members.LastOrDefault(m => m.Key == k) is { } inner) node = inner.Item; else return text;
        var n = node.Members.FindIndex(m => m.Key == keys[^1]);
        if (n < 0) return text;
        var (it, before, own) = (node.Members[n], n > 0 ? node.Members[n - 1] : null, Indent(text, node.Members[n].From));
        // Only the entry goes, and the comma that belonged to it. Comments around it stay.
        var from = it.From;
        // The line itself only goes when nothing else stands in it.
        var end = it.Comma + 1 ?? it.To;
        var isAlone = own != null && Rx.Is(text[end..(text.IndexOf('\n', end) is >= 0 and var n2 ? n2 : text.Length)], @"^[ \t\r]*(//.*)?$");
        if (isAlone) { from = it.From - own!.Length - 1; if (from > 0 && text[from - 1] == '\r') from--; }
        string fresh;
        if (it.Comma is { } comma)
        {
            var after = end;
            while (!isAlone && after < text.Length && text[after] is ' ' or '\t') after++;
            fresh = text[..from] + (text[it.To..comma].Trim(' ', '\t') == "" ? "" : text[it.To..comma]) + text[after..];
        }
        else if (before is { Comma: { } c })
        {
            if (!isAlone && from > c + 1 && text[from - 1] == ' ') from--;
            fresh = text[..c] + text[(c + 1)..from] + text[it.To..];
        }
        else fresh = text[..from] + text[it.To..];
        var wanted = root.Value!.DeepClone();
        At(wanted, keys[..^1], out _)!.AsObject().Remove(keys[^1]);
        return Checked(fresh, wanted);
    }
    private static string Checked(string fresh, JsonNode wanted) => JsonNode.DeepEquals(Parse(fresh).Value, wanted) ? fresh : throw new Failure("the new text would not be right");
}

/// <summary>The same for the settings of Codex, which are TOML: there a table of its own stands at the end.</summary>
public static class CodexFile
{
    // Some editors on Windows begin a file with a mark of their own.
    private const string ours = @"^\uFEFF?[ \t]*\[mcp_servers\.(understudy|""understudy""|'understudy')";
    private static bool IsTable(string line) => Rx.Is(line, @"^\uFEFF?[ \t]*\[");
    private static bool IsOurs(string line) => Rx.Is(line, ours + @"(\]|\.)");
    private static bool HasNothing(string line) => Rx.Is(line, @"^\s*(#.*)?$");
    private static List<string> Lines(string text)
    {
        List<string> all = [];
        for (var at = 0; at < text.Length;) { var end = text.IndexOf('\n', at) is >= 0 and var n ? n + 1 : text.Length; all.Add(text[at..end]); at = end; }
        return all;
    }
    /// <summary>A line without the comment behind it. A # in a text is none.</summary>
    private static string Said(string line)
    {
        var b = new StringBuilder();
        char quote = '\0';
        for (var i = 0; i < line.Length; i++)
        {
            var c = line[i];
            if (quote == '\0' && c == '#') break;
            if (quote == '"' && c == '\\' && i + 1 < line.Length) { b.Append(c).Append(line[++i]); continue; }
            if (quote == '\0') { if (c is '"' or '\'') quote = c; } else if (c == quote) quote = '\0';
            b.Append(c);
        }
        return b.ToString().TrimEnd('\r', '\n');
    }
    /// <summary>How many lists are still open after this line of ours.</summary>
    private static int Depth(string line, int depth)
    {
        if (line.Contains("\"\"\"") || line.Contains("'''")) throw new Failure("it has a long text in this entry"); // where that ends is not looked for
        foreach (var c in Rx.Replace(Said(line), @"""(\\.|[^""\\])*""|'[^']*'", "")) depth = c == '[' ? depth + 1 : c == ']' ? Math.Max(depth - 1, 0) : depth;
        return depth;
    }
    /// <summary>Whether every mention of the servers is a plain table of its own. In any other form it can't be said for sure where something may stand.</summary>
    public static bool IsPlain(string text) => Lines(text).Select(Said).All(s => !s.Contains("mcp_servers") || Rx.Is(s, @"^\uFEFF?[ \t]*\[mcp_servers\.[^\]]+\][ \t]*$"));

    /// <summary>The program that its entry starts. Null when there is none.</summary>
    public static string? Program(string text)
    {
        bool isIn = false, isThere = false;
        foreach (var line in Lines(text))
        {
            if (IsTable(line)) { isIn = Rx.Is(Said(line), ours + @"\][ \t]*$"); isThere |= isIn; continue; }
            if (isIn && Rx.Make(@"^[ \t]*command[ \t]*=[ \t]*(.*)$", false).Match(Said(line)) is { Success: true } m) return Value(m.Groups[1].Value.TrimEnd());
        }
        return isThere ? Entries.Something : null;
    }
    private static string Value(string s)
    {
        if (s.Length < 2 || s[0] != s[^1] || s[0] is not ('"' or '\'')) return s == "" ? Entries.Something : s;
        if (s[0] == '\'') return s[1..^1];
        try { return JsonSerializer.Deserialize<string>(s) ?? Entries.Something; } catch (JsonException) { return Entries.Something; }
    }
    /// <summary>In single quotes a \ is just a \, which is how people write Windows's paths there.</summary>
    private static string Quote(string s) => s.Contains('\'') || s.Any(char.IsControl) ? JsonSerializer.Serialize(s, new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) : $"'{s}'";

    public static string[] Table(string program) => ["[mcp_servers.understudy]", $"command = {Quote(program)}", "args = [\"mcp\"]"];
    public static string Put(string text, string program)
    {
        var line = text.Contains('\r') ? "\r\n" : "\n";
        var fresh = text + (text == "" ? "" : text.EndsWith('\n') ? line : line + line) + string.Concat(Table(program).Select(l => l + line));
        return Program(fresh) == program ? fresh : throw new Failure("the new text would not be right");
    }
    public static string Remove(string text)
    {
        var lines = Lines(text);
        List<string> kept = [];
        for (var i = 0; i < lines.Count;)
        {
            if (!IsOurs(lines[i])) { kept.Add(lines[i++]); continue; }
            var end = i;
            // A line inside a list can begin with a [ as well.
            for (var depth = 0; end < lines.Count && (depth > 0 || !IsTable(lines[end]) || IsOurs(lines[end])); end++) if (depth > 0 || !IsTable(lines[end])) depth = Depth(lines[end], depth);
            // A comment after our last line belongs to what comes next.
            var last = end - 1;
            while (HasNothing(lines[last])) last--;
            List<string> rest = [.. lines[(last + 1)..end]];
            if (end == lines.Count && rest.All(string.IsNullOrWhiteSpace)) rest = [];
            // The empty line before it came with it.
            if (kept.Count > 0 && string.IsNullOrWhiteSpace(kept[^1])) kept.RemoveAt(kept.Count - 1);
            if (kept.All(string.IsNullOrWhiteSpace)) rest = [.. rest.SkipWhile(string.IsNullOrWhiteSpace)];
            kept.AddRange(rest);
            i = end;
        }
        return string.Concat(kept);
    }
}
