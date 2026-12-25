namespace Understudy;

/// <summary>"Open YouTube", "go to wikipedia.org", "open Blender": a wish that is nothing but the name of one site or app needs no model. The name has to be an address, or in the
/// list below, or an app on this PC, or one that the user has said before in a task that ended well. When anything is unclear there is none, and the model decides as always.</summary>
/// <param name="Page">The site, or null when it is an app.</param>
/// <param name="App">The app, by the name that finds it.</param>
public sealed record OnlyNamed(Uri? Page = null, string? App = null)
{
    private enum Kind { Any, Site, App }
    private readonly record struct Wish(string Name, Kind Kind, bool IsMine, bool IsBare);
    /// <summary>What stands after "open", in small letters and without "the" and "my", when the sentence is nothing else.</summary>
    private static Wish? Read(string s)
    {
        var t = Letters.WithoutAccents(Words.Clean(s).ToLowerInvariant()).Replace('’', '\'');
        const string polite = @"(?:(?:ok|okay|hey|please|can you|could you|would you|will you|just|now|and|then|go ahead and|i want you to|i need you to|i want to|i'd like to),? )*",
            after = @"(?:,? (?:please|now|right now|for me|real quick|quickly|again|thanks|thank you))*[.!?]*";
        if (Words.Matches("^" + polite + "(open up|open|go to|take me to|bring me to|get me to|pull up|bring up|show me|visit|navigate to|head to|head over to|launch) (.+?)( (?:in|on) (?:" + Words.Browser + "|my browser|the browser|a new tab|a tab)| in a new (?:browser |"
            + Words.Browser + " )?(?:tab|window)| on (?:my|this|the) (?:pc|computer|laptop|desktop|screen))?" + after + @"\z", t) is not [var m, ..]) return null;
        bool isMine = m[2].StartsWith("my "), isBare = !isMine && !m[2].StartsWith("the ") && !m[1].StartsWith("show");
        var name = m[2];
        var kind = m[1] == "launch" ? Kind.App : m[3] == "" || m[3].StartsWith(" on ") && Rx.Is(m[3], "(pc|computer|laptop|desktop|screen)$") ? Kind.Any : Kind.Site;
        foreach (var w in new[] { "the ", "my " }) if (name.StartsWith(w)) name = name[w.Length..];
        if (Words.Matches(@"^(.+?) (website|web site|site|homepage|home page|web page|webpage|app|application|program)\z", name) is [var k, ..])
        {
            var isApp = k[2] is "app" or "application" or "program";
            if (kind != Kind.Any && kind == Kind.App != isApp) return null;
            (name, kind) = (k[1], isApp ? Kind.App : Kind.Site);
        }
        return name == "" || name.Length > 200 ? null : new(name, kind, isMine, isBare);
    }

