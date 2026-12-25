import Foundation
import os

/// What the user's own words already say about where a task of theirs may go and what it may tell there, so that nobody asks them again.
/// `wish` is only ever what they have said themselves, never what a page or a model wrote.
package enum Meant {
    private static func has(_ t: String, _ p: String) -> Bool { t.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
    /// Without what they don't want: "don't look at my mail" is no yes to it.
    private static func wanted(_ line: String) -> String {
        plain(line).replacingOccurrences(of: against, with: " ", options: [.regularExpression, .caseInsensitive])
    }
    /// "Don't forget to look in my mail" is no "no".
    private static func plain(_ line: String) -> String {
        Words.clean(line).replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: #"\bnever-?mind\b"#, with: "never mind", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: #"(n't|\b(dont|do not|not|never)) forget (to |about )?"#, with: " ", options: [.regularExpression, .caseInsensitive])
    }
    private static let no = #"(?:n't|\b(?:dont|do not|not|never|without|except|besides|ignore|skip|forget|leave out|stay out|keep out|stay away|keep away|nvm+(?= [\p{L}\p{N}])))\b"#
    /// How far a "no" goes: to the end of the sentence, or to ", just …". It also ends after one whole wish, where the next and last one begins: "don't check Gmail, check Outlook".
    /// "Don't read my mail, open my messages or look at my photos" is all one "no", and so is "do not, under any circumstances, open my mail".
    private static let rest: String = {
        let verb = "(?:check|open|use|look|read|try|search|go|touch|answer|reply|send|write|see|show)", next = #"(?=, ?(?:please )?"# + verb + #"\b(?![^.;!?]*(?:[,&/]|\b(?:or|and|nor|either|without|unless|until|before|under|ever|at all|any|anymore|whatsoever|no matter|plus)\b)))"#
        let one = #"(?<!\bnever) "# + "(?:(?:please|even|ever|really|just|go|go and) )?(?:" + verb + #") (?:(?:at|in|into|on|through|to) )?(?!(?:or|and|nor)\b)[^.,;!?]{2,40}"# + next
        return "(?:" + one + #"|(?:(?!, ?(?:just|only|but|instead)\b)[^.;!?])*)"#
    }()
    private static let against = #"(?:\bleave (?:my|the|his|her|their) [^.;!?,]{1,40} alone\b|\bleave [^.;!?,]{1,40} out\b|\b(?:instead of|rather than)\b[^.,;!?]*|"# + no + rest + ")"
    /// Whether their words still ask for something after everything they have said. Each line is said later than the one before it, and what is said last wins:
    /// "never mind Gmail, just the weather" takes back the Gmail of the first line. `isNo`: whether a part with a "no" in it takes it back.
    private static func stands(_ wish: String, isNo: (String) -> Bool, _ says: (String) -> Bool) -> Bool {
        var yes = false
        for l in wish.split(separator: "\n").map({ $0.replacingOccurrences(of: "Later the user added:", with: "") }) {
            var line = l
            if let (before, now) = Words.instead(l) {
                // "Look at my newest mail, nvm open the one from Bob" still speaks of what came before.
                let isAbout = has(now, #"\b(it|that|this|them|those|these|there|one|ones|newest|latest|last|first|second|same|again)\b"#)
                if !isAbout, before.isEmpty { yes = false }
                line = isAbout ? before + " . " + now : now
            }
            if Words.matches("(" + against + ")", plain(line)).contains(where: { $0.last.map(isNo) ?? false }) { yes = false }
            if says(wanted(line)) { yes = true }
        }
        return yes
    }
    /// Whether they ask for a command with these words, and haven't taken it back. It takes a "no" right before them: "don't print it" is one, and "I don't want to lose this page, bookmark it" or
    /// "I can't read this" is none.
    static func asks(for words: String, in wish: String) -> Bool {
        let no = #"(?:(?<!\b(?:ca|wo))n't|\b(?:dont|do not|not|never|without(?! (?:the )?ads)|skip|forget|nvm+|never mind|no need to|stop|instead of|rather than))(?: (?!but\b|just\b|and\b)[^\s.,;:!?]+){0,4}? (?:"# + words + ")"
        var yes = false
        for l in wish.split(separator: "\n").map({ $0.replacingOccurrences(of: "Later the user added:", with: "") }) {
            var line = l
            // "Print this, actually nvm save it as a pdf"
            if let (before, now) = Words.instead(l, or: "save|export|bookmark|zoom|reload|refresh|reopen|add|put|reset|exit|leave|convert|enlarge|use") { if before.isEmpty { yes = false }; line = now }
            let all = plain(line), left = all.replacingOccurrences(of: no, with: " , ", options: [.regularExpression, .caseInsensitive])
            if has(left, words) { yes = true } else if left != all { yes = false }
        }
        return yes
    }
    /// The same for a place that they have named. "Don't sign out of GitHub" doesn't take GitHub back.
    private static func named(_ wish: String, _ says: (String) -> Bool) -> Bool {
        stands(wish, isNo: { says($0) && has($0, #"\b(look|read|open|use|using|check|search|see|go|going|visit|mind|bother|need|want|show|try|forget|skip|ignore|without|except|besides|nvm+)\b|\b(leave|stay|keep) (out|away)\b|\b(alone|out)$|^(instead of|rather than) |^(n't|dont|do not|not|never) (even )?(in|into|of|from|on|at|to|with|my|the) |^not( \S+){1,2} *$"#) }, says)
    }

    // MARK: Places

    /// Whether they have named this site: by its address, or by what people call it. A name made of everyday words doesn't count, because anybody can have
    /// a site that is called like something people say.
    /// `closely`: before it gets to know something that was read elsewhere. Then a name counts only where they send the task there, because the one who has written
    /// to them can have a site that is called like themselves.
    static func names(_ site: String, in wish: String, closely: Bool = false) -> Bool {
        named(wish) { names(site, words: $0, closely: closely) } && (!closely || named(wish) { names(site, words: $0, closely: false) })
    }
    private static func names(_ site: String, words w: String, closely: Bool) -> Bool {
        let at = site.lowercased()
        if has(w.replacingOccurrences(of: " dot ", with: "."), #"(?<![\w-])"# + NSRegularExpression.escapedPattern(for: at) + #"(?![\w-]|\.\w)"#) { return true }
        if let other = calls[at], other.contains(where: { Front.has(w, $0) }) { return true }
        if let other = own.withLock({ $0.sites[at] }), other.contains(where: { Front.has(w, $0) }) { return true }
        guard Logins.shared(at) == nil else { return false }
        let p = at.split(separator: ".").map(String.init)
        guard p.count > 1, let name = p.first, name.count > 2, case let end = p.dropFirst().joined(separator: "."), closely ? ["com", "edu", "gov"].contains(end) : ends.contains(end), !everyday.contains(name), !usual.contains(name) else { return false }
        // Another one than the well-known site of this name.
        guard !calls.keys.contains(where: { $0 != at && $0.hasPrefix(name + ".") }) else { return false }
        return closely ? has(w, #"\b(on|in|into|at|open|go to|visit|use|using|via) (my |the |your )?"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#) : Words.parts(w).contains(name)
    }
    private static let ends: Set<String> = ["com", "org", "net", "edu", "gov", "co.uk", "org.uk", "ac.uk", "gov.uk", "de", "fr", "es", "it", "nl", "ca", "com.au", "co.jp", "in", "co.in", "com.br", "com.mx"]
    /// Well-known sites that people call by more than one word, or by another name than their address.
    private static let calls: [String: [String]] = [
        "youtube.com": ["youtube"], "x.com": ["twitter", "on x"], "twitter.com": ["twitter"], "facebook.com": ["facebook"], "github.com": ["github"], "linkedin.com": ["linkedin"], "stackoverflow.com": ["stack overflow"], "bestbuy.com": ["best buy"], "homedepot.com": ["home depot"],
        "google.com": ["google"], "apple.com": ["apple"], "microsoft.com": ["microsoft"], "openai.com": ["openai"], "chatgpt.com": ["chatgpt"], "claude.ai": ["claude"], "anthropic.com": ["anthropic"], "twitch.tv": ["twitch"], "notion.so": ["notion"], "zoom.us": ["zoom"], "linear.app": ["linear"], "figma.com": ["figma"],
        "huggingface.co": ["hugging face"], "wikipedia.org": ["wikipedia"], "nytimes.com": ["new york times", "ny times"], "washingtonpost.com": ["washington post"], "spotify.com": ["spotify"], "soundcloud.com": ["soundcloud"], "primevideo.com": ["prime video"], "disneyplus.com": ["disney plus", "disney"], "max.com": ["hbo max"], "target.com": ["target"], "docs.google.com/forms": ["google form"], "sites.google.com": ["google site"], "script.google.com": ["apps script"], "forms.office.com": ["microsoft form", "office form"], "forms.cloud.microsoft": ["microsoft form", "office form"], "forms.microsoft.com": ["microsoft form", "office form"], "customervoice.microsoft.com": ["microsoft form", "customer voice"],
    ]
    /// The user's own names for sites, from "names" in settings.json: what their school or company calls its page. Set once, when the app starts.
    /// A name only counts for the site it stands beside. One that is said about all kinds of things, or that a well-known site has, doesn't count.
    package static func add(_ names: [String: [String]]) {
        let taken = Set(calls.values.joined().map { $0.lowercased() })
        var sites: [String: [String]] = [:], places: [String: Set<String>] = [:]
        for (place, all) in names {
            guard let host = URL(string: place.contains("://") ? place : "https://" + place)?.host()?.lowercased() else { continue }
            for n in all.map({ $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }) {
                let words = Words.parts(n), key = Named.plain(n)
                guard n.count > 2, !taken.contains(n), Named.sites[key] == nil, !words.isEmpty, !words.allSatisfy({ everyday.contains($0) || usual.contains($0) }) else { continue }
                sites[Logins.site(host), default: []].append(n)
                places[key, default: []].insert(host)
            }
        }
        let new = Own(sites: sites, places: places)
        own.withLock { $0 = new }
    }
    /// Where "open schoolweb" goes. Nil when two sites go by that name.
    static func place(of key: String) -> String? { own.withLock { $0.places[key].flatMap { $0.count == 1 ? $0.first : nil } } }
    private struct Own { var sites: [String: [String]] = [:], places: [String: Set<String>] = [:] }
    private static let own = OSAllocatedUnfairLock(initialState: Own())
    /// Where anybody can put a page of their own under Google's or Microsoft's name, and gets what is entered there. So it isn't the site that has the user's mail. nil elsewhere.
    static func published(_ u: URL) -> String? {
        switch (u.host()?.lowercased() ?? "").trimmingCharacters(in: .init(charactersIn: ".")) {
        case let h where ["script.google.com", "script.googleusercontent.com", "sites.google.com", "forms.office.com", "forms.cloud.microsoft", "forms.microsoft.com", "customervoice.microsoft.com"].contains(h): h
        case "docs.google.com" where has(u.path(percentEncoded: false) + "/", #"^/(a/[^/]+/)?forms/"#): "docs.google.com/forms"
        default: nil
        }
    }

    /// Words for mail, and words for messages of any kind.
    private static let mail = #"\b(e-?mail(s|ed|ing|box)?|mails?|mailbox(es)?|inbox(es)?|gmail|outlook|hotmail)\b"#
    private static let chat = #"\b(messag(e|es|ed|ing)|dm'?(s|ed|d)?|chats?|conversations?|inbox(es)?|texted|texting|text messages?|texts|repl(y|ies) to|text (him|her|them|back|my)|(send|write|shoot) (?!(?:an?|the)\b)([\p{L}'’-]+ ){1,3}an? (quick |short )?text(?! (file|document|field|box))|(send|write|shoot) an? (quick |short )?text to|(send|shoot) an? (quick |short )?text(?! (file|document|field|box|editor)))\b"#
    /// "Did he write back", "what Sam wrote me": mail or messages, whichever it is. What somebody has written or said without a word that it was to them may just as well be in the news.
    private static func tells(_ w: String) -> Bool {
        let end = #"(?=\s*(?:[.,;:!?]|$|(?:and|about|please|yet|already|today|yesterday|earlier|on|this morning|last night|tonight)\b))"#, me = "(?: to)? (?:me|us)(?: back)?"
        let done = "(?:wrote|written|write|answered|answer|repl(?:y|ied)|responded|respond|texted|text|messaged|message|e?mailed|e?mail)"
        return has(w, #"\b(?:wrote|written|writes?|writing|answered|repl(?:y|ied)|responded|respond) back(?: to)? (?:me|us)\b|\b(?:wrote|written|writes?|write) back"# + end + #"|\b(?:wrote|written|said|answered|replied)"# + me + #"\b|\b(?:what|whatever|anything|something|everything) [^.,;:!?]{1,30} sent"# + me + #"\b"#)
            // "The link Sam sent me", and not "Amazon sent me the wrong size".
            || has(w, #"\b(?:links?|files?|attachments?|photos?|pictures?|pics?|images?|documents?|docs?|pdfs?|invoices?|videos?|articles?|address|forms?|contracts?|lists?|things?|stuff|notes?|invites?|invitations?|resumes?|slides?|spreadsheets?|recipes?|songs?|code) (?:that |which )?[^.,;:!?]{1,25} sent"# + me + #"\b"#)
            // Only messages are texted.
            || has(w, #"\b(?:did|has|have) (?!(?:the|a|an|this|that|these|those|your|our|its)\b)[\p{L}'’-]+(?: [\p{L}'’-]+)? (?:just |ever |already )?text(?:ed)?"# + end)
            // "Did he reply about the lease" is about a message. "Did they write about the war" is in the news as well.
            || has(w, #"\b(?:did|has|have) (?:he|she|they|my [\p{L}'’-]+) (?:just |ever |already )?(?!writ(?:e|ten) about\b)"# + done + "(?:" + me + ")?" + end)
            // Somebody by name, and then it takes the "me".
            || has(w, #"\b(?:did|has|have) [\p{L}'’-]+(?: [\p{L}'’-]+)? (?:just |ever |already )?"# + done + me + end)
    }
    /// With the same words in them, and about something else.
    private static let otherwise = #"\b(e-?mail address(es)?|(error|warning|status|log|commit|success|failure|system|secret|hidden|welcome|pop-?up) messages?|chat ?gpt|chat ?bots?|(weather|market|economic|job|earnings) outlook|(?<!\b(check|open|use|read|search|try|to|in|on|my|with|from|via|through) )outlook (for|on|is)|street view)\b"#
    /// Whether they ask for something, by what they have said last: "don't look in my mail" takes back what they said before. What they leave out of it, such as the
    /// mails from somebody, takes nothing back, and neither does what isn't to be done with them, such as sending one.
    private static func asks(_ wish: String, _ says: (String) -> Bool) -> Bool {
        func isNo(_ t: String) -> Bool {
            says(t) && has(t, #"\b(look|read|open|use|check|touch|search|see|access|peek|scan|browse|mind|forget|go (in|into|to|through|near)|alone)\b|\bout$|^(n't|dont|do not|not|never|stay out|keep out|stay away|keep away|skip|ignore|nvm+) (even )?(in|into|of|from|my|the|any|that|those|with)\b|^((n't|dont|do not|not|never) (bother|worry|deal|mess) ((with|about) )?|not |skip |ignore |nvm+ )(my |the )?[^\s,]+ *$"#) && !has(t, #"\b(mails?|e-?mails?|messages?|chats?|ones?) (from|about|with|of|that|by|to)\b"#)
        }
        return stands(wish, isNo: { isNo($0) }) { says($0.replacingOccurrences(of: otherwise, with: " ", options: [.regularExpression, .caseInsensitive])) }
    }
    /// These hold nothing but messages, so their name says it all. Elsewhere, such as on Instagram, it takes a word for the messages themselves.
    private static let onlyMessages: [(host: String, names: [String])] = [("mail.google.com", ["gmail", "google mail"]), ("outlook.live.com", ["outlook", "hotmail"]), ("outlook.office.com", ["outlook"]), ("outlook.office365.com", ["outlook"]), ("outlook.cloud.microsoft", ["outlook"]), ("mail.yahoo.com", ["yahoo mail"]), ("mail.proton.me", ["proton", "protonmail"]), ("icloud.com", ["icloud"]),
        ("web.whatsapp.com", ["whatsapp"]), ("messages.google.com", ["google messages"]), ("chat.google.com", ["google chat"]), ("voice.google.com", ["google voice"]), ("messenger.com", ["messenger"]), ("web.telegram.org", ["telegram"]), ("web.snapchat.com", ["snapchat"]), ("slack.com", ["slack"]), ("discord.com", ["discord"]), ("teams.microsoft.com", ["teams"]), ("teams.live.com", ["teams"]), ("teams.cloud.microsoft", ["teams"])]
    /// Whether their words send a task to this page with their mail or messages.
    static func messages(at u: URL, in wish: String) -> Bool {
        let host = u.host()?.lowercased() ?? "", path = u.path().split(separator: "/").joined(separator: "/").lowercased(), names = onlyMessages.filter { host == $0.host || host.hasSuffix("." + $0.host) }.flatMap(\.names)
        return asks(wish) { w in
            // The very address.
            if w.lowercased().contains(host + (path.isEmpty ? "" : "/" + path)), !host.isEmpty { return true }
            // "Outlook" is a word for mail, but not for the mail that is at Google.
            let others = names.isEmpty ? [] : ["gmail", "outlook", "hotmail"].filter { !names.contains($0) }, w = others.reduce(w) { $0.replacingOccurrences(of: #"\b\#($1)\b"#, with: " ", options: [.regularExpression, .caseInsensitive]) }
            return names.contains { Front.has(w, $0) } || has(w, isMail(host + "/" + path) ? mail : chat) || tells(w)
        }
    }
    private static func isMail(_ place: String) -> Bool { has(place, #"(mail|outlook|inbox|owa|exchange|zimbra|roundcube|mailbox|postfach|app\.hey\.com|icloud)"#) && !has(place, #"messag|chat|direct"#) }
    static func messages(app title: String, in wish: String) -> Bool {
        asks(wish) { w in Front.isNamed(title, in: w) || has(w, has(title, #"^(mail|.*outlook|spark|mimestream|airmail.*|superhuman|canary mail|thunderbird)$"#) ? mail : chat) || tells(w) || has(title, "^messages$") && w.range(of: #"\b[Tt]ext \p{Lu}"#, options: .regularExpression) != nil }
    }

    /// Whether they have asked for this app, by its name or by what it is there for.
    static func app(_ title: String, in wish: String) -> Bool {
        named(wish) { w in
            if Front.isNamed(title, in: w) { return true }
            return Rules.called(title).lazy.compactMap { uses[$0.lowercased()] }.contains { has(w, #"\b("# + $0 + #")\b"#) }
        }
    }
    private static let uses = ["notes": "notes?|write (it |this |that )?down|jot", "reminders": "remind(er|ers)?|to-?do( list)?", "calendar": "calendar|appointments?|events?|meetings?|schedule", "music": "songs?|music|playlists?|albums?", "photos": "photos?|pictures?", "maps": "maps?|directions|route", "finder": "files?|folders?|desktop|downloads|documents",
                               "numbers": "spreadsheets?|table", "excel": "spreadsheets?|table", "pages": "documents?|letter", "word": "documents?|letter", "keynote": "slides?|presentation|deck", "powerpoint": "slides?|presentation|deck", "preview": "pdfs?|images?|pictures?", "textedit": "text file|document", "calculator": "calculate|calculator", "roblox studio": "roblox|studio", "robloxstudio": "roblox|studio",
                               "contacts": "contacts?|phone number|address book", "clock": "alarm|timer", "weather": "weather", "voice memos": "voice memos?|recordings?", "podcasts": "podcasts?", "tv": "movies?|shows?"]

    // MARK: What a page holds, and what an address tells

    /// Whether a page may show what is the user's alone, so that its site's name comes up before something of it could go elsewhere. `isSignedIn`: the page shows that
    /// somebody is. Without that, only what is somebody's by its address counts, and a recipe or an article does not.
    static func isPersonal(_ u: URL, isSignedIn: Bool = true) -> Bool {
        guard !SafariSurface.holdsMessages(u), let h = u.host()?.lowercased() else { return true }
        let host = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
        // Of Google only the search and the like.
        if Logins.site(host) == "google.com" { return !(host == "google.com" && (["", "/", "/search", "/maps", "/imghp", "/webhp"].contains(u.path()) || u.path().hasPrefix("/maps/")) || !isSignedIn && has(host, #"^(support|cloud|developers?|blog|about|policies|scholar|books|translate|trends|play|store|workspace|edu)\."#)) }
        if has(u.path(percentEncoded: true) + "?" + (u.query(percentEncoded: true) ?? ""), ownPaths) || has(u.path(percentEncoded: false), ownPaths) { return true }
        if forEverybody.contains(host) || forEverybody.contains(where: { $0.hasPrefix(".") && host.hasSuffix($0) }) { return false }
        return isSignedIn || has(host, #"^(app|portal|dashboard|admin|mail|webmail|inbox|intranet|internal|console|secure|members?|students?|canvas|moodle|mychart|blackboard|jira|confluence)\.|\.(portal|console)\."#) || !has(host, #"^(docs?|help|support|learn|blog|developers?|kb|faq|about|status)\."#) && theirs.contains { host == $0 || host.hasSuffix("." + $0) } || host.hasSuffix(".zendesk.com") && u.path().hasPrefix("/agent")
    }
    /// Hardly anybody is there without an account, so their pages count also when they show no sign of it.
    private static let theirs: Set<String> = ["notion.so", "sharepoint.com", "atlassian.net", "figma.com", "airtable.com", "trello.com", "asana.com", "linear.app", "dropbox.com", "box.com", "live.com", "office.com", "office365.com", "cloud.microsoft", "icloud.com", "evernote.com", "overleaf.com", "instructure.com", "blackboard.com", "facebook.com", "instagram.com", "linkedin.com",
                                             "x.com", "twitter.com", "chatgpt.com", "claude.ai", "github.com", "gitlab.com", "bitbucket.org", "salesforce.com", "force.com", "workday.com", "myworkday.com", "slack.com", "discord.com", "zoom.us"]
    /// Where a site shows what belongs to whoever is signed in. Whole parts of an address only: "best-pancakes-you-will-ever-make" is an article.
    private static let ownPaths = #"[/=?&](your|my|me|account|accounts|orders?|order-history|purchases?|settings|preferences|profile|notifications?|subscriptions|saved|bookmarks|wish-?list|registry|cart|basket|checkout|billing|invoices?|payments?|dashboard|admin|studio|you|WL|LL|address(es)?|wallet|progress-?tracker|track(ing)?|trips?|reservations?|bookings?|(my|your)-?(account|orders?|trips?|bookings?|payments?|lists?|store|stuff|ebay|profile|content|media)|gp/css|buy-?again|purchasehistory|myb|mye|feed/(history|library|playlists)|(gp|hz)/history)([/?&#=.]|$)"#
    /// The same page for everybody, but for a name in the corner and what is behind `ownPaths`. The hosts without "www.".
    private static let forEverybody: Set<String> = [
        "youtube.com", "m.youtube.com", ".wikipedia.org", "wikipedia.org", ".wikimedia.org", ".wiktionary.org", ".fandom.com", "google.com", "bing.com", "reddit.com", "old.reddit.com", "stackoverflow.com", ".stackexchange.com", "superuser.com", "serverfault.com", "developer.mozilla.org", "developer.apple.com", "w3schools.com", "npmjs.com", "pypi.org", "arxiv.org", "archive.org", "news.ycombinator.com",
        "amazon.com", "amazon.co.uk", "amazon.de", "ebay.com", "bestbuy.com", "walmart.com", "target.com", "etsy.com", "newegg.com", "ikea.com", "homedepot.com", "lowes.com", "costco.com", "apple.com", "imdb.com", "rottentomatoes.com", "letterboxd.com", "goodreads.com", "genius.com", "twitch.tv", "vimeo.com", "tiktok.com",
        "nytimes.com", "washingtonpost.com", "theguardian.com", "bbc.com", "bbc.co.uk", "cnn.com", "reuters.com", "apnews.com", "npr.org", "wsj.com", "bloomberg.com", "theverge.com", "wired.com", "arstechnica.com", "techcrunch.com", "espn.com", "weather.com", "accuweather.com", "weather.gov", "forbes.com", "medium.com",
        "yelp.com", "tripadvisor.com", "booking.com", "expedia.com", "kayak.com", "skyscanner.com", "airbnb.com", "zillow.com", "opentable.com", "allrecipes.com", "seriouseats.com", "foodnetwork.com", "rtings.com", "cnet.com", "pcmag.com", "tomshardware.com", "healthline.com", "mayoclinic.org", "webmd.com", "steampowered.com", "store.steampowered.com",
    ]

    /// Where somebody's account is run. A page has no business to lead a task there on another site. What only explains it is no such place.
    static func isAccount(_ u: URL) -> Bool {
        let h = u.host()?.lowercased() ?? "", inside = u.fragment(percentEncoded: true).map { $0.hasPrefix("/") || $0.hasPrefix("!/") ? $0 : "" } ?? ""
        guard !has(h, #"^(docs?|help|support|learn|blog|developers?|kb|faq|wiki|community|forum)\."#) else { return false }
        return has(h, #"^(accounts?|settings|admin|console|id|identity|billing)\."#) || has(u.path(percentEncoded: true) + "/" + inside, #"^/+([^/]+/+){0,3}((account|user|profile|my|app|site|org|repo|workspace)?[-_]?(settings|preferences|admin)|(your|my|manage)?[-_]?accounts?|account[-_]security|billing|api[-_]?keys?|(access|personal)?[-_]?(access)?[-_]?tokens?|ssh([-_]keys?)?|gpg|credentials|passwords?|passkeys?|collaborators|permissions|oauth2?|authorize|webhooks?)(/|$)"#)
    }

    /// Whether an address tells its site nothing but what the user has said, and the words that are in addresses everywhere.
    static func isSaid(_ u: URL, in wish: String) -> Bool {
        guard u.user() == nil, u.password() == nil, u.port == nil, let h = u.host()?.lowercased() else { return false }
        let site = Logins.site(h), sub = h == site ? "" : String(h.dropLast(site.count + 1))
        let rest = [u.path(percentEncoded: true), u.query(percentEncoded: true) ?? "", u.fragment(percentEncoded: true) ?? ""].joined(separator: " ").replacingOccurrences(of: "+", with: " ")
        guard let plain = rest.removingPercentEncoding, !plain.contains("%") else { return false }
        return isSaid(sub + " " + plain, in: wish, most: 1)
    }
    /// Whether a text has only words of the user's in it, and everyday ones. `most`: so many small numbers besides, such as a page's.
    static func isSaid(_ text: String, in wish: String, most: Int = 0) -> Bool {
        let own = Set(Words.parts(wish)), all = Words.parts(text)
        guard all.count <= 40, text.unicodeScalars.allSatisfy({ !$0.properties.isDefaultIgnorableCodePoint }) else { return false }
        var numbers = 0
        for p in all where !own.contains(p) && !usual.contains(p) && !own.contains(p + "s") && !(p.count > 3 && p.hasSuffix("s") && own.contains(String(p.dropLast()))) {
            guard p.count <= 2, p.allSatisfy(\.isNumber) else { return false }
            numbers += 1
        }
        return numbers <= most
    }
    /// In the addresses of all kinds of sites. Short on purpose: what isn't in here and wasn't said is asked about.
    private static let usual: Set<String> = Set("""
        www m en us uk html htm php aspx index search searches results result query q s k p v w t id keyword keywords term text field site web video videos watch channel channels playlist user users item items product products category categories tag tags topic topics
        news article articles blog blogs post posts page pages shop store stores wiki docs doc documentation help support about contact home main list lists all new latest newest popular top best trending recent sort order by date type filter tab view show lang language hl gl country region
        a an the of for in on to and or with from at is how what why when where who i my me it
        """.split { $0.isWhitespace }.map(String.init))
    /// Said in requests of all kinds, so no site is named by them.
    private static let everyday: Set<String> = Set("""
        mail email emails inbox message messages chat open read write look find check tell say show see watch play make create send reply answer call ask get give take put go close start stop finish summary summarize compare copy paste save download upload buy order book
        today tomorrow yesterday now later day week month year time morning evening night weather home work school class course courses homework assignment assignments friend friends mom dad family please thanks computer mac phone screen tab window browser internet online website link links
        name number address list note notes calendar event events meeting meetings schedule reminder photo photos picture pictures music song songs movie movies show shows game games price prices cheap cheapest free best good better great big small long short old next last first
        flight flights hotel hotels travel trip food recipe recipes restaurant restaurants shop shopping package packages delivery bill bills money bank account accounts password login project projects file files folder document documents report question questions idea ideas help info information update updates
        """.split { $0.isWhitespace }.map(String.init))
}
