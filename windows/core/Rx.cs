using System.Collections.Concurrent;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Understudy;

/// <summary>Patterns, always read the same way whatever language Windows is set to.</summary>
public static class Rx
{
    private static readonly ConcurrentDictionary<(string, RegexOptions), Regex> known = new();
    public static Regex Make(string pattern, bool ignoreCase = true)
    {
        var o = RegexOptions.CultureInvariant | (ignoreCase ? RegexOptions.IgnoreCase : RegexOptions.None);
        return known.GetOrAdd((pattern, o), k => new Regex(k.Item1, k.Item2));
    }
    /// <summary>Whether it fits somewhere, small or capital letters alike.</summary>
    public static bool Has(string? text, string pattern) => text != null && Make(pattern).IsMatch(text);
    /// <summary>The same, letter for letter.</summary>
    public static bool Is(string? text, string pattern) => text != null && Make(pattern, false).IsMatch(text);
    public static string Replace(string text, string pattern, string by, bool ignoreCase = true) => Make(pattern, ignoreCase).Replace(text, by.Replace("$", "$$"));
}

public static class Letters
{
    /// <summary>How many signs somebody sees, and not how many numbers they are stored in.</summary>
    public static int Signs(this string s)
    {
        foreach (var c in s) if (c > 0x2FF) return new StringInfo(s).LengthInTextElements;
        return s.Length;
    }
    /// <summary>The first signs, never cutting one in two.</summary>
    public static string Cut(this string s, int most)
    {
        if (s.Length <= most) return s;
        var e = StringInfo.GetTextElementEnumerator(s);
        for (var n = 0; e.MoveNext(); n++) if (n == most) return s[..e.ElementIndex];
        return s;
    }
    public static bool IsLetter(Rune r) => Rune.IsLetter(r) || Rune.GetUnicodeCategory(r) == UnicodeCategory.LetterNumber;
    private static bool IsMark(Rune r) => Rune.GetUnicodeCategory(r) is UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark;
    public static bool IsNumber(Rune r) => Rune.GetUnicodeCategory(r) is UnicodeCategory.DecimalDigitNumber or UnicodeCategory.LetterNumber or UnicodeCategory.OtherNumber;
    /// <summary>The words of a text: runs of letters and numbers, and of what <paramref name="besides"/> adds.</summary>
    public static List<string> Runs(string s, string besides = "")
    {
        var all = new List<string>();
        var now = new StringBuilder();
        foreach (var r in s.EnumerateRunes())
            if (IsLetter(r) || IsNumber(r) || IsMark(r) && now.Length > 0 || r.IsBmp && besides.Contains((char)r.Value)) now.Append(r.ToString());
            else if (now.Length > 0) { all.Add(now.ToString()); now.Clear(); }
        if (now.Length > 0) all.Add(now.ToString());
        return all;
    }
    /// <summary>"é" is "e".</summary>
    public static string WithoutAccents(string s)
    {
        var b = new StringBuilder();
        foreach (var r in s.Normalize(NormalizationForm.FormD).EnumerateRunes()) if (Rune.GetUnicodeCategory(r) != UnicodeCategory.NonSpacingMark) b.Append(r.ToString());
        return b.ToString().Normalize(NormalizationForm.FormC);
    }
    /// <summary>What Unicode calls ignorable: it is there and nobody sees it.</summary>
    public static bool IsIgnorable(int c) => c is 0xAD or 0x34F or 0x61C or 0x115F or 0x1160 or 0x17B4 or 0x17B5 or (>= 0x180B and <= 0x180F) or (>= 0x200B and <= 0x200F) or (>= 0x202A and <= 0x202E) or (>= 0x2060 and <= 0x206F) or 0x3164
        or (>= 0xFE00 and <= 0xFE0F) or 0xFEFF or 0xFFA0 or (>= 0xFFF0 and <= 0xFFF8) or (>= 0x1BCA0 and <= 0x1BCA3) or (>= 0x1D173 and <= 0x1D17A) or (>= 0xE0000 and <= 0xE0FFF);
    /// <summary>Sentences, with their marks at the end. A question or an exclamation always ends one, a full stop only before what can begin another.</summary>
    public static List<string> Sentences(string s)
    {
        var all = new List<string>();
        var from = 0;
        for (var i = 0; i < s.Length; i++)
        {
            var c = s[i];
            bool wide = c is '。' or '！' or '？' or '｡', isEnd = wide || c is '.' or '!' or '?' or '…' or '؟' or '।' or '\n' or '\u2029';
            if (!isEnd) continue;
            while (i + 1 < s.Length && s[i + 1] is '.' or '!' or '?' or '…' or '！' or '？' or '。' or '"' or '”' or '\'' or '’' or ')' or ']' or '»') { if (s[i + 1] is '!' or '?') c = s[i + 1]; i++; }
            if (i + 1 < s.Length && !wide && c != '\n' && !char.IsWhiteSpace(s[i + 1])) continue;
            var next = i + 1;
            while (next < s.Length && char.IsWhiteSpace(s[next])) next++;
            if (c == '.' && next < s.Length && char.IsLower(s[next])) continue;
            all.Add(s[from..next]);
            (from, i) = (next, next - 1);
        }
        if (from < s.Length) all.Add(s[from..]);
        return all;
    }
}

/// <summary>Why something didn't work, in words for the user or the model.</summary>
public sealed class Failure(string why) : Exception(why) { public override string ToString() => Message; }
/// <summary>The user has stopped this, or whoever wanted it is gone.</summary>
public sealed class Stopped() : OperationCanceledException("stopped") { public override string ToString() => "stopped"; }
