import Foundation

/// One plain thing to do, said in one plain sentence: "open YouTube", "look up the train prices to Lyon". It goes to Understudy in their own words, without asking a model first what they
/// want, and so half a second to a second and a half sooner. Whatever could mean more than that (several things, a word like "it", a file of theirs, a time, a "wait") is for the model.
public struct PlainTask: Equatable, Sendable {
    /// Their own words, without the name they called it by.
    public let goal: String
    /// What it is called when talking about it: "the train prices", "YouTube".
    public let name: String
    /// It only opens a site or an app that is known by name. Nothing is lost if they go on after that, so it needn't wait as long.
    public let opens: Bool
    /// It says of what, where to or for whom: "the opening hours of the pool". Without that, more may be coming.
    public let isWhole: Bool
    /// It is clear without anything that was said before: it names a place, a person or a thing. "Find a hotel near the station" isn't, right after talk about Lyon.
    public let standsAlone: Bool

    public init?(_ line: String) {
        guard !line.contains("\n"), line.count < 200 else { return nil }
        let goal = line.trimmingCharacters(in: .whitespacesAndNewlines).replacing(#/^(((hey|hi|okay|ok),? )?(talk ?back|under ?study)[,.!:]? )/#.ignoresCase(), with: "").replacing(#/,? (talk ?back|under ?study)(?=[.!?]*$)/#.ignoresCase(), with: "")
        var t = goal.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        t = t.replacing(#/[.!?]+$/#, with: "").replacing(#/,? (please|thanks|thank you|for me|real quick|quickly|now|right now)$/#, with: "").replacing(#/,? (please|thanks|thank you|for me|real quick|quickly|now|right now)$/#, with: "")
        t = t.replacing(#/^((hey|hi|ok|okay|alright|please|now|just|quickly|uh|um|can you|could you|would you|will you|i want you to|i need you to|i'd like you to|go ahead and),? )+/#, with: "")
        // "A strap that fits", and not "open that". At the beginning it is a question.
        t = Self.withoutRelative(t)
        // One sentence with one thing in it.
        guard t.firstMatch(of: #/[,;:!?"“”()]|\. |\b(and|then|or|but|plus|also|too|as well)\b/#) == nil else { return nil }
        // It may be about something said before, or about what is running.
        guard t.firstMatch(of: #/\b(it|its|it's|that|that's|them|they|their|theirs|those|these|there|he|she|him|his|her|hers|status|progress|one|ones|same|other|others|another|else|again|instead|rather|actually|both|result|results|task|tasks|back|more|different|your|you|yourself|we|us|our)\b/#) == nil else { return nil }
        // It may be put off, held back or taken back, or have a day in it, which has to be said in full.
        guard !Understudy.putsOff(t, marked: true), !Understudy.outOfSight(t, marked: true, alone: true), !Understudy.outOfSight(t, marked: false, alone: true), !Understudy.waitsForTheOthers(t),
              t.firstMatch(of: #/\b(not|no|never|don't|dont|doesn't|without telling|cancel|stop|forget|background|every|always|whenever|if|unless|tomorrow|tomorrow's|today's|tonight|tonight's|yesterday|yesterday's|week|weekend|month|first|second|remind|reminder)\b|n't\b/#) == nil else { return nil }
        // It may be about a file of theirs. Those are found here, by their name.
        guard t.firstMatch(of: #/\b(files?|folders?|invoices?|contracts?|receipts?|recordings?|homework|budgets?|bills?|statements?|certificates?|documents?|docs?|spreadsheets?|sheet|presentations?|slides?|pdf|pictures?|photos?|images?|screenshots?|projects?|places?|obby|tycoon|baseplate|essay|report|reports|resume|letter|draft|studio|roblox|blender|word|excel|pages|keynote|numbers|preview|scene|called|named|desktop|downloads?|\w+\.(rbxlx?|blend|docx?|pdf|png|jpe?g|txt|xlsx?|pptx?|key))\b/#) == nil else { return nil }

        // Somebody's newest video or song is on the web.
        if let m = t.wholeMatch(of: #/(open( up)?|play|show me|put on|watch|go to|pull up|bring up) (?<what>(the )?(newest|latest|most recent) (youtube )?(video|stream|episode|song|album|short|podcast|trailer) (by|from|of) (?!my\b)[^.]{2,40}|(?!my\b)[^.]{2,30}'s (newest|latest|most recent) (youtube )?(video|stream|episode|song|album|short|podcast|trailer))/#) {
            self.goal = goal; name = Self.short(String(m.what)); opens = false; isWhole = true; standsAlone = true; return
        }
        // What is in front of them.
        if t.wholeMatch(of: #/make (the text|the font|this text|this page|the page|the video|this video|this window|the window)( (on|of) (this|the) (page|screen|site|website))? (bigger|smaller|larger|full ?screen)|scroll (up|down)( a (bit|little))?( on (this|the) page)?|zoom (in|out)( a (bit|little))?( on (this|the) page)?|translate this page( (in)?to [a-z]+)?/#) != nil {
            self.goal = goal; name = ""; opens = false; isWhole = true; standsAlone = true; return
        }
        if let m = t.wholeMatch(of: #/(open( up)?|go( over)? to|take me to|bring up|pull up|show me|switch to|navigate to) (?<what>.+)/#) {
            let what = String(m.what)
            guard let known = Self.known(what) else { return nil }
            self.goal = goal; name = known; opens = true; isWhole = true; standsAlone = true; return
        }
        // Something to look up. "Find" and "check" can also be about what is on this Mac, so nothing of theirs may be in it.
        if let m = t.wholeMatch(of: #/(?<how>look up|look for|search( online| the web| the internet)? for|search|google|find( me)?|find out|check) (?<what>.+)/#) {
            let what = String(m.what), words = what.split(separator: " ")
            // "Find the contract with Telekom", "look for the bill for my car": that is something they have.
            if ["look for", "find", "find me", "check"].contains(String(m.how)), what.firstMatch(of: #/^the (?!(weather|news|forecast)\b)/#) != nil || what.replacing(#/\b(fits?|suits?) my\b|\bfor my (sister|brother|mom|mum|mother|dad|father|parents|son|daughter|kids?|wife|husband|girlfriend|boyfriend|friends?|boss|teacher|dog|cat)\b/#, with: "").firstMatch(of: #/\bmy\b/#) != nil { return nil }
            // "The opening hours" of what?
            guard words.count > 1, words.count < 18, !Self.ofSomething.contains(String(words[words.count - 1])) || words.count > 3 || what.contains("'s "), !TurnTaker.isOpen(what), !["in", "on", "under", "near", "less", "without", "around", "how", "what", "where", "is"].contains(words[words.count - 1]), what.firstMatch(of: #/^(some|any)thing\b/#) == nil, what.firstMatch(of: #/^(my|this|whether|the (tab|app|window)|out)\b|\b(in|on|from|of|if|whether) my\b|\b(this|here)\b/#) == nil else { return nil }
            // "Search YouTube for cat videos"
            self.goal = goal; name = Self.short(what.replacing(#/^[a-z ]{2,20}? for (?=.)/#, with: { Self.names.contains(String($0.output.dropLast(5))) ? "" : String($0.output) })); opens = false
            let whole = words.dropFirst().dropLast().contains { ["of", "to", "in", "for", "from", "at", "on", "near", "about", "by", "with", "without", "under", "between", "is", "are", "costs"].contains($0) }
            isWhole = whole; standsAlone = whole && t.firstMatch(of: #/\b(cheaper|better|closer|nearer|bigger|larger|smaller|faster|newer|older|longer|shorter|later|earlier|nearby|similar)\b/#) == nil
                // A name in it, by the way it is written.
                && goal.split(whereSeparator: \.isWhitespace).dropFirst().contains { w in w.first?.isUppercase == true && w != "I" && !w.hasPrefix("I'") && !w.hasPrefix("I\u{2019}") }
            return
        }
        return nil
    }

    /// "A strap with fits" for "a strap that fits": what is left of "that" and "which" is about something said before.
    private static func withoutRelative(_ t: String) -> String {
        t.replacing(#/\b([a-z]+) (that|which|who)(?= (is|are|was|were|has|have|had|costs?|fits?|works?|can|could|goes|comes|does|do|sells?|opens?|closes|makes?|plays?|looks?|takes?|starts?|shows?|says?|teach(es)?|explains?) )/#.wordBoundaryKind(.simple), with: { ["up", "for", "search", "google", "find", "me", "out", "check", "open", "show", "to"].contains($0.output.1) ? String($0.output.0) : $0.output.1 + " with" })
    }
    /// Hardly anybody stops after one of these.
    static let ofSomething: Set<String> = ["hours", "times", "price", "prices", "cost", "address", "number", "name", "reviews", "directions", "way", "recipe", "rules", "date", "lyrics"]
    /// It asks for something to be done, in so many words: "write a note that says…". Whoever has to work out what is wanted needn't think about it first.
    /// `alone`: nothing was said or done before that it could be about.
    public static func isRequest(_ line: String, alone: Bool) -> Bool {
        let t = line.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacing(#/^\s*((hey|hi|ok|okay|alright|all right|so|please|now|just|quickly|uh|um|talk ?back|understudy|can you|could you|would you|will you|i want you to|i need you to|i'd like you to|go ahead and|first)[,.!]? )+/#, with: "")
        guard t.firstMatch(of: #/^(open|go( over)? to|take me|bring up|pull up|show|switch|navigate|look (up|for)|search|google|find|check|get|play|put on|pause|skip|mute|unmute|turn|make|put|add|write|type|send|reply|book|order|buy|reserve|rename|save|move|copy|paste|translate|summarize|compare|schedule|create|start|close|scroll|zoom|watch|download|upload|post|share|log in|sign in|fill in|select|click|press|sort|text|email|message)\b/#) != nil,
              t.firstMatch(of: #/\b(actually|instead|again|rather|other|another|wait|no|never ?mind|same|task|tasks|results?|and (don't|do not|not))\b/#) == nil else { return false }
        // "Pause the hotel search", "show me what you found"
        return alone || t.firstMatch(of: #/^(pause|skip) (?!(the )?(music|song|video|track|movie|podcast))|\bon hold\b|\byou\b|\b(search|lookup)$|\b(status|progress)\b/#.wordBoundaryKind(.simple)) == nil && withoutRelative(t).firstMatch(of: #/\b(it|that|them|those|these|there|one|ones|also|too|else|more)\b/#) == nil
    }
    /// How many things it may be: "open the news, add milk to my list and look up the weather" are three.
    public static func pieces(_ line: String) -> Int {
        1 + line.lowercased().replacing(#/,? and (log|sign) in\b|,? and (tell me|let me know|show me|read me|see|play|open|read) (it|that|them|what|where|how|when|which|who|whether|if)\b/#, with: "").matches(of: #/([,;]|[.!?] +(?=\w))( ?(and|then|also|plus)\b)*|\b(and|then|plus|also)( (then|also))?\b/#).count
    }

    /// Sites and apps that nobody has to think about, and what they are called. Nil: that could be anything, also a file of theirs.
    private static func known(_ what: String) -> String? {
        let w = what.replacing(#/^the (?=(app|website|site|browser)\b)/#, with: "").replacing(#/^the /#, with: "").replacing(#/( |^)(web ?site|web ?page|home ?page|site|app)$/#, with: "")
        // "example.com"
        if w.firstMatch(of: #/^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|edu|gov|io|ai|dev|app|co|uk|de|fr|es|it|nl|ca|au|tv|me)$/#) != nil { return w }
        if let own = w.wholeMatch(of: #/(my )?(e-?mails?|mail|inbox|calendar|messages|dms|notes|reminders|contacts|shopping cart|bookmarks|watch later( list)?|subscriptions|feed|playlists?|library|account)( on (?<on>[a-z ]+))?/#) {
            // "Open library" may be the one in town.
            guard w.hasPrefix("my ") || ["mail", "email", "e-mail", "calendar", "messages", "notes", "reminders", "contacts"].contains(w) else { return nil }
            if let on = own.on, !names.contains(String(on)) { return nil }
            return w.hasPrefix("my ") ? "your " + w.dropFirst(3) : "the " + w
        }
        if ["news", "weather", "weather forecast", "weather app", "weather page", "news page"].contains(w) { return "the " + w }
        return names.contains(w) ? w.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ").replacingOccurrences(of: "Youtube", with: "YouTube").replacingOccurrences(of: "Github", with: "GitHub").replacingOccurrences(of: "Chatgpt", with: "ChatGPT") : nil
    }
    private static let names: Set<String> = [
        "youtube", "youtube music", "google", "gmail", "google maps", "google drive", "google docs", "google calendar", "google translate", "maps", "github", "reddit", "wikipedia", "amazon", "ebay", "netflix", "spotify", "twitch", "discord", "instagram", "facebook", "whatsapp",
        "tiktok", "twitter", "x", "linkedin", "pinterest", "snapchat", "telegram", "slack", "zoom", "notion", "figma", "canva", "trello", "dropbox", "icloud", "outlook", "chatgpt", "claude", "gemini", "perplexity", "duolingo", "khan academy", "quizlet", "stack overflow",
        "hacker news", "steam", "epic games", "imdb", "disney plus", "hulu", "prime video", "apple music", "apple tv", "soundcloud", "etsy", "walmart", "target", "best buy", "ikea", "airbnb", "booking", "uber", "uber eats", "doordash", "paypal", "safari", "chrome", "firefox", "finder",
        "calculator", "app store", "facetime", "music", "podcasts", "books", "stocks", "clock", "freeform", "obsidian", "vs code", "cursor", "xcode",
    ]
    /// "the train prices" from "the train prices to Lyon".
    private static func short(_ what: String) -> String {
        var w = what.split(separator: " ").map(String.init)
        // A question has no name.
        if let first = w.first, ["who", "what", "when", "where", "why", "how", "which"].contains(first) { return "" }
        if let i = w.indices.dropFirst().first(where: { ["to", "in", "of", "for", "from", "on", "at", "with", "without", "near", "about", "by", "under", "between", "costs", "cost", "around", "less", "who", "which", "on", "is", "are"].contains(w[$0]) && $0 > (["a", "an", "the", "some"].contains(w[0]) ? 1 : 0) }) { w = Array(w[..<i]) }
        w.removeAll { ["good", "best", "nice", "great", "cheap", "cheapest", "quick", "easy"].contains($0) } ; w = Array(w.prefix(5)); if w.count < 2 { return w.first.map { "the " + $0 } ?? "" }; if ["a", "an", "some"].contains(w[0]) { w[0] = "the" } else if !["the", "how", "what", "when", "where", "who", "why", "which"].contains(w[0]), !w[0].hasSuffix("'s") { w.insert("the", at: 0) }
        return w.joined(separator: " ")
    }
}
