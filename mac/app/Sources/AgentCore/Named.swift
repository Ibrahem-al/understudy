import Foundation

/// "Open YouTube", "go to wikipedia.org", "open Blender": a wish that is nothing but the name of one site or app needs no model. The name has to be an address, or in the
/// list below, or an app on this Mac, or one that the user has said before in a task that ended well. When anything is unclear it is nil, and the model decides as always.
package enum Named: Equatable, Sendable {
    case page(URL)
    /// By the name that finds it.
    case app(String)
    package var isPage: Bool { if case .page = self { true } else { false } }

    private enum Kind { case any, site, app }
    /// What stands after "open", in small letters and without "the" and "my", when the sentence is nothing else.
    private static func wish(_ s: String) -> (name: String, kind: Kind, isMine: Bool, isBare: Bool)? {
        let t = Words.clean(s).lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "’", with: "'")
        let polite = #"(?:(?:ok|okay|hey|please|can you|could you|would you|will you|just|now|and|then|go ahead and|i want you to|i need you to|i want to|i'd like to),? )*"#
        let after = #"(?:,? (?:please|now|right now|for me|real quick|quickly|again|thanks|thank you))*[.!?]*"#
        guard let m = Words.matches("^" + polite + #"(open up|open|go to|take me to|bring me to|get me to|pull up|bring up|show me|visit|navigate to|head to|head over to|launch) (.+?)( (?:in|on) (?:safari|my browser|the browser|a new tab|a tab)| in a new (?:browser |safari )?tab| on (?:my|this|the) (?:mac|computer|screen))?"# + after + "$", t).first else { return nil }
        let isMine = m[2].hasPrefix("my "), isBare = !isMine && !m[2].hasPrefix("the ") && !m[1].hasPrefix("show")
        var name = m[2], kind = m[1] == "launch" ? Kind.app : m[3].isEmpty || m[3].hasPrefix(" on ") && !m[3].hasSuffix("browser") ? Kind.any : .site
        for w in ["the ", "my "] where name.hasPrefix(w) { name = String(name.dropFirst(w.count)) }
        if let k = Words.matches(#"^(.+?) (website|web site|site|homepage|home page|web page|webpage|app|application|program)$"#, name).first {
            let isApp = ["app", "application", "program"].contains(k[2])
            guard kind == .any || (kind == .app) == isApp else { return nil }
            (name, kind) = (k[1], isApp ? .app : .site)
        }
        return name.isEmpty || name.count > 200 ? nil : (name, kind, isMine, isBare)
    }

    /// `before`: the user's own tasks, the latest last. Only those count that ended with the page or app itself, because the model has given that address before it had read
    /// anything. So no page and no agent can have a say in what a name means.
    package static func find(_ goal: String, before: [Job] = [], app: (String) -> String? = { $0 == "finder" ? $0 : Rules.find($0) }) -> Named? {
        guard let (name, kind, isMine, isBare) = wish(goal) else { return nil }
        if kind != .app, let u = address(name) ?? local(name, as: goal) { return .page(u) }
        // A name, and nothing that could be a wish for more or be about what is there already.
        guard name.range(of: #"^[\p{L}\p{N}&+'.-]+( [\p{L}\p{N}&+'.-]+){0,3}$"#, options: .regularExpression) != nil else { return nil }
        let key = plain(name), site = kind == .app ? nil : (sites[key] ?? Meant.place(of: key)).flatMap { Session.shown("https://" + $0) }
        if site == nil, Words.isNoName(name) { return nil }
        // What they have meant by it before goes first. When that went wrong the last time, the model has another look. "My mail" can be another one than "Mail".
        if let j = before.last(where: { $0.byUser && $0.state.over && $0.added == nil && wish($0.goal).map { plain($0.name) == key && $0.kind == kind && $0.isMine == isMine && $0.isBare == isBare } == true }) {
            guard j.state == .done else { return nil }
            if j.log.contains(where: { $0.hasPrefix("show \"") }), let u = j.page.flatMap(Session.shown) { return .page(u) }
            if let l = j.log.last(where: { $0.hasPrefix("app show \"") }) { return .app(String(l.dropFirst(10).dropLast())) }
            return nil
        }
        // Where there is an app and a site of that name, nobody can tell which one they mean.
        let own = kind == .site || kind != .app && everyday.contains(key) ? nil : app(name)
        // "Show me the numbers", "open my photos", "open the preview" are rarely about the app of that name.
        guard own == nil || kind == .app || isBare else { return nil }
        switch (site, own) { case (let u?, nil): return .page(u); case (nil, _?): return .app(name); default: return nil }
    }
    static func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber || $0 == "+" } }

    /// The usual ends of an address. "Notes.txt" and "main.rs" are files.
    private static let ends: Set<String> = ["com", "org", "net", "edu", "gov", "io", "ai", "co", "dev", "tv", "me", "us", "uk", "ca", "de", "fr", "es", "it", "nl", "ch", "at", "eu", "au", "nz", "in", "jp", "kr", "br", "mx", "se", "no", "dk", "fi", "pl", "ie", "be", "info", "fm", "gg", "so"]
    private static func address(_ s: String) -> URL? {
        let t = s.replacingOccurrences(of: " dot ", with: ".")
        guard let m = Words.matches(#"^(?:https?://)?((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+([a-z]{2,}))(/\S*)?$"#, t).first, ends.contains(m[2]) else { return nil }
        // An address with a path can have capital letters that count, and those are gone here.
        return m[3].count > 1 ? nil : Session.shown("https://" + m[1])
    }
    /// "Open localhost 3000": a page that they are building on this Mac themselves. Only their own words lead there, never a page or a model, because opening an address like
    /// that can make something happen. It is only put before them: nothing without encryption is ever read.
    private static func local(_ name: String, as said: String) -> URL? {
        guard let m = Words.matches(#"^(?:(https?)://)?(localhost|127\.0\.0\.1)(?:(?::| port | )(\d{2,5}))?(/\S*)?$"#, name).first, m[3].isEmpty || (Int(m[3]) ?? 0) <= 65535 else { return nil }
        // Capital letters in the path count, and the name has lost them.
        guard let path = m[4].isEmpty ? "" : said.range(of: m[4], options: .caseInsensitive).map({ String(said[$0]) }) else { return nil }
        return URL(string: (m[1].isEmpty ? "http" : m[1]) + "://" + m[2] + (m[3].isEmpty ? "" : ":" + m[3]) + path).flatMap { isLocal($0) ? $0 : nil }
    }
    package static func isLocal(_ u: URL) -> Bool { ["http", "https"].contains(u.scheme) && ["localhost", "127.0.0.1"].contains(u.host()) && u.user() == nil && u.password() == nil }
    /// The page that a task of theirs has ended with, for "open it".
    package static func page(of j: Job) -> URL? { j.page.flatMap { s in Session.shown(s) ?? (j.byUser ? URL(string: s).flatMap { isLocal($0) ? $0 : nil } : nil) } }
    /// Apps whose names are everyday words: "open my mail" can be Gmail, and "open the news" a paper. The first time the model decides.
    private static let everyday: Set<String> = ["mail", "email", "calendar", "maps", "map", "music", "news", "weather", "home", "contacts", "tv", "books", "stocks", "clock", "phone", "games", "store", "player", "browser", "preview", "tips", "code", "passwords", "journal"]
    /// Sites that everybody means by their name, each with the address the model gives for it.
    static let sites: [String: String] = [
        "youtube": "www.youtube.com", "youtubemusic": "music.youtube.com", "youtubestudio": "studio.youtube.com", "google": "www.google.com", "gmail": "mail.google.com", "googlemaps": "maps.google.com", "googledrive": "drive.google.com", "googledocs": "docs.google.com",
        "googlesheets": "sheets.google.com", "googleslides": "slides.google.com", "googlecalendar": "calendar.google.com", "googlephotos": "photos.google.com", "googletranslate": "translate.google.com", "googlenews": "news.google.com", "googleclassroom": "classroom.google.com",
        "googlescholar": "scholar.google.com", "googleflights": "www.google.com/travel/flights", "googlecolab": "colab.research.google.com", "github": "github.com", "gitlab": "gitlab.com", "wikipedia": "www.wikipedia.org", "reddit": "www.reddit.com", "netflix": "www.netflix.com",
        "hulu": "www.hulu.com", "disney+": "www.disneyplus.com", "disneyplus": "www.disneyplus.com", "primevideo": "www.primevideo.com", "twitch": "www.twitch.tv", "amazon": "www.amazon.com", "ebay": "www.ebay.com", "etsy": "www.etsy.com", "walmart": "www.walmart.com",
        "bestbuy": "www.bestbuy.com", "ikea": "www.ikea.com", "instagram": "www.instagram.com", "facebook": "www.facebook.com", "twitter": "x.com", "x": "x.com", "tiktok": "www.tiktok.com", "linkedin": "www.linkedin.com", "pinterest": "www.pinterest.com", "quora": "www.quora.com",
        "chatgpt": "chatgpt.com", "claude": "claude.ai", "gemini": "gemini.google.com", "perplexity": "www.perplexity.ai", "huggingface": "huggingface.co", "kaggle": "www.kaggle.com", "stackoverflow": "stackoverflow.com", "hackernews": "news.ycombinator.com",
        "duckduckgo": "duckduckgo.com", "bing": "www.bing.com", "yahoo": "www.yahoo.com", "newyorktimes": "www.nytimes.com", "nytimes": "www.nytimes.com", "washingtonpost": "www.washingtonpost.com", "cnn": "www.cnn.com", "bbc": "www.bbc.com", "bbcnews": "www.bbc.com/news", "espn": "www.espn.com",
        "imdb": "www.imdb.com", "khanacademy": "www.khanacademy.org", "coursera": "www.coursera.org", "duolingo": "www.duolingo.com", "quizlet": "quizlet.com", "wolframalpha": "www.wolframalpha.com", "archiveorg": "archive.org", "airbnb": "www.airbnb.com", "expedia": "www.expedia.com",
        "yelp": "www.yelp.com", "tripadvisor": "www.tripadvisor.com", "craigslist": "www.craigslist.org", "zillow": "www.zillow.com", "canva": "www.canva.com", "soundcloud": "soundcloud.com", "vercel": "vercel.com", "arxiv": "arxiv.org",
        // With an app of their own. Where that is on this Mac, the model decides the first time.
        "spotify": "open.spotify.com", "discord": "discord.com/app", "whatsapp": "web.whatsapp.com", "notion": "www.notion.so", "figma": "www.figma.com", "zoom": "zoom.us", "roblox": "www.roblox.com",
    ]
}
