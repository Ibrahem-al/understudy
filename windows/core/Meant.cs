using System.Text.RegularExpressions;

namespace Understudy;

/// <summary>What the user's own words already say about where a task of theirs may go and what it may tell there, so that nobody asks them again.
/// <c>wish</c> is only ever what they have said themselves, never what a page or a model wrote.</summary>
public static class Meant
{
    private static bool Has(string t, string p) => Rx.Has(t, p);
    /// <summary>Without what they don't want: "don't look at my mail" is no yes to it.</summary>
    private static string Wanted(string line) => Rx.Replace(Plain(line), against, " ");
    /// <summary>"Don't forget to look in my mail" is no "no".</summary>
    private static string Plain(string line) => Rx.Replace(Rx.Replace(Words.Clean(line).Replace('’', '\''), @"\bnever-?mind\b", "never mind"), @"(n't|\b(dont|do not|not|never)) forget (to |about )?", " ");
    private const string no = @"(?:n't|\b(?:dont|do not|not|never|without|except|besides|ignore|skip|forget|leave out|stay out|keep out|stay away|keep away|nvm+(?= [\p{L}\p{N}])))\b";
    /// <summary>How far a "no" goes: to the end of the sentence, or to ", just …". It also ends after one whole wish, where the next and last one begins: "don't check Gmail, check Outlook".
    /// "Don't read my mail, open my messages or look at my photos" is all one "no", and so is "do not, under any circumstances, open my mail".</summary>
    private const string verb = "(?:check|open|use|look|read|try|search|go|touch|answer|reply|send|write|see|show)",
        next = "(?=, ?(?:please )?" + verb + @"\b(?![^.;!?]*(?:[,&/]|\b(?:or|and|nor|either|without|unless|until|before|under|ever|at all|any|anymore|whatsoever|no matter|plus)\b)))",
        one = @"(?<!\bnever) (?:(?:please|even|ever|really|just|go|go and) )?(?:" + verb + @") (?:(?:at|in|into|on|through|to) )?(?!(?:or|and|nor)\b)[^.,;!?]{2,40}" + next,
        rest = "(?:" + one + @"|(?:(?!, ?(?:just|only|but|instead)\b)[^.;!?])*)";
    private const string against = @"(?:\bleave (?:my|the|his|her|their) [^.;!?,]{1,40} alone\b|\bleave [^.;!?,]{1,40} out\b|\b(?:instead of|rather than)\b[^.,;!?]*|" + no + rest + ")";
    /// <summary>Whether their words still ask for something after everything they have said. Each line is said later than the one before it, and what is said last wins:
    /// "never mind Gmail, just the weather" takes back the Gmail of the first line. <paramref name="isNo"/>: whether a part with a "no" in it takes it back.</summary>
    private static bool Stands(string wish, Func<string, bool> isNo, Func<string, bool> says)
    {
        var yes = false;
        foreach (var l in wish.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.Replace("Later the user added:", "")))
        {
            var line = l;
            if (Words.Instead(l) is { } i)
            {
                // "Look at my newest mail, nvm open the one from Bob" still speaks of what came before.
                var isAbout = Has(i.Now, @"\b(it|that|this|them|those|these|there|one|ones|newest|latest|last|first|second|same|again)\b");
                if (!isAbout && i.Before == "") yes = false;
                line = isAbout ? i.Before + " . " + i.Now : i.Now;
            }
            if (Rx.Make(against).Matches(Plain(line)).Any(m => isNo(m.Value))) yes = false;
            if (says(Wanted(line))) yes = true;
        }
        return yes;
    }
    /// <summary>The same for a place that they have named. "Don't sign out of GitHub" doesn't take GitHub back.</summary>
    private static bool IsNamed(string wish, Func<string, bool> says) =>
        Stands(wish, t => says(t) && Has(t, @"\b(look|read|open|use|using|check|search|see|go|going|visit|mind|bother|need|want|show|try|forget|skip|ignore|without|except|besides|nvm+)\b|\b(leave|stay|keep) (out|away)\b|\b(alone|out)$|^(instead of|rather than) |^(n't|dont|do not|not|never) (even )?(in|into|of|from|on|at|to|with|my|the) |^not( \S+){1,2} *$"), says);

    // MARK: Places

    /// <summary>Whether they have named this site: by its address, or by what people call it. A name made of everyday words doesn't count, because anybody can have
    /// a site that is called like something people say.
    /// <paramref name="closely"/>: before it gets to know something that was read elsewhere. Then a name counts only where they send the task there, because the one who has written
    /// to them can have a site that is called like themselves.</summary>
    public static bool Names(string site, string wish, bool closely = false) => IsNamed(wish, w => Names(site, w, closely, true)) && (!closely || IsNamed(wish, w => Names(site, w, false, true)));
    private static bool Names(string site, string w, bool closely, bool _)
    {
        var at = site.ToLowerInvariant();
        if (Has(w.Replace(" dot ", "."), @"(?<![\w-])" + Regex.Escape(at) + @"(?![\w-]|\.\w)")) return true;
        if (calls.TryGetValue(at, out var other) && other.Any(c => Named.Has(w, c))) return true;
        if (own.Sites.TryGetValue(at, out var theirs) && theirs.Any(c => Named.Has(w, c))) return true;
        if (Logins.Shared(at) != null) return false;
        var p = at.Split('.');
        if (p.Length <= 1 || p[0].Length <= 2) return false;
        string name = p[0], end = string.Join('.', p.Skip(1));
        if (!(closely ? end is "com" or "edu" or "gov" : ends.Contains(end)) || everyday.Contains(name) || usual.Contains(name)) return false;
        // Another one than the well-known site of this name.
        if (calls.Keys.Any(k => k != at && k.StartsWith(name + "."))) return false;
        return closely ? Has(w, @"\b(on|in|into|at|open|go to|visit|use|using|via) (my |the |your )?" + Regex.Escape(name) + @"\b") : Words.Parts(w).Contains(name);
    }
    private static readonly HashSet<string> ends = Words.Set("com org net edu gov co.uk org.uk ac.uk gov.uk de fr es it nl ca com.au co.jp in co.in com.br com.mx");
    /// <summary>Well-known sites that people call by more than one word, or by another name than their address.</summary>
    private static readonly Dictionary<string, string[]> calls = new()
    {
        ["youtube.com"] = ["youtube"], ["x.com"] = ["twitter", "on x"], ["twitter.com"] = ["twitter"], ["facebook.com"] = ["facebook"], ["github.com"] = ["github"], ["linkedin.com"] = ["linkedin"], ["stackoverflow.com"] = ["stack overflow"], ["bestbuy.com"] = ["best buy"],
        ["homedepot.com"] = ["home depot"], ["google.com"] = ["google"], ["apple.com"] = ["apple"], ["microsoft.com"] = ["microsoft"], ["openai.com"] = ["openai"], ["chatgpt.com"] = ["chatgpt"], ["claude.ai"] = ["claude"], ["anthropic.com"] = ["anthropic"],
        ["twitch.tv"] = ["twitch"], ["notion.so"] = ["notion"], ["zoom.us"] = ["zoom"], ["linear.app"] = ["linear"], ["figma.com"] = ["figma"], ["huggingface.co"] = ["hugging face"], ["wikipedia.org"] = ["wikipedia"], ["nytimes.com"] = ["new york times", "ny times"],
        ["washingtonpost.com"] = ["washington post"], ["spotify.com"] = ["spotify"], ["soundcloud.com"] = ["soundcloud"], ["primevideo.com"] = ["prime video"], ["disneyplus.com"] = ["disney plus", "disney"], ["max.com"] = ["hbo max"], ["target.com"] = ["target"], ["docs.google.com/forms"] = ["google form"],
        ["sites.google.com"] = ["google site"], ["script.google.com"] = ["apps script"], ["forms.office.com"] = ["microsoft form", "office form"], ["forms.cloud.microsoft"] = ["microsoft form", "office form"], ["forms.microsoft.com"] = ["microsoft form", "office form"], ["customervoice.microsoft.com"] = ["microsoft form", "customer voice"],
    };
    /// <summary>The user's own names for sites, from "names" in settings.json: what their school or company calls its page. Set once, when the app starts.
    /// A name only counts for the site it stands beside. One that is said about all kinds of things, or that a well-known site has, doesn't count.</summary>
    public static void Add(IReadOnlyDictionary<string, string[]> names)
    {
        var taken = calls.Values.SelectMany(c => c).Select(OnlyNamed.Plain).ToHashSet();
        Own all = new([], []);
        foreach (var (place, some) in names)
        {
            if (!Uri.TryCreate(place.Contains("://") ? place : "https://" + place, UriKind.Absolute, out var u) || Links.Host(u) is not { Length: > 0 } host) continue;
            foreach (var n in some.Select(s => s.ToLowerInvariant().Trim()))
            {
                var words = Words.Parts(n);
                var key = OnlyNamed.Plain(n);
                if (n.Length <= 2 || taken.Contains(key) || OnlyNamed.sites.ContainsKey(key) || words.Count == 0 || words.All(w => everyday.Contains(w) || usual.Contains(w))) continue;
                (all.Sites.TryGetValue(Logins.Site(host), out var s) ? s : all.Sites[Logins.Site(host)] = []).Add(n);
                (all.Places.TryGetValue(key, out var p) ? p : all.Places[key] = []).Add(host);
            }
        }
        own = all;
    }
    /// <summary>Where "open schoolweb" goes. Null when two sites go by that name.</summary>
    internal static string? Place(string key) => own.Places.TryGetValue(key, out var p) && p.Count == 1 ? p.First() : null;
    private sealed record Own(Dictionary<string, List<string>> Sites, Dictionary<string, HashSet<string>> Places);
    private static volatile Own own = new([], []);
    /// <summary>Where anybody can put a page of their own under Google's or Microsoft's name, and gets what is entered there. So it isn't the site that has the user's mail. Null elsewhere.</summary>
    public static string? Published(Uri u) => Links.Host(u) switch
    {
        var h and ("script.google.com" or "script.googleusercontent.com" or "sites.google.com" or "forms.office.com" or "forms.cloud.microsoft" or "forms.microsoft.com" or "customervoice.microsoft.com") => h,
        "docs.google.com" when Has(Links.PlainPath(u) + "/", "^/(a/[^/]+/)?forms/") => "docs.google.com/forms",
        _ => null,
    };

    /// <summary>Words for mail, and words for messages of any kind.</summary>
    private const string mail = @"\b(e-?mail(s|ed|ing|box)?|mails?|mailbox(es)?|inbox(es)?|gmail|outlook|hotmail)\b";
    private const string chat = @"\b(messag(e|es|ed|ing)|dm'?(s|ed|d)?|chats?|conversations?|inbox(es)?|texted|texting|text messages?|texts|repl(y|ies) to|text (him|her|them|back|my)|(send|write|shoot) (?!(?:an?|the)\b)([\p{L}'’-]+ ){1,3}an? (quick |short )?text(?! (file|document|field|box))|(send|write|shoot) an? (quick |short )?text to|(send|shoot) an? (quick |short )?text(?! (file|document|field|box|editor)))\b";
    /// <summary>"Did he write back", "what Sam wrote me": mail or messages, whichever it is. What somebody has written or said without a word that it was to them may just as well be in the news.</summary>
    private static bool Tells(string w)
    {
        const string end = @"(?=\s*(?:[.,;:!?]|$|(?:and|about|please|yet|already|today|yesterday|earlier|on|this morning|last night|tonight)\b))", me = "(?: to)? (?:me|us)(?: back)?";
        const string done = "(?:wrote|written|write|answered|answer|repl(?:y|ied)|responded|respond|texted|text|messaged|message|e?mailed|e?mail)";
        return Has(w, @"\b(?:wrote|written|writes?|writing|answered|repl(?:y|ied)|responded|respond) back(?: to)? (?:me|us)\b|\b(?:wrote|written|writes?|write) back" + end + @"|\b(?:wrote|written|said|answered|replied)" + me + @"\b|\b(?:what|whatever|anything|something|everything) [^.,;:!?]{1,30} sent" + me + @"\b")
            // "The link Sam sent me", and not "Amazon sent me the wrong size".
            || Has(w, @"\b(?:links?|files?|attachments?|photos?|pictures?|pics?|images?|documents?|docs?|pdfs?|invoices?|videos?|articles?|address|forms?|contracts?|lists?|things?|stuff|notes?|invites?|invitations?|resumes?|slides?|spreadsheets?|recipes?|songs?|code) (?:that |which )?[^.,;:!?]{1,25} sent" + me + @"\b")
            // Only messages are texted.
            || Has(w, @"\b(?:did|has|have) (?!(?:the|a|an|this|that|these|those|your|our|its)\b)[\p{L}'’-]+(?: [\p{L}'’-]+)? (?:just |ever |already )?text(?:ed)?" + end)
            // "Did he reply about the lease" is about a message. "Did they write about the war" is in the news as well.
            || Has(w, @"\b(?:did|has|have) (?:he|she|they|my [\p{L}'’-]+) (?:just |ever |already )?(?!writ(?:e|ten) about\b)" + done + "(?:" + me + ")?" + end)
            // Somebody by name, and then it takes the "me".
            || Has(w, @"\b(?:did|has|have) [\p{L}'’-]+(?: [\p{L}'’-]+)? (?:just |ever |already )?" + done + me + end);
    }
    /// <summary>With the same words in them, and about something else.</summary>
    private const string otherwise = @"\b(e-?mail address(es)?|(error|warning|status|log|commit|success|failure|system|secret|hidden|welcome|pop-?up) messages?|chat ?gpt|chat ?bots?|(weather|market|economic|job|earnings) outlook|(?<!\b(check|open|use|read|search|try|to|in|on|my|with|from|via|through) )outlook (for|on|is)|street view)\b";
    /// <summary>Whether they ask for something, by what they have said last: "don't look in my mail" takes back what they said before. What they leave out of it, such as the
    /// mails from somebody, takes nothing back, and neither does what isn't to be done with them, such as sending one.</summary>
    private static bool Asks(string wish, Func<string, bool> says)
    {
        bool isNo(string t) => says(t) && Has(t, @"\b(look|read|open|use|check|touch|search|see|access|peek|scan|browse|mind|forget|go (in|into|to|through|near)|alone)\b|\bout$|^(n't|dont|do not|not|never|stay out|keep out|stay away|keep away|skip|ignore|nvm+) (even )?(in|into|of|from|my|the|any|that|those|with)\b|^((n't|dont|do not|not|never) (bother|worry|deal|mess) ((with|about) )?|not |skip |ignore |nvm+ )(my |the )?[^\s,]+ *$")
            && !Has(t, @"\b(mails?|e-?mails?|messages?|chats?|ones?) (from|about|with|of|that|by|to)\b");
        return Stands(wish, isNo, w => says(Rx.Replace(w, otherwise, " ")));
    }
    /// <summary>These hold nothing but messages, so their name says it all. Elsewhere, such as on Instagram, it takes a word for the messages themselves.</summary>
    private static readonly (string Host, string[] Names)[] onlyMessages =
    [
        ("mail.google.com", ["gmail", "google mail"]), ("outlook.live.com", ["outlook", "hotmail"]), ("outlook.office.com", ["outlook"]), ("outlook.office365.com", ["outlook"]), ("outlook.cloud.microsoft", ["outlook"]), ("mail.yahoo.com", ["yahoo mail"]), ("mail.proton.me", ["proton", "protonmail"]), ("icloud.com", ["icloud"]),
        ("web.whatsapp.com", ["whatsapp"]), ("messages.google.com", ["google messages"]), ("chat.google.com", ["google chat"]), ("voice.google.com", ["google voice"]), ("messenger.com", ["messenger"]), ("web.telegram.org", ["telegram"]), ("web.snapchat.com", ["snapchat"]), ("slack.com", ["slack"]),
        ("discord.com", ["discord"]), ("teams.microsoft.com", ["teams"]), ("teams.live.com", ["teams"]), ("teams.cloud.microsoft", ["teams"]),
    ];
    /// <summary>Whether their words send a task to this page with their mail or messages.</summary>
    public static bool Messages(Uri at, string wish)
    {
        string host = Links.Host(at), path = string.Join('/', Links.PlainPath(at).Split('/', StringSplitOptions.RemoveEmptyEntries)).ToLowerInvariant();
        var names = onlyMessages.Where(o => host == o.Host || host.EndsWith("." + o.Host)).SelectMany(o => o.Names).ToList();
        return Asks(wish, w =>
        {
            // The very address.
            if (host != "" && w.ToLowerInvariant().Contains(host + (path == "" ? "" : "/" + path))) return true;
            // "Outlook" is a word for mail, but not for the mail that is at Google.
            if (names.Count > 0) foreach (var o in new[] { "gmail", "outlook", "hotmail" }.Except(names)) w = Rx.Replace(w, $@"\b{o}\b", " ");
            return names.Any(n => Named.Has(w, n)) || Has(w, IsMail(host + "/" + path) ? mail : chat) || Tells(w);
        });
    }
    private static bool IsMail(string place) => Has(place, @"(mail|outlook|inbox|owa|exchange|zimbra|roundcube|mailbox|postfach|app\.hey\.com|icloud)") && !Has(place, "messag|chat|direct");
    public static bool Messages(string app, string wish) =>
        Asks(wish, w => Named.App(app, w) || Has(w, Has(app, @"^(mail|.*outlook.*|spark|mailbird|em client|postbox|superhuman|thunderbird)$") ? mail : chat) || Tells(w) || Has(app, "^messages$") && Rx.Is(w, @"\b[Tt]ext \p{Lu}"));

    /// <summary>Whether they have asked for this app, by its name or by what it is there for.</summary>
    public static bool App(string title, string wish) => IsNamed(wish, w =>
        Named.App(title, w) || Named.Names(title).Append(Rx.Replace(title, "^Windows ", "")).Any(n => uses.TryGetValue(n.ToLowerInvariant(), out var u) && Has(w, $@"\b({u})\b")));
    private static readonly Dictionary<string, string> uses = new()
    {
        ["notes"] = "notes?|write (it |this |that )?down|jot", ["calendar"] = "calendar|appointments?|events?|meetings?|schedule", ["music"] = "songs?|music|playlists?|albums?", ["photos"] = "photos?|pictures?", ["maps"] = "maps?|directions|route",
        ["excel"] = "spreadsheets?|table", ["word"] = "documents?|letter", ["powerpoint"] = "slides?|presentation|deck", ["calculator"] = "calculate|calculator", ["roblox studio"] = "roblox|studio",
        ["contacts"] = "contacts?|phone number|address book", ["clock"] = "alarm|timer", ["weather"] = "weather", ["voice memos"] = "voice memos?|recordings?", ["podcasts"] = "podcasts?",
        ["to do"] = "remind(er|ers)?|to-?do( list)?", ["notepad"] = "text file|document", ["file explorer"] = "files?|folders?|desktop|downloads|documents", ["media player"] = "songs?|music|playlists?|albums?|videos?", ["sticky notes"] = "(sticky )?notes?",
        ["outlook"] = "calendar|appointments?|meetings?|schedule", ["paint"] = "draw(ing)?|paint",
    };

    // MARK: What a page holds, and what an address tells

    /// <summary>Whether a page may show what is the user's alone, so that its site's name comes up before something of it could go elsewhere. <paramref name="isSignedIn"/>: the page shows that
    /// somebody is. Without that, only what is somebody's by its address counts, and a recipe or an article does not.</summary>
    public static bool IsPersonal(Uri u, bool isSignedIn = true)
    {
        var h = Links.Host(u);
        if (h == "" || HoldsMessages(u)) return true;
        string host = h.StartsWith("www.") ? h[4..] : h, path = Links.PlainPath(u);
        // Of Google only the search and the like.
        if (Logins.Site(host) == "google.com") return !(host == "google.com" && (path is "" or "/" or "/search" or "/maps" or "/imghp" or "/webhp" || path.StartsWith("/maps/")) || !isSignedIn && Has(host, @"^(support|cloud|developers?|blog|about|policies|scholar|books|translate|trends|play|store|workspace|edu)\."));
        if (Has(Links.Path(u) + "?" + Links.Query(u), ownPaths) || Has(path, ownPaths)) return true;
        if (forEverybody.Contains(host) || forEverybody.Any(e => e.StartsWith('.') && host.EndsWith(e))) return false;
        return isSignedIn || Has(host, @"^(app|portal|dashboard|admin|mail|webmail|inbox|intranet|internal|console|secure|members?|students?|canvas|moodle|mychart|blackboard|jira|confluence)\.|\.(portal|console)\.")
            || !Has(host, @"^(docs?|help|support|learn|blog|developers?|kb|faq|about|status)\.") && theirs.Any(t => host == t || host.EndsWith("." + t)) || host.EndsWith(".zendesk.com") && path.StartsWith("/agent");
    }
    /// <summary>Where a site has the user's mail or messages.</summary>
    public static bool HoldsMessages(Uri u) => Rules.OpensMessages(u) || Rules.HoldsMessages(Links.Host(u));
    /// <summary>Hardly anybody is there without an account, so their pages count also when they show no sign of it.</summary>
    private static readonly HashSet<string> theirs = Words.Set("""
        notion.so sharepoint.com atlassian.net figma.com airtable.com trello.com asana.com linear.app dropbox.com box.com live.com office.com office365.com cloud.microsoft icloud.com evernote.com
        overleaf.com instructure.com blackboard.com facebook.com instagram.com linkedin.com x.com twitter.com chatgpt.com claude.ai github.com gitlab.com bitbucket.org salesforce.com force.com workday.com
        myworkday.com slack.com discord.com zoom.us
        """);
    /// <summary>Where a site shows what belongs to whoever is signed in. Whole parts of an address only: "best-pancakes-you-will-ever-make" is an article.</summary>
    private const string ownPaths = @"[/=?&](your|my|me|account|accounts|orders?|order-history|purchases?|settings|preferences|profile|notifications?|subscriptions|saved|bookmarks|wish-?list|registry|cart|basket|checkout|billing|invoices?|payments?|dashboard|admin|studio|you|WL|LL|address(es)?|wallet|progress-?tracker|track(ing)?|trips?|reservations?|bookings?|(my|your)-?(account|orders?|trips?|bookings?|payments?|lists?|store|stuff|ebay|profile|content|media)|gp/css|buy-?again|purchasehistory|myb|mye|feed/(history|library|playlists)|(gp|hz)/history)([/?&#=.]|$)";
    /// <summary>The same page for everybody, but for a name in the corner and what is behind <see cref="ownPaths"/>. The hosts without "www.".</summary>
    private static readonly HashSet<string> forEverybody = Words.Set("""
        youtube.com m.youtube.com .wikipedia.org wikipedia.org .wikimedia.org .wiktionary.org .fandom.com google.com bing.com reddit.com old.reddit.com stackoverflow.com .stackexchange.com superuser.com serverfault.com developer.mozilla.org
        developer.apple.com w3schools.com npmjs.com pypi.org arxiv.org archive.org news.ycombinator.com amazon.com amazon.co.uk amazon.de ebay.com bestbuy.com walmart.com target.com etsy.com newegg.com
        ikea.com homedepot.com lowes.com costco.com apple.com imdb.com rottentomatoes.com letterboxd.com goodreads.com genius.com twitch.tv vimeo.com tiktok.com nytimes.com washingtonpost.com theguardian.com
        bbc.com bbc.co.uk cnn.com reuters.com apnews.com npr.org wsj.com bloomberg.com theverge.com wired.com arstechnica.com techcrunch.com espn.com weather.com accuweather.com weather.gov
        forbes.com medium.com yelp.com tripadvisor.com booking.com expedia.com kayak.com skyscanner.com airbnb.com zillow.com opentable.com allrecipes.com seriouseats.com foodnetwork.com rtings.com cnet.com
        pcmag.com tomshardware.com healthline.com mayoclinic.org webmd.com steampowered.com store.steampowered.com
        """);

    /// <summary>Where somebody's account is run. A page has no business to lead a task there on another site. What only explains it is no such place.</summary>
    public static bool IsAccount(Uri u)
    {
        string h = Links.Host(u), f = Links.Fragment(u), inside = f.StartsWith('/') || f.StartsWith("!/") ? f : "";
        if (Has(h, @"^(docs?|help|support|learn|blog|developers?|kb|faq|wiki|community|forum)\.")) return false;
        return Has(h, @"^(accounts?|settings|admin|console|id|identity|billing)\.") || Has(Links.Path(u) + "/" + inside, @"^/+([^/]+/+){0,3}((account|user|profile|my|app|site|org|repo|workspace)?[-_]?(settings|preferences|admin)|(your|my|manage)?[-_]?accounts?|account[-_]security|billing|api[-_]?keys?|(access|personal)?[-_]?(access)?[-_]?tokens?|ssh([-_]keys?)?|gpg|credentials|passwords?|passkeys?|collaborators|permissions|oauth2?|authorize|webhooks?)(/|$)");
    }

    /// <summary>Whether an address tells its site nothing but what the user has said, and the words that are in addresses everywhere.</summary>
    public static bool IsSaid(Uri u, string wish)
    {
        var h = Links.Host(u);
        if (h == "" || u.UserInfo != "" || !u.IsDefaultPort) return false;
        string site = Logins.Site(h), sub = h == site ? "" : h[..(h.Length - site.Length - 1)];
        var rest = Uri.UnescapeDataString(string.Join(' ', Links.Path(u), Links.Query(u), Links.Fragment(u)).Replace('+', ' '));
        return !rest.Contains('%') && IsSaid(sub + " " + rest, wish, 1);
    }
    /// <summary>Whether a text has only words of the user's in it, and everyday ones. <paramref name="most"/>: so many small numbers besides, such as a page's.</summary>
    public static bool IsSaid(string text, string wish, int most = 0)
    {
        var own = Words.Parts(wish).ToHashSet();
        var all = Words.Parts(text);
        if (all.Count > 40 || text.EnumerateRunes().Any(r => Letters.IsIgnorable(r.Value))) return false;
        var numbers = 0;
        foreach (var p in all)
        {
            if (own.Contains(p) || usual.Contains(p) || own.Contains(p + "s") || p.Length > 3 && p.EndsWith('s') && own.Contains(p[..^1])) continue;
            if (p.Length > 2 || !p.EnumerateRunes().All(Letters.IsNumber)) return false;
            numbers++;
        }
        return numbers <= most;
    }
    /// <summary>In the addresses of all kinds of sites. Short on purpose: what isn't in here and wasn't said is asked about.</summary>
    private static readonly HashSet<string> usual = Words.Set("""
        www m en us uk html htm php aspx index search searches results result query q s k p v w t id keyword keywords term text field site web video videos watch channel channels playlist user users item items product products category categories tag tags topic topics
        news article articles blog blogs post posts page pages shop store stores wiki docs doc documentation help support about contact home main list lists all new latest newest popular top best trending recent sort order by date type filter tab view show lang language hl gl country region
        a an the of for in on to and or with from at is how what why when where who i my me it
        
        """);
    /// <summary>Said in requests of all kinds, so no site is named by them.</summary>
    private static readonly HashSet<string> everyday = Words.Set("""
        mail email emails inbox message messages chat open read write look find check tell say show see watch play make create send reply answer call ask get give take put go close start stop finish summary summarize compare copy paste save download upload buy order book
        today tomorrow yesterday now later day week month year time morning evening night weather home work school class course courses homework assignment assignments friend friends mom dad family please thanks computer mac pc laptop windows phone screen tab window browser internet online website link links
        name number address list note notes calendar event events meeting meetings schedule reminder photo photos picture pictures music song songs movie movies show shows game games price prices cheap cheapest free best good better great big small long short old next last first
        flight flights hotel hotels travel trip food recipe recipes restaurant restaurants shop shopping package packages delivery bill bills money bank account accounts password login project projects file files folder document documents report question questions idea ideas help info information update updates
        
        """);
}
