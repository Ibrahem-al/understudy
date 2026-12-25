namespace Understudy;

/// <summary>What a page in the user's own browser is. <c>Check</c> asks whether somebody is a human. <c>Unclear</c> stands for everything where somebody may be signed in all the same.</summary>
public enum PageKind { SignIn, SignedOut, SignedIn, Check, Unclear }

/// <summary>How to tell that a login has ended. When in doubt it says so: the user is asked once too often, instead of a model working on a sign-in page.</summary>
public static class SignedOut
{
    private const string signInHost = @"^((log-?in|sign-?in|auth|sso|idp|identity)\d*[.-]|accounts\.google\.)";
    /// <summary>By its address. <paramref name="away"/>: on another site, where the page that lets this site in counts too. On the site itself that page is for people
    /// who are signed in, and lets another program in.</summary>
    public static bool LooksLikeSignIn(Uri u, bool away = false)
    {
        var path = Links.PlainPath(u);
        if (Rx.Has(Links.Host(u), signInHost)) return true;
        if (Rx.Has(path, @"(^|[/_.-])(oauth2?|openid|authorize|device|saml2?)([/_.-]|$)")) return away;
        return Rx.Has(path, @"(^|[/_.-])(log[-_]?in|sign[-_]?in|log[-_]?on|session/new|sso|service-?login)([/_.-]|$)");
    }
    /// <summary>Whether an address gives something away to whoever is asked for it: a code or a ticket that signs in.</summary>
    public static bool CarriesACode(Uri u) => u.UserInfo != "" || new[] { Links.Query(u), Links.Fragment(u) }.SelectMany(p => p.Split('&', ';')).Any(p =>
        Rx.Has(Uri.UnescapeDataString(p.Split('=')[0].ToLowerInvariant()), @"^(code|(service|auth)?-?ticket|(access|id|auth|refresh|login|session|sso)?[-_]?token|state|nonce|jwt|samlresponse|samlart|relaystate|assertion|otp|sid|session[-_]?(id|state)?|auth(_?key|_?code)?|oauth.*|passkey|magic)$"));
    /// <summary>Whether this is a file and not a page, as far as its address tells.</summary>
    public static bool LooksLikeFile(Uri u)
    {
        var ext = Links.Extension(u);
        return ext.Length is > 0 and <= 5 && ext.All(char.IsAsciiLetterOrDigit) && ext.Any(char.IsAsciiLetter) && ext is not ("html" or "htm" or "xhtml" or "php" or "asp" or "aspx" or "jsp" or "do" or "cgi")
            || Rx.Has(Links.Query(u), "(^|&)(response-content-disposition|rscd|filename)=");
    }
    /// <summary>From its address and what was seen of it. A page that asks for a password is only a sign-in when that
    /// is what it is there for, and not when a shop has the field in a corner. <paramref name="canLeave"/>: it shows a way out, or <paramref name="hasMenu"/>, something else of an account.
    /// <paramref name="code"/>: it asks for a code that was sent to them.</summary>
    public static PageKind Kind(Uri u, bool password, bool name, bool isShort, bool canLeave, bool canSignIn, bool hasMenu = false, bool code = false)
    {
        if (Rx.Has(Links.Host(u), signInHost) && (password || name || isShort)) return PageKind.SignIn; // also the step with a code, which has no such field
        if (LooksLikeSignIn(u, true) && (password || name)) return PageKind.SignIn;
        if ((password || code) && isShort) return PageKind.SignIn;
        return canLeave ? PageKind.SignedIn : canSignIn ? PageKind.SignedOut : hasMenu ? PageKind.SignedIn : PageKind.Unclear;
    }
    /// <summary>Not a page to come back to.</summary>
    public static bool LooksLikeSignOut(Uri u) => Rx.Has(Links.PlainPath(u), "(log|sign)[-_]?(out|off)");
}