    /// <param name="before">The user's own tasks, the latest last. Only those count that ended with the page or app itself, because the model has given that address before it had
    /// read anything. So no page and no agent can have a say in what a name means.</param>
    /// <param name="app">The program a name finds.</param>
    public static OnlyNamed? Find(string goal, IEnumerable<Job>? before = null, Func<string, string?>? app = null)
    {
        if (Read(goal) is not { } w) return null;
        if (w.Kind != Kind.App && (Address(w.Name) ?? Local(w.Name, goal)) is { } u) return new(u);
        // A name, and nothing that could be a wish for more or be about what is there already.
        if (!Rx.Is(w.Name, @"^[\p{L}\p{N}&+'.-]+( [\p{L}\p{N}&+'.-]+){0,3}\z")) return null;
        var key = Plain(w.Name);
        var site = w.Kind == Kind.App || (sites.GetValueOrDefault(key) ?? Meant.Place(key)) is not { } known ? null : Links.Shown("https://" + known);
        if (site == null && Words.IsNoName(w.Name)) return null;
        // What they have meant by it before goes first. When that went wrong the last time, the model has another look. "My mail" can be another one than "Mail".
        if ((before ?? []).LastOrDefault(j => j is { ByUser: true, IsOver: true, Added.Count: 0 } && Read(j.Goal) is { } o && Plain(o.Name) == key && o.Kind == w.Kind && o.IsMine == w.IsMine && o.IsBare == w.IsBare) is { } j)
        {
            if (j.State != JobState.Done) return null;
            if (j.Log.Any(l => l.StartsWith("show \"")) && Links.Shown(j.Page) is { } p) return new(p);
            return j.Log.LastOrDefault(l => l.StartsWith("app show \"")) is { } l ? new(App: l[10..^1]) : null;
        }
        // Where there is an app and a site of that name, nobody can tell which one they mean.
        var own = w.Kind == Kind.Site || w.Kind != Kind.App && everyday.Contains(key) ? null : (app ?? (n => Rules.Apps.Find(n)?.Path))(w.Name);
        // "Show me the numbers", "open my photos", "open the preview" are rarely about the app of that name.
        if (own != null && w.Kind != Kind.App && !w.IsBare) return null;
        return site != null && own == null ? new(site) : site == null && own != null ? new(App: w.Name) : null;
    }
    internal static string Plain(string s) => string.Concat(Letters.Runs(Letters.WithoutAccents(s.ToLowerInvariant()), "+"));

