using System.Globalization;
using System.Text;

namespace Understudy;

// Where addresses lead.
public sealed partial class Session
{
    private static string PlaceOf(Uri u) => Links.Host(u) + Links.Path(u) + u.Fragment;
    /// <summary>A page that can be opened in the user's own browser, or null. With a name or password in it, or with letters written as numbers, an address can
    /// look like another site's. Banks and the like the user opens themselves.</summary>
    public static Uri? ShownPage(string? s) => s != null && TargetOf(s) is Target.Page p ? Links.Shown(p.At.AbsoluteUri) : null;

    /// <summary>"example.com/x", "https://…" or the name of an app.</summary>
    public static Target? TargetOf(string s)
    {
        // Other alphabets in the one spelling that browsers use too.
        static Target? page(string rest) => Links.Parse("https://" + rest) is { } u && IsPlain(u) ? new Target.Page(Links.Plain(u)) : null;
        var t = s.Trim();
        if (t.StartsWith("http://", StringComparison.OrdinalIgnoreCase)) return page(t[7..]);
        if (t.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return page(t[8..]);
        if (t == "" || t.Contains("://")) return null;
        if (!t.Contains(' ') && Rx.Is(t, @"^[\w-]+(\.[\w-]+)+(/.*)?$") && !Rx.Has(t, @"\.(exe|lnk|appref-ms|msc)$")) return page(t);
        return new Target.App(t, []);
    }
    private static string Same(Uri u) => Links.Plain(u).AbsoluteUri;
    /// <summary>"https://example%2Eorg" is read in more than one way.</summary>
    private static bool IsPlain(Uri u)
    {
        var written = u.OriginalString;
        var from = written.IndexOf("//", StringComparison.Ordinal);
        var place = from < 0 ? "" : written[(from + 2)..].Split('/', '\\', '?', '#')[0];
        return !place[(place.LastIndexOf('@') + 1)..].Contains('%') && (Rx.Is(Links.Host(u), @"^[a-z0-9._-]+$") || Rx.Is(Links.Host(u), @"^[0-9a-f:.]+$"));
    }
    /// <summary>Under these a site has three parts. Elsewhere the third can be anything, such as SECRET.nip.io or SECRET.govt.cc.</summary>
    private static readonly HashSet<string> countries = Words.Set("co.uk org.uk ac.uk gov.uk com.au net.au org.au edu.au gov.au co.nz co.jp co.kr co.in co.za co.il com.br com.mx com.tr com.sg com.hk");
    internal static bool IsFrontPage(Uri u)
    {
        if (!IsPlain(u) || u.Scheme != "https" || Links.Path(u) is not ("" or "/") || u.OriginalString.Contains('?') || u.OriginalString.Contains('#') || !u.IsDefaultPort || u.UserInfo != "" || u.Host.EndsWith('.')) return false;
        var h = Links.Host(u);
        var p = (h.StartsWith("www.") ? h[4..] : h).Split('.');
        return (p.Length == 2 || p.Length == 3 && countries.Contains(p[1] + "." + p[2])) && p.All(x => x != "") && Rx.Is(p[^1], @"^([a-z]{2,}|xn--.+)$");
    }
    /// <summary>Never the end of a site's name.</summary>
    private static readonly HashSet<string> files = Words.Set("html htm xhtml php asp aspx jsp cgi json xml js css txt pdf png jpg jpeg gif svg webp ico csv doc docx xls xlsx ppt pptx mp3 mp4 rss yml yaml woff");
    /// <summary>The places that an address names after its own host, each as a browser would read it, and however often it is wrapped up. Null when that can't be made out.</summary>
    internal static List<Uri>? Behind(Uri u)
    {
        // Also where a stray "%" stands somewhere.
        static string decoded(string s)
        {
            var b = Encoding.UTF8.GetBytes(s);
            List<byte> all = [];
            for (var i = 0; i < b.Length;)
            {
                if (b[i] == '%' && i + 2 < b.Length && byte.TryParse(Encoding.ASCII.GetString(b, i + 1, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out var c)) { all.Add(c); i += 3; } else all.Add(b[i++]);
            }
            return Encoding.UTF8.GetString([.. all]);
        }
        List<Uri> found = [];
        bool add(string host)
        {
            if (Links.Parse($"https://{host}/") is not { } v || Links.Host(v) == "") return false;
            if (!found.Contains(v)) found.Add(v);
            return true;
        }
        var s = string.Join(' ', Links.Path(u), u.Query.StartsWith('?') ? u.Query[1..] : "", Links.Fragment(u));
        // Each round counts: what one place reads as a part of the address may be its end for another.
        for (var round = 0; ; round++)
        {
            // A browser leaves out line breaks and tabs, and takes these for dots.
            var t = Rx.Replace(s.Replace("\t", "").Replace("\r", "").Replace("\n", ""), "[。．｡]", ".", false);
            foreach (var m in Words.Matches(@"(?:https?:[/\\]*|(?<=[=&?# ])[/\\]{2,}|(?<=[^:/\\])[/\\]{2,})([^/\\?#\s]+)", t))
                // What stands before the last "@" is only a name. An "&" may be a part of that, or the end.
                foreach (var a in new[] { m[1], m[1].Split('&')[0] }.Distinct())
                {
                    var h = a.Split('@')[^1];
                    var isSix = h.StartsWith('[');
                    var host = isSix ? h.Split(']')[0] + "]" : h.Split(':')[0].Trim("\"'<>(),;|.*".ToCharArray());
                    // A number alone is an address too.
                    if (!(isSix || host.Contains('.') || host != "" && char.IsNumber(host[0])) || host.Contains('%') && decoded(s) != s) continue;
                    if (!add(host)) return null;
                }
            // Without "https:", such as google.com/amp/s/example.org/page: a whole part of the address that looks like a site, or a number where only a site can stand.
            foreach (var m in Words.Matches(@"(?<=[/\\=&?# ])(?:[^/\\?#\s@]*@)*((?:[\p{L}\p{M}\p{N}_-]+\.)+(\p{L}[\p{L}\p{M}\p{N}-]+)|\d+\.\d+\.\d+\.\d+|\[[0-9A-Fa-f:.]+\])\.?(?=[/\\:?&# ]|$)", t)) if (!files.Contains(m[2].ToLowerInvariant())) add(m[1]);
            foreach (var m in Words.Matches(@"[/\\]amp[/\\]+s[/\\]+(?:[^/\\?#\s@]*@)*(\d[0-9A-Fa-fxX.]*)(?=[/\\:?&# ]|$)", t)) add(m[1]);
            var more = decoded(s);
            if (more == s) return found;
            s = more;
            if (round > 8) return null;
        }
    }
    /// <summary>A search with the engine that has no accounts. "!" and "\" would send the words on to another site.</summary>
    private static bool IsSearch(Uri u) => u.Scheme == "https" && Links.Host(u) is "duckduckgo.com" or "www.duckduckgo.com" && u.IsDefaultPort && u.UserInfo == "" && Links.Path(u) is "" or "/" && u.Fragment == ""
        && Links.Query(u).Split('&').All(p => p == "" || p.Split('=', 2) is [var k, .. var v] && k == "q" && IsOnlyWords(Uri.UnescapeDataString(v.Length > 0 ? v[0] : "")));
    private static bool IsOnlyWords(string s) => s.IndexOfAny(['!', '\\', '！', '＼']) < 0;
    /// <summary>The site whose name comes up once this page has been read. Null when it shows nothing of the user's.</summary>
    private static string? Counts(Uri u, bool isSignedIn) { var site = Logins.Site(u); return Meant.IsPersonal(u, isSignedIn) && !HasNoAccounts(site) ? Meant.Published(u) ?? site : null; }
    /// <summary>Only the page where one signs in with Apple, which is also where the account is managed. Nothing is read in it, the user is just waited for.</summary>
    private static bool IsApple(Uri u) => u.Scheme == "https" && Links.Host(u) == "appleid.apple.com" && Links.PlainPath(u).StartsWith("/auth/");
    private const string OffLimits = "The tab shows a page now that is off limits (banks, payments, passwords and the like). Nothing is read there, and it stays open for the user. Finish, and say only that you leave such pages alone.";
    /// <summary>The search engine that has no accounts, so there is nothing of the user's in it.</summary>
    private static bool HasNoAccounts(string site) => site == "duckduckgo.com";
}
