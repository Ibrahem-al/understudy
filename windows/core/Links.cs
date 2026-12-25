namespace Understudy;

/// <summary>The parts of an address, always read the same way. What is judged here is also what is opened: the address as this writes it, never the text it came from.</summary>
public static class Links
{
    public static Uri? Parse(string? s) => s != null && Uri.TryCreate(s, UriKind.Absolute, out var u) ? u : null;
    /// <summary>A page that may be opened for the user without another look: an ordinary secure address on the web that no rule is against.</summary>
    public static Uri? Shown(string? s) => Parse(s) is { Scheme: "https", UserInfo: "" } u && Host(u) is var h && h.Contains('.') && !h.Contains('%') && Rules.Site(u, true) == null ? u : null;
    /// <summary>In small letters, with foreign letters as the network writes them, and without the dot some put at the end.</summary>
    public static string Host(Uri u)
    {
        if (!u.IsAbsoluteUri) return "";
        string h;
        try { h = u.IdnHost; } catch (Exception e) when (e is UriFormatException or ArgumentException or InvalidOperationException) { h = u.Host; }
        return Uri.UnescapeDataString(h).ToLowerInvariant().Trim('.');
    }
    /// <summary>With the host as the network writes it.</summary>
    public static Uri Plain(Uri u) => u.IsAbsoluteUri && u.HostNameType == UriHostNameType.Dns && u.IdnHost is { Length: > 0 } h && h != u.Host ? new UriBuilder(u) { Host = h }.Uri : u;
    /// <summary>As it is sent.</summary>
    public static string Path(Uri u) => u.AbsolutePath;
    /// <summary>With its letters as letters.</summary>
    public static string PlainPath(Uri u) => Uri.UnescapeDataString(u.AbsolutePath);
    public static string Query(Uri u) => u.Query.TrimStart('?');
    public static string Fragment(Uri u) => u.Fragment.StartsWith('#') ? u.Fragment[1..] : u.Fragment;
    /// <summary>The site a page is on: scheme, host and port.</summary>
    public static string Origin(Uri u) => $"{u.Scheme}://{Host(u)}:{u.Port}";
    public static string Extension(Uri u) { var last = PlainPath(u).Split('/')[^1]; var dot = last.LastIndexOf('.'); return dot > 0 ? last[(dot + 1)..].ToLowerInvariant() : ""; }
}
