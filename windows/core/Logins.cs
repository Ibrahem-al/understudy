namespace Understudy;

/// <summary>What one login covers.</summary>
public static class Logins
{
    /// <summary>After an app's name in the list and in questions, because a site can have the same one.</summary>
    public const string App = " (app)";

    /// <summary>Where each customer has a name of their own under a shared address. There, every name is a login of its own.</summary>
    private static readonly HashSet<string> shared = Words.Set("""
        github.io github.dev gitlab.io vercel.app vercel.dev now.sh netlify.app pages.dev workers.dev r2.dev web.app firebaseapp.com appspot.com run.app herokuapp.com myshopify.com atlassian.net zendesk.com
        slack.com notion.site blogspot.com wordpress.com tumblr.com azurewebsites.net azurestaticapps.net cloudapp.net onmicrosoft.com cloudfront.net amazonaws.com awsapps.com amazoncognito.com amplifyapp.com sharepoint.com
        fly.dev onrender.com railway.app deno.dev replit.app replit.dev repl.co glitch.me stackblitz.io webcontainer.io codesandbox.io csb.app gitpod.io surge.sh ngrok.io ngrok.app ngrok.dev ngrok-free.app ngrok-free.dev
        trycloudflare.com loca.lt supabase.co hf.space streamlit.app gradio.live lovable.app bolt.host base44.app wixsite.com wixstudio.com editorx.io weebly.com webflow.io framer.app framer.website squarespace.com square.site
        godaddysites.com strikingly.com mystrikingly.com jimdosite.com carrd.co bubbleapps.io neocities.org 000webhostapp.com pythonanywhere.com substack.com hashnode.dev gitbook.io readthedocs.io readme.io statuspage.io typeform.com
        freshdesk.com okta.com oktapreview.com auth0.com onelogin.com service-now.com salesforce.com force.com myworkdayjobs.com bamboohr.com instructure.com teachable.com thinkific.com bigcartel.com duckdns.org ddns.net dyndns.org sslip.io nip.io
        """);
    private static readonly HashSet<string> second = Words.Set("co com org net gov ac edu gob or ne go govt nhs sch");

    /// <summary>The service whose customers share an address, when this site is one of them.</summary>
    internal static string? Shared(string site) { var two = Last(site.Split('.'), 2); return two != site && shared.Contains(two) ? two : null; }
    private static string Last(string[] p, int n) => string.Join('.', p.TakeLast(n));

    /// <summary>"gist.github.com" → "github.com": what one login covers. When in doubt it is narrower, which only means one more question.</summary>
    public static string Site(string host)
    {
        var h = host.ToLowerInvariant().Trim('.');
        var p = h.Split('.', StringSplitOptions.RemoveEmptyEntries);
        if (p.Length <= 2 || p.All(x => x.All(char.IsAsciiDigit))) return h;
        return Last(p, shared.Contains(Last(p, 2)) || p[^1].Length == 2 && second.Contains(p[^2]) ? 3 : 2);
    }
    public static string Site(Uri u) => Site(Links.Host(u));
}
