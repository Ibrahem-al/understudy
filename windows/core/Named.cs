namespace Understudy;

/// <summary>Whether the user's own words name a site, a tab or an app.</summary>
public static class Named
{
    /// <summary>Whether these words stand in a text, as whole words: "you tube" finds YouTube, and "co" doesn't find cooking.</summary>
    public static bool Has(string text, string words)
    {
        static List<string> parts(string s) => Letters.Runs(Letters.WithoutAccents(s.ToLowerInvariant()).Replace("'", "").Replace("’", ""));
        string w = string.Concat(parts(words));
        var all = parts(text);
        if (w.Length <= 1) return false;
        for (var i = 0; i < all.Count; i++)
        {
            var run = "";
            foreach (var p in all.Skip(i))
            {
                run += p;
                // "recipe" is also for recipes.
                if (run == w || w.Length > 3 && run == w + "s" || run.Length > 3 && w == run + "s") return true;
                if (run.Length > w.Length) break;
            }
        }
        return false;
    }
    /// <summary>Whether the user's own words name this app, by what people call it. "An error message" isn't about Messages.</summary>
    public static bool App(string app, string goal)
    {
        var all = Words.Parts(goal);
        return Names(app).Select(n => string.Concat(Words.Parts(n))).Any(w =>
        {
            if (w.Length <= 1) return false;
            for (var i = 0; i < all.Count; i++)
            {
                var run = "";
                foreach (var p in all.Skip(i)) { run += p; if (run == w) return true; if (run.Length > w.Length) break; }
            }
            return false;
        });
    }
    /// <summary>What people call an app: its whole name, also without its maker's or its year. "Close the book" isn't about Font Book.</summary>
    public static string[] Names(string title)
    {
        var brief = Rx.Replace(title, @"^(Google|Microsoft|Adobe|Apple|Autodesk|Mozilla) |(\.us| \((Beta|new|classic|x64|64-bit)\))$", "");
        return [title, brief, Rx.Replace(brief, @" 20\d\d$", "")];
    }

    /// <summary>What the user calls some places, from settings.json: { "names": { "example.edu": ["schoolweb"] } }. Only names, they allow nothing by themselves.</summary>
    public static IReadOnlyDictionary<string, string[]> Own { get; set; } = new Dictionary<string, string[]>();
}