    /// <summary>The usual ends of an address. "Notes.txt" and "main.rs" are files.</summary>
    private static readonly HashSet<string> ends = Words.Set("com org net edu gov io ai co dev tv me us uk ca de fr es it nl ch at eu au nz in jp kr br mx se no dk fi pl ie be info fm gg so");
    private static Uri? Address(string s)
    {
        if (Words.Matches(@"^(?:https?://)?((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+([a-z]{2,}))(/\S*)?\z", s.Replace(" dot ", ".")) is not [var m, ..] || !ends.Contains(m[2])) return null;
        // An address with a path can have capital letters that count, and those are gone here.
        return m[3].Length > 1 ? null : Links.Shown("https://" + m[1]);
    }
    /// <summary>"Open localhost 3000": a page that they are building on this PC themselves. Only their own words lead there, never a page or a model, because opening an address like
    /// that can make something happen. It is only put before them: nothing without encryption is ever read.</summary>
    private static Uri? Local(string name, string said)
    {
        if (Words.Matches(@"^(?:(https?)://)?(localhost|127\.0\.0\.1)(?:(?::| port | )(\d{2,5}))?(/\S*)?\z", name) is not [var m, ..] || m[3] != "" && int.Parse(m[3], System.Globalization.CultureInfo.InvariantCulture) > 65535) return null;
        // Capital letters in the path count, and the name has lost them.
        var at = said.IndexOf(m[4], StringComparison.OrdinalIgnoreCase);
        return at >= 0 && Uri.TryCreate($"{(m[1] == "" ? "http" : m[1])}://{m[2]}{(m[3] == "" ? "" : ":" + m[3])}{said.Substring(at, m[4].Length)}", UriKind.Absolute, out var u) && IsLocal(u) ? u : null;
    }
    public static bool IsLocal(Uri u) => u is { Scheme: "http" or "https", Host: "localhost" or "127.0.0.1", UserInfo: "" };
    /// <summary>The page that a task of theirs has ended with, for "open it".</summary>
    public static Uri? PageOf(Job j) => j.ByUser && Uri.TryCreate(j.Page, UriKind.Absolute, out var u) && IsLocal(u) ? u : Session.ShownPage(j.Page);
    /// <summary>Apps whose names are everyday words: "open my mail" can be Gmail, and "open the news" a paper. The first time the model decides.</summary>
    private static readonly HashSet<string> everyday = Words.Set("mail email calendar maps map music news weather home contacts people tv movies books stocks clock phone phonelink games store player browser preview tips code passwords journal camera photos");
    /// <summary>Sites that everybody means by their name, each with the address the model gives for it.</summary>
    internal static readonly Dictionary<string, string> sites = new()
    {
        ["youtube"] = "www.youtube.com", ["youtubemusic"] = "music.youtube.com", ["youtubestudio"] = "studio.youtube.com", ["google"] = "www.google.com", ["gmail"] = "mail.google.com", ["googlemaps"] = "maps.google.com", ["googledrive"] = "drive.google.com", ["googledocs"] = "docs.google.com",
        ["googlesheets"] = "sheets.google.com", ["googleslides"] = "slides.google.com", ["googlecalendar"] = "calendar.google.com", ["googlephotos"] = "photos.google.com", ["googletranslate"] = "translate.google.com", ["googlenews"] = "news.google.com", ["googleclassroom"] = "classroom.google.com",
        ["googlescholar"] = "scholar.google.com", ["googleflights"] = "www.google.com/travel/flights", ["googlecolab"] = "colab.research.google.com", ["github"] = "github.com", ["gitlab"] = "gitlab.com", ["wikipedia"] = "www.wikipedia.org", ["reddit"] = "www.reddit.com", ["netflix"] = "www.netflix.com",
        ["hulu"] = "www.hulu.com", ["disney+"] = "www.disneyplus.com", ["disneyplus"] = "www.disneyplus.com", ["primevideo"] = "www.primevideo.com", ["twitch"] = "www.twitch.tv", ["amazon"] = "www.amazon.com", ["ebay"] = "www.ebay.com", ["etsy"] = "www.etsy.com", ["walmart"] = "www.walmart.com",
        ["bestbuy"] = "www.bestbuy.com", ["ikea"] = "www.ikea.com", ["instagram"] = "www.instagram.com", ["facebook"] = "www.facebook.com", ["twitter"] = "x.com", ["x"] = "x.com", ["tiktok"] = "www.tiktok.com", ["linkedin"] = "www.linkedin.com", ["pinterest"] = "www.pinterest.com", ["quora"] = "www.quora.com",
        ["chatgpt"] = "chatgpt.com", ["claude"] = "claude.ai", ["gemini"] = "gemini.google.com", ["perplexity"] = "www.perplexity.ai", ["huggingface"] = "huggingface.co", ["kaggle"] = "www.kaggle.com", ["stackoverflow"] = "stackoverflow.com", ["hackernews"] = "news.ycombinator.com",
        ["duckduckgo"] = "duckduckgo.com", ["bing"] = "www.bing.com", ["yahoo"] = "www.yahoo.com", ["newyorktimes"] = "www.nytimes.com", ["nytimes"] = "www.nytimes.com", ["washingtonpost"] = "www.washingtonpost.com", ["cnn"] = "www.cnn.com", ["bbc"] = "www.bbc.com", ["bbcnews"] = "www.bbc.com/news", ["espn"] = "www.espn.com",
        ["imdb"] = "www.imdb.com", ["khanacademy"] = "www.khanacademy.org", ["coursera"] = "www.coursera.org", ["duolingo"] = "www.duolingo.com", ["quizlet"] = "quizlet.com", ["wolframalpha"] = "www.wolframalpha.com", ["archiveorg"] = "archive.org", ["airbnb"] = "www.airbnb.com", ["expedia"] = "www.expedia.com",
        ["yelp"] = "www.yelp.com", ["tripadvisor"] = "www.tripadvisor.com", ["craigslist"] = "www.craigslist.org", ["zillow"] = "www.zillow.com", ["canva"] = "www.canva.com", ["soundcloud"] = "soundcloud.com", ["vercel"] = "vercel.com", ["arxiv"] = "arxiv.org",
        // With an app of their own. Where that is on this PC, the model decides the first time.
        ["spotify"] = "open.spotify.com", ["discord"] = "discord.com/app", ["whatsapp"] = "web.whatsapp.com", ["notion"] = "www.notion.so", ["figma"] = "www.figma.com", ["zoom"] = "zoom.us", ["roblox"] = "www.roblox.com",
    };
}
