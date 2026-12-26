import Foundation

/// Text from agents, pages and models, made safe to show in a question. What is shown there must be all there is, on one line, and not pretend to
/// be anything else.
package enum Words {
    /// The same text a little later: "5 seconds ago" says nothing about what it belongs to.
    static func timeless(_ s: String) -> String {
        s.replacingOccurrences(of: #"\b(\d+|a few|an?|one) ?(s|secs?|seconds?|m|mins?|minutes?|moment) ago\b|\bjust now\b"#, with: "now", options: [.regularExpression, .caseInsensitive])
    }
    /// What went wrong, as the user reads or hears it.
    package static func whyNot(_ problem: String) -> String { problem == SafariSurface.gone ? "You closed the tab." : "It didn't work: \(toThem(problem))." }
    /// What the models are told about "the user", said to them.
    static func toThem(_ s: String) -> String {
        [("the user has ", "you have "), ("the user hasn't ", "you haven't "), ("the user hasn’t ", "you haven’t "), ("the user doesn't ", "you don't "), ("the user's ", "your "), ("the user’s ", "your "), ("the user ", "you ")].reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .caseInsensitive) }
    }
    /// Without characters that can't be seen or that turn the text around, and with single spaces.
    static func clean(_ s: String) -> String {
        let seen = s.unicodeScalars.map { c -> Character in
            switch c.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator: " "
            case .format, .privateUse, .surrogate, .unassigned: c == "\u{200D}" ? "\u{200D}" : "\u{FFFD}" // the first one joins emoji
            default: Character(c)
            }
        }
        return String(String.UnicodeScalarView(seen.flatMap(\.unicodeScalars))).replacingOccurrences(of: "\u{FFFD}", with: "").split(separator: " ").joined(separator: " ")
    }
    /// The letters a rule should judge: what looks like a letter is one, and what can't be seen isn't there.
    static func plain(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars where !c.properties.isDefaultIgnorableCodePoint {
            switch c.value {
            case 0x2100...0x214F, 0x2460...0x24FF, 0xFF00...0xFFEF, 0x1D400...0x1D7FF, 0x1F130...0x1F189: out.append(contentsOf: String(c).precomposedStringWithCompatibilityMapping.unicodeScalars)
            default: out.append(c)
            }
        }
        return clean(String(out))
    }
    /// A name in quotes. Quotes in the name can't end them, and a cut can be seen.
    package static func quote(_ s: String, most: Int = 60) -> String {
        let c = clean(s).replacingOccurrences(of: "[“”„«»\"]", with: "'", options: .regularExpression)
        return "“" + (c.count > most ? c.prefix(most).trimmingCharacters(in: .whitespaces) + "…" : c) + "”"
    }
    private static let openIt = #"^((ok(ay)?|no|yes|now|please|actually|wait|and|then|just|can you|could you|would you|you can),? )*((open|show me|show|pull up|bring up) (it|that|this|the page|that page|the video)|(pull|bring) (it|that|the page) up|take me there|go there)( up| now| please| for me| after all)*[.!?]*$"#
    /// What is done at once, without a model: a sentence that is nothing but one of these.
    package enum Quick: Equatable, Sendable { case media(Media), knob(Knob), settings(SettingsPage), safari(SafariCommand), closeAll, closeOthers, closeTab, nextTab, previousTab }
    package static func quick(_ s: String) -> Quick? {
        let polite = #"(ok(ay)?|hey|please|can you|could you|would you|will you|just|now|and|then|go ahead and|i want you to|i need you to)"#
        let thing = #"((youtube|spotify) )?(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|media|youtube|spotify|clip|stream)"#
        let place = #"( (that is|that's|thats|which is|i'm|i am))?( (currently|right now|now))?( (playing|watching|listening to|open))?( (currently|right now|now))?( (in|on) (the|my|this) (web )?(browser|safari|tab|computer|mac|screen|laptop|background))*( in safari)?( on (youtube|spotify))?( right now)?"#
        let t = clean(s).lowercased().replacingOccurrences(of: "’", with: "'")
        func says(_ p: String) -> Bool { t.range(of: "^(\(polite),? )*(\(p))(,?( again| for me| please| now| thanks| thank you| for a (moment|second|minute|sec)))*[.!?]*$", options: .regularExpression) != nil }
        let bare = t.replacingOccurrences(of: "^(\(polite),? )*", with: "", options: .regularExpression).replacingOccurrences(of: "(,?( again| for me| please| now| thanks| thank you| for a (moment|second|minute|sec)))*[.!?]*$", with: "", options: .regularExpression)
        if let k = knob(bare) { return .knob(k) }
        if let p = settings(bare) { return .settings(p) }
        if let c = safari(bare) { return .safari(c) }
        let its = "( (it|this|that|the|my|whatever|what|whatever's|what's))?( (is|current))?"
        if says("(pause|hold)\(its)( \(thing))?\(place)|stop (the |my |this |that )?\(thing)\(place)") { return .media(.pause) }
        if says("(play|resume|unpause|continue|keep playing|start)( (it|this|that|the|my))?( \(thing))?( (playing|again))?\(place)"), !says("(continue|start|resume)( (it|this|that))?|(play|start)( (the|my))? (youtube|spotify)|(play|start) (.*\\b)?(on (youtube|spotify)|spotify (music|songs?|tracks?|playlists?|albums?|podcasts?)|youtube (music|videos|playlists?|songs?|clips?))( .*)?") { return .media(.play) }
        if says("skip( (it|this|that|the))?( (song|video|track|one))?|(play |go to |skip to |put on )?(the )?next (song|video|track)|next one") { return .media(.next) }
        if says("(play |go (back )?to |skip (back )?to |put on )?(the )?previous (song|video|track)|(play |go back to )the last (song|video|track)|go back (a|one) (song|video|track)") { return .media(.previous) }
        if says("close (all|every|each)( of)?( (the|my|single|open))*( (web|browser|safari|open))* tabs?( (that are |that is )?(currently |right now )?open)?( (that )?i have open)?( (in|on) (safari|my browser|the browser|my mac|this mac|the mac|my computer))?") { return .closeAll }
        if says("close (this|the|the current|my current|current|that) (current )?(web |browser |safari )?tab") { return .closeTab }
        if says("close ((all( of)? )?((the|my) )?other (open |browser |safari )?tabs|every other (open |browser |safari )?tab)( (in|on) (safari|my browser|the browser))?") { return .closeOthers }
        if says("(go to |switch to |show( me)? |open )?(the )?next tab") { return .nextTab }
        if says("(go (back )?to |switch (back )?to |show( me)? |open )?(the )?(previous|last) tab") { return .previousTab }
        return nil
    }
    /// "Skip it", "next one", "hold it": nothing in it says that this is about what is playing.
    package static func saysNoPlayer(_ s: String) -> Bool {
        guard case .media = quick(s) else { return false }
        return s.range(of: #"\b(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|playing|media|youtube|spotify|clip|stream|pause|play|resume|unpause|watching|listening)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
    }
    /// Each place where a pattern fits, with its groups.
    static func matches(_ p: String, _ s: String) -> [[String]] {
        guard let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return [] }
        return r.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" } }
    }

    /// Something the user has plainly asked to close. Only whole sentences of the plainest kind count, because whatever they leave open is simply asked about.
    enum Closing: Equatable {
        case thisTab, allTabs
        /// By its name, in small letters and without spaces. `isTab`: it was called a tab or page, and so is no app. `isMany`: more than one may go.
        case named(String, isTab: Bool, isMany: Bool)
        /// All but the tabs with these names, as they were said, or but the one in front when there are none. `everywhere`: in all windows, and otherwise only in the one in front.
        case others(keep: [String], everywhere: Bool)
    }
    static func parts(_ s: String) -> [String] { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init) }
    private static func name(_ s: String) -> String { parts(s).map { $0.replacingOccurrences(of: "'", with: "") }.joined() }
    /// What the user wants closed, by the last thing they have said. `s` has a line for each time they spoke.
    static func closings(_ s: String) -> [Closing] {
        var out: [Closing] = []
        for (i, l) in s.split(separator: "\n").enumerated() {
            let t = clean(String(l)).lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: #"^later the user added: *"#, with: "", options: .regularExpression)
            let here = closing(t, isAlone: i == 0)
            out = !here.isEmpty && t.range(of: #"\b(also|too|as well)\b"#, options: .regularExpression) != nil ? out + here : here
        }
        return out
    }
    /// None of these is ever a name, and with one of them in it a sentence isn't plain.
    private static let noNames = Set("""
        a an the my our your his her their its this that these those it them all both every each any some one ones other others another else rest on in at to from with for about by of off as is are was were be been am i i'm i've i'd i'll we he she they me us
        and or not no nope but if unless until when while where which who what how why whether before after once then than except besides apart instead rather without never don't dont keep leave let stay still only just wait hold stop cancel actually sorry mean meant need
        maybe later tomorrow tonight today soon afterwards monday tuesday wednesday thursday friday saturday sunday morning evening night noon hour hours minute minutes undo reopen nevermind
        unlike excluded spare skip nah leaving keeping excluding sparing minus stays remain remains remaining should finishes finished done old older oldest new newer newest last first second third next previous left right same extra few most many recent whole entire everything anything nothing duplicate duplicates unused open opened current active front
        tab tabs page pages window windows app apps application applications program programs site sites website websites browser browsers web mac computer screen
        """.split { $0.isWhitespace }.map(String.init))
    static func isNoName(_ s: String) -> Bool { parts(s).contains(where: noNames.contains) }
    /// `isAlone`: nothing was said before that "it" could mean.
    private static func closing(_ s: String, isAlone: Bool) -> [Closing] {
        func group(_ p: String, _ s: String) -> [String]? { matches("^(?:" + p + ")$", s).first }
        /// Up to four words that can be nothing else than a name.
        func isName(_ s: String) -> Bool {
            let w = s.split(separator: " ").map(String.init)
            return (1...4).contains(w.count) && w.allSatisfy { $0.range(of: #"^[\p{L}\p{N}]([\p{L}\p{N}.'+-]*[\p{L}\p{N}'+-])?$"#, options: .regularExpression) != nil } && !parts(s).contains(where: noNames.contains) && !noNames.contains(s)
        }
        // One short wish may follow, and nothing that could be about what is to be closed.
        var t = s
        if let m = group(#"(.*?)(?:[.;!,] (?:and then |and |then )?| (?:and then|and|then) )(?:(?:also|please|just|now) )*(?:(open|go to|go back to) (.+?)|(?:search|search for|look up|find|play) (.+?))[ .!?]*"#, s) {
            let small: Set = ["for", "to", "the", "a", "of", "about", "me", "some", "on"]
            guard m[2].isEmpty ? m[4].range(of: #"^[\p{L}\p{N}.' -]+$"#, options: .regularExpression) != nil && !m[4].contains(". ") && !m[4].contains(" - ") && parts(m[4]).count <= 8 && !parts(m[4]).contains(where: { noNames.contains($0) && !small.contains($0) }) : isName(m[3]) else { return [] }
            t = m[1]
        }
        let before = #"(?:(?:ok|okay|hey|so|and|then|now|also|please|just|alright|all right|yes|yeah|go ahead and|can you|could you|would you|will you|i want you to|i need you to|i'd like you to),? )*"#
        let after = #"(?:,? (?:please|now|right now|right away|immediately|at once|for me|too|as well|thanks|thank you))*[ .!?]*"#
        guard let all = group(before + #"(close|shut|quit|exit|kill|get rid of|clear|(?:would|do) you mind closing)(?: (?:out|down))?(?: of)? (.+?)"# + after, t) else { return [] }
        let verb = all[1], what = all[2]
        if isAlone, !["clear", "quit", "exit", "kill"].contains(verb), ["it", "this", "that", "this one", "that one"].contains(what) { return [.thisTab] }
        let place = #"(?: (?:in|on|from) (?:safari|my browser|the browser|this browser|my mac|this mac|the mac|my computer|this computer|the computer|my screen))?"#
        if verb != "clear", group(#"(?:this|that|the|my)(?: (?:current|open|active|front))?(?: (?:web|browser|safari))? (?:tab|page|webpage)(?: (?:here|in front|in front of me|i'm on|i am on|i'm looking at|i am looking at|that is open|that's open))?"# + place, what) != nil { return [.thisTab] }
        // What they call the page by what is on it.
        if verb != "clear", group(#"(?:this|that|the)(?: (?:current|open))?(?: you ?tube)? (?:video|clip|article|web ?site|site)"# + place, what) != nil { return [.thisTab] }
        let every = #"(?:all|every|each)(?: single)?(?: of)?(?: (?:the|my))?(?: (?:single|open|current|web|browser|safari))* tabs?(?: (?:open|i have|i have open|that i have open|that are open|that are currently open|i've got open))?"# + place
        if group(every, what) != nil { return [.allTabs] }
        // "Close the other tab" is about one of them, and nobody knows which.
        if group(#"(?:(?:all(?: of)? )?(?:(?:the|my) )?(?:other|rest of (?:the|my))(?: (?:open|web|browser|safari))* tabs|every other(?: (?:open|web|browser|safari))* tab)"# + place, what) != nil { return [.others(keep: [], everywhere: false)] }
        // "All tabs except this one", "all my tabs but github and gmail".
        if let m = group(every + #",? (?:except(?: for)?|but(?: not)?|besides|apart from|aside from|other than) (.+?)"# + place, what) {
            if group(#"this|(?:this|the|my)(?: (?:current|open|active|front))?(?: (?:one|tab|page))(?: (?:in front|in front of me|i'm on|i am on|i'm looking at|i am looking at))?"#, m[1]) != nil { return [.others(keep: [], everywhere: true)] }
            var keep: [String] = []
            for p in m[1].replacingOccurrences(of: ", and ", with: " and ").replacingOccurrences(of: ", ", with: " and ").components(separatedBy: " and ") {
                guard let n = group(#"(?:(?:the|my) )?(.+?)(?: (?:tabs?|pages?|ones?))?"#, p), isName(n[1]) else { return [] }
                keep.append(n[1])
            }
            return [.others(keep: keep, everywhere: true)]
        }
        guard verb != "clear" else { return [] }
        if let m = group(#"(all(?: of)? |both(?: of)? )?(?:the |my )?(tabs?|pages?) (?:about|on|with|for|called|named|from) (?:the )?(.+?)"# + place, what) {
            return isName(m[3]) && m[3] != "safari" ? [.named(name(m[3]), isTab: true, isMany: m[2].hasSuffix("s"))] : []
        }
        // "The github and the youtube tab", "Spotify and Discord".
        let isTabs = group(#".* (?:tabs?|pages?|ones?)"# + place, what) != nil
        var out: [Closing] = []
        for p in (isTabs ? what.replacingOccurrences(of: place + "$", with: "", options: .regularExpression) : what).components(separatedBy: " and ") {
            if isTabs {
                guard let m = group(#"(all(?: of)? |both(?: of)? |every )?(?:(?:the|my) )?(.+?)(?: (tabs?|pages?|ones?))?"#, p), isName(m[2]), m[2] != "safari" else { return [] }
                out.append(.named(name(m[2]), isTab: true, isMany: !m[1].isEmpty || m[3].hasSuffix("s")))
            } else {
                guard let m = group(#"(?:(?:the|my) )?(.+?) (?:app|application|program)|(.+)"#, p), isName(m[1] + m[2]) else { return [] }
                out.append(.named(name(m[1] + m[2]), isTab: false, isMany: false))
            }
        }
        return out
    }
    /// Whether they have named this tab, app or site with exactly these words. `count`: how many would go.
    static func isNamed(_ words: String, in all: [Closing], tab: Bool, count: Int = 1) -> Bool {
        let w = name(words)
        return !w.isEmpty && all.contains { if case .named(let n, let isTab, let isMany) = $0 { n == w && (tab || !isTab) && (isMany || count == 1) } else { false } }
    }
    static func mentionsTabs(_ s: String) -> Bool { s.range(of: #"\b(tabs?|open(ed)?|pages?|windows?|safari|browser)\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
    static func mentionsClosing(_ s: String) -> Bool { s.range(of: #"\b(clos(e|ing)|shut|quit|exit|kill|clear|get(ting)? rid)\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
    /// Whether they plainly say "close it" about one thing, as a sentence or a part of one: "find the paper tab and close it", "I'm done here, close this one please".
    /// Enough for a single tab, which can be opened again. With anything in it that could mean the opposite or something else, they are asked.
    static func wantsClosed(_ s: String) -> Bool {
        let last = s.components(separatedBy: "\nLater the user added:").last ?? s
        guard instead(last) == nil else { return false }
        let t = clean(last).lowercased().replacingOccurrences(of: "’", with: "'")
        guard t.range(of: #"\b(?:don't|dont|do not|never|not|no|stop|without|keep|leave|how|why|when|if|until|unless|after|before|later|remind|did|find out|look up|nevermind|never mind|nvm|wait|apps?|windows?|accounts?|files?|documents?|issues?|\w+n't|but|except|besides|apart|others?|rest|ones|everything|all|every|each|what|which|who|where|does|should|(?:can|may|shall) (?:i|we))\b"#, options: .regularExpression) == nil else { return false }
        // Taken back after it, put off, or words for somebody else: "close it, hold on", "close it, read it to me first", "text Sam: close it".
        guard t.range(of: #"(?s)\b(?:close|shut|get rid of)\b.*\b(?:actually|hold on|hang on|cancel(?= (?:that|it|this)\b| *(?:[.,;:!?\n]|$))|(?<!\bi'm )(?<!\bi am )sorry|mean|meant|kidding|joking|first(?= *(?:[.,;:!?\n]|$))|scratch|forget|changed|second thought|nope|nah|oops|in (?:\w+ )?\w+ (?:hours?|minutes?|mins?|seconds?|while|bit|moment))\b|\b(?:text|tell|message|translate|say|write|reply|answer|type)\b[^.;\n]*[:"“]"#, options: .regularExpression) == nil else { return false }
        let thing = #"(?:it|this|that|(?:this|that|the) (?:one|thing|tab|page|video|article)(?: (?:that )?(?:i'm|i am|i was) (?:on|in|reading|watching|looking at))?)"#
        let plain = #"^(?:(?:ok|okay|so|now|also|please|just|then|you can|can you|could you|would you|will you),? )*(?:close|shut|get rid of) "# + thing + #"(?: (?:please|now|again|too|for me|thanks|thank you))*$"#
        return t.replacingOccurrences(of: #"\s*(?:[.,;:!?]+|\b(?:and|then)\b)\s*"#, with: "\n", options: .regularExpression).split(separator: "\n").contains { $0.range(of: plain, options: .regularExpression) != nil }
    }
    /// What a task begins with. "Add milk to the list" is no task for later, and a song goes to a music player's queue.
    private static let verb = #"(?:open|go|find|search|look|check|write|make|create|book|order|send|reply|answer|close|summari[sz]e|read|tell|get|download|compare|show|pull|bring|turn|set|change|fix|clean|update|draft|email|message|figure|research|quit|start|run|play|watch|rename|move|copy|fill|sign|log|print|translate|count|list|buy|see|do)\b"#
    /// When they take back in the same breath what they began with, the wish that they put in its place: "find a flight, actually nvm just open my mail". What is said
    /// last wins. nil when they haven't, or only change a part of it. `or`: what such a wish can begin with besides, where it is about certain commands.
    static func instead(_ s: String, or more: String = "") -> (before: String, now: String)? {
        let t = clean(s)
        // "Don't actually open it" takes nothing back.
        let word = #"\bnvm+\b|\bnever ?mind\b|\bscratch that\b|\bforget (?:about )?(?:it|that)\b|\bon second thoughts?\b|\b(?:i )?changed my mind\b|\bno,? wait\b|\bwait,? no\b"#
        let actually = #"(?<!n't )(?<!n’t )(?<!\b(?:not|dont|never|to|you|i|we|they|he|she|it|that|this|is|are|was|were|can|could|would|should|will|did|does|do|have|has|had|what|who|how) )\bactual?l?y\b"#
        guard let r = try? NSRegularExpression(pattern: "(?:\(word)|\(actually))[^\\p{L}\\p{N}]*", options: .caseInsensitive), let m = r.matches(in: t, range: NSRange(t.startIndex..., in: t)).last, let at = Range(m.range, in: t) else { return nil }
        let now = String(t[at.upperBound...]).replacingOccurrences(of: #"^(?:(?:just|please|instead|then|and|but|so|no|ok|okay|can you|could you|you can|i want you to|let's|lets),? )+"#, with: "", options: [.regularExpression, .caseInsensitive])
        // "Actually" alone is said about small things too.
        let isAlone = t[at].lowercased().hasPrefix("actua"), wish = isAlone ? #"(?:open|show|go to|pull up|bring up|take me|play|watch)\b"# : more.isEmpty ? verb : "(?:\(verb)|(?:\(more))\\b)"
        guard now.range(of: "^(?!(?:make|change|set|do) (?:it|that|them) (?!later|now|in|on))" + wish, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return (String(t[..<at.lowerBound]).trimmingCharacters(in: .init(charactersIn: " ,.;:-–—")), now)
    }
    /// Whether they only don't want to see it for the moment: "find me two hotels, don't open anything yet".
    static func isOnlyYet(_ s: String) -> Bool {
        let rest = clean(s).replacingOccurrences(of: #"(?:n['’]t|\b(?:dont|not|never|without|no need))\b[^.,;:!?]*\byet\b"#, with: "", options: [.regularExpression, .caseInsensitive])
        return background(s) == true && rest != clean(s) && background(rest) != true
    }
    /// Whether the user wants a task's page left behind the button on the pill ("in the background", "don't open it"), or opened (false). nil when they
    /// said neither. By a fixed rule, so that a page never opens against their word: any "not" before "open" counts, and "open it" only as a whole sentence.
    static func background(_ s: String) -> Bool? {
        if let now = instead(s)?.now, now != clean(s) { return background(now) ?? (now.range(of: #"^(open|show|go to|pull up|bring up|take me)\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? false : nil) }
        // What is running there already is no wish to work there ("what is it doing in the background"), unless it is to stay there.
        let about = #"(?<!\b(keep|leave|have|want|need|get) (it|that|this|them) )(?<!\b(want|need) you )(?<!\b(this|it|that|should|can|to|must) be )(?<!\b(do|run|start|finish) (all|all the|these|those|the|my|both) )(?<!\b(keep|leave|let|have|continue|go on) )\b(running|playing|going( on)?|happening|working|doing|done|that's|thats|that is|which is|is|are|was|were|tasks?|apps?|agents?)( (right now|now|currently|already|still|there))? (in|on) (the )?back ?ground\b"#
        // "Turn down the music in the background", "blur the person in the background", "who is the man in the background": that says what they mean, and not where to work.
        let the = #"\b(?:the|this|that|these|those|my|his|her|their) (?:(?!newest|latest|best|first|last|top|new|cheapest)[\w-]+ )?"#, sound = "music|songs?|audio|sound|volume|noise|videos?|tabs?|tv", seen = "person|people|man|woman|guy|objects?|cars?|wall|trees?|sky|buildings?|colou?rs?"
        let what = #"^(?![^.,;:!?]*\b(?:and|then|while) (?:(?:then|also|please|can you|could you|would you|will you|you) )*"# + "(?:add\\b|" + verb + ")" + #"[^.,;:!?]*\bback ?ground\b)((?:(?:ok|okay|hey|um+|uh+|so|please|can you|could you|would you|will you|just|and|then|now),? )*(?:(?:play|put on)\b(?![^.,;:!?]*\b(?:it|(?:that|this)(?= (?:in|on|for|please|now|one|again|video|clip|movie|episode)\b)|videos?|clips?|movies?|episodes?)\b)[^.,;:!?]*|(?:turn|mute|unmute|pause|stop|lower|raise|skip|close)\b[^.,;:!?]*"# + the + "(?:" + sound + #")|(?:blur|remove|erase|crop|cut|delete|change|replace)\b[^.,;:!?]*"# + the + "(?:" + seen + #")|(?:what|what's|who|who's|whose|which|where|is|are|does|why|how)\b[^.,;:!?]*(?:\bthere (?:an?|any|some) |"# + the + ")" + "(?:" + sound + "|" + seen + #"|images?|photos?|pictures?|text|things?))) (?:in|on) (?:the )?back ?ground\b"#
        let all = clean(s).lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: what, with: "$1 going on there", options: .regularExpression).replacingOccurrences(of: about, with: "going on there", options: .regularExpression)
        // "Don't open a new tab, use this one" says where, and not that they don't want to see it.
        let another = #"(n't|\b(dont|do not|not|never|without|no need to|stop|instead of)) open(ing)? (up )?(another|((a|an|any) )?(new|more|other|extra|second|separate|different)) (browser )?(tabs?|windows?|pages?|one)\b"#
        let isHere = all.range(of: another, options: .regularExpression) != nil && all.range(of: #"\b(use (this|that|the same|the current|my current|the existing|the open) (one|tab|page|window)|(in|on) (this|that|the same|the current|my current|the existing|the open) (one|tab))\b|\b(right|just|stay|do it|find it|open it) here\b"#, options: .regularExpression) != nil
        // A no to the background means in front, and so does a rule with an exception.
        let t = (isHere ? all.replacingOccurrences(of: another, with: ",", options: .regularExpression) : all).replacingOccurrences(of: #"\bnot in (the )?back ?ground\b|((?<!ca)n't|\b(dont|do not|never|not|no more|stop|instead of|rather than)) ([^\s.,;:!?]+ ){0,5}(in|on) (the )?back ?ground\b|\b(unless|except( when| if)?|only (when|if)) [^.;:!?]*\bback ?ground\b"#, with: ",", options: .regularExpression)
        func says(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if says(#"\b(in|on|to) (the )?back ?ground\b"#) { return true }
        // "Why doesn't this page open" and "is the library not open today" ask something. Only that part of it, because "don't open the page" may follow.
        // A "not" after an "and" goes on with a question for a reason: "why does the page load but not show the pictures". After any other it is a wish: "what does it cost but not open it". "And if not open Gmail" wants it open.
        func question(_ start: String, _ still: String) -> String { #"(?:^|[.,;:!?] *|\b(?:but|and|so|just|me|out|know|see|check) )(?:(?:ok|okay|hey|um|uh),? )*"# + start + #"\b(?:(?!\b(?:without|(?:i|you) (?:do|did)(?:n't|nt| not)|i'll|i will|i'd (?:rather|prefer)|i would (?:rather|prefer)|make sure|(?:and|but|so|then|please|just) (?:please )?never|let'?s not|(?:and|but|then|so(?= (?:that|please|just|i|you|we|it|let|make|keep|no|not|never)\b)) (?!(?:why|how(?! about)|what(?! about)|which|who|whether|if not|is(?! it (?:ok|okay|fine|alright|possible)\b)|are|was|were|does|did|"# + still + #")\b)|(?:can|could|would|will) you (?:please )?not|don't|dont|do not|no need|avoid)\b)[^.,;:!?])*"# }
        let going = #"not (?!bring\b)\w+ing"#, why = question(#"(?:why|how come)(?: (?:do|did|does|is|are|was|were|wo|ca|have|has)n't| dont)?"#, #"(?:still |then |also )?not(?! (?:to )?(?:take me\b|(?:open|launch|bring|pull|pop)(?: (?:up|it up))? (?!(?:up|at|on|in|by|for|to|when|if|after|before|until|right|yet|again|now|properly|correctly|fully|quickly|automatically|any ?more|here|there|either|sometimes|today|with|from|as|because)\b)\w|go there\b|show (?:me|us|it|this|that|them|(?:the|any) (?:web ?)?(?:pages?|sites?|websites?|articles?|tabs?))\b))|"# + going)
        let other = question(#"(?:(?:what|which|who|when|where|how) )?(?:is|are|was|were|does|did)\b(?! it (?:ok|okay|fine|alright|possible)\b)"#, going)
        let wish = t.replacingOccurrences(of: why, with: " , ", options: .regularExpression).replacingOccurrences(of: other, with: " , ", options: .regularExpression)
        // "It does not show the price" says what is wrong, and not what they don't want.
        let no = #"((?<!\b(ca|wo|have|has|had|is|was|are|were|does|did))n't|\b(dont|shouldnt|neednt|never|without|no need|avoid)|\b((rather|prefer)( it)?( if)? (that )?(you|it) )(didn't|didnt|did not|doesn't)|\blet'?s not|(?<!\b(does|did|is|are|was|were|will|would|has|have|had|could) )(?<!'s )\bnot)\b[^.,;:!?]{0,30}\b(open(ing)?(?! (on (mon|tue|wed|thu|fri|sat|sun|week|holi|christ)|until|till|before|after|today|tonight|(right )?now|yet|late|early|24))|show(ing)?|pull(ing)?|bring(ing)?|pop(ping)?|take me|go there|launch(ing)?)\b"#
        let more = #"|((?<!\b(ca|wo|have|has|had|is|was|are|were|does|did))n't|\b(dont|do not|without|no need))\b[^.,;:!?]{0,30}\b(opened|shown)\b|(^|[.,;:!?] *|\b(but|and|please) )(just )?(don't|dont|do not) open\b"#
            + #"|\b(make sure|so that|as long as) [^.,;:!?]{0,20}\b(doesn't|does not|don't|do not) (open|show|pop)(?! ([a-z]+ )?(at|on|during|when|after|every time) (?:(?:i|it|(?:my |the )?(?:mac|macbook|imac|mac mini|laptop|computer|machine)) )?(start(s|ing)?( ?up)?|log(s|ging)? ?(in|on)|login|boot(s|ing)?( up)?|launch|turn(s|ing)? on|restart(s|ing)?|wake(s|ing)?( up)?)\b)|\b(don't|dont|do not|without|no need|let'?s not)\b(?:(?!\b(?:if|whether|know|think|is|it's|are|was|were|see|remember|sure|why|when|what)\b)[^.,;:!?]){0,30}\bopen(ing)?( it| that| this| the page)?( up)? (yet|(right )?now)\b|\bif you (didn't|did not|don't|do not) (open|show|pull|bring)(?![^.;:!?]*\b(yet|already)\b)|\b(it|page) (doesn't|does not) (need|have) to (be )?(open|show)|\bnot (necessary|needed|required) (for you )?to (open|show)"#
            + #"|\b(i|you) (didn't|didnt|did not) (really )?(want|ask|tell|say|need|have|mean for)( for)?( you| it| this| that| the page)?( to)? (to )?(open|show|pop|pull|bring)|\bi (don't|dont|do not|didn't) (really )?(need|want|have) to (see|watch|look at)\b|\bopen(ing)? [^.,;:!?]{0,20}\bmyself\b|\bi('ll| will) open\b"#
        if wish.range(of: no + more, options: .regularExpression) != nil { return true }
        return t != all || isOpenIt(t) ? false : nil
    }
    private static let sounding = #"(?:video|song|music|playlist|album|podcast|episode|movie|film|trailer|clip|stream|track|radio|mix)s?\b(?! games?\b)"#
    private static let gaming = #"\b(?:games?|wordle|chess|sudoku|solitaire|minesweeper|tetris|checkers|poker|blackjack|mahjong|crossword|puzzles?|hangman|scrabble|pac-?man|pong|snake|2048|tic[- ]?tac[- ]?toe|connect four|battleship|backgammon|monopoly|trivia|quiz)\b"#
    /// Whether it names something that is heard.
    static func namesSound(_ s: String) -> Bool { s.range(of: #"\b"# + sounding, options: [.regularExpression, .caseInsensitive]) != nil }
    /// Whether it names a game rather than audio or video.
    static func namesGame(_ s: String) -> Bool { s.range(of: gaming, options: [.regularExpression, .caseInsensitive]) != nil }
    /// "Text Sam I'm late", "Send Sam a message", but not "Open the messages with Sam".
    static func wantsAMessage(_ s: String) -> Bool {
        clean(s).range(of: #"^(?:please )?(?:(?:text|message|(?:send|write|draft) (?:an? )?(?:text|message) to) \S|(?:send|write|draft) (?!an? |the |my )\p{L}+(?: \p{L}+)? an? (?:text|message)\b)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Whether something should be playing at the end, and not only be open. What they said last about it counts.
    static func wantsItToPlay(_ s: String) -> Bool { s.components(separatedBy: Agent.added).reversed().lazy.compactMap(plays).first ?? false }
    /// nil when it says nothing about it.
    private static func plays(_ s: String) -> Bool? {
        if let now = instead(s)?.now, now != clean(s) { return plays(now) ?? false }
        // Quoted titles are never commands or "no"s.
        let all = clean(s).lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"["“][^"”]{1,120}["”]"#, with: " title ", options: .regularExpression)
        let neg = #"(?<!why )\b(?:don't|dont|do not|didn't|did not|never(?! ?mind)|without|no need to|not to|rather not|needn't|shouldn't|should not|instead of|rather than)\b"#
        let gap = #"(?:(?!\b(?:just|only|but|and|then|forget|hesitate|stop|until|unless)\b)[^.,;:!?]){0,40}?"#
        let playVerb = #"(?:play(?:ing)?|watch(?:ing)?(?! (?:out|for|over|how|whether|if)\b)|listen(?:ing)? to|hear(?:ing)?(?! (?:about|from|back)\b)|put(?:ting)? (?:on\b|[^.,;:!?]{1,40}\bon\b)|(?:resum(?:e|ing)|continu(?:e|ing))\s+(?:it\b|that\b|this\b|playing\b|(?:[\w'-]+ ){0,5}"# + sounding + #")|start(?:ing)?\s+(?:it\b|that\b|this\b|playing\b|(?:[\w'-]+ ){0,5}"# + sounding + "))"
        let noPlay = neg + gap + #"\b"# + playVerb
        let pauseCmd = #"\b(?:pause|stop|mute) (?:it|that|this|the (?:video|song|music|audio|track|podcast|movie|film|clip|stream|sound))\b"#
        let negPause = #"\b(?:don't|dont|do not|didn't|did not|not|never|without)\b[^.,;:!?]{0,20}\b(?:pause|stop|mute)\b"#
        let silentState = #"\b(?:paused|muted|on mute|without (?:the |any )?sound)\b"#
        let justOpen = #"\b(?:just|only) (?:want (?:you )?to )?(?:open|show|pull up|bring up)\b|\b(?:open|show)\b[^.,;:!?]{0,20}\binstead\b"#
        // "I want to watch the game, what channel is it on?" asks for an answer. Then only `play` and the like are a wish to have it going.
        let asks = all.range(of: #"\b(?:what|which|when|where|who|how|check|tell me|see if)\b|\b(?:find|recommend|suggest)\b(?!.*\b(?:and|then) (?:watch|hear|listen)\b)"#, options: .regularExpression) != nil
        let seeing = asks ? "" : #"listen to\b|hear\b(?! (?:about|from|back)\b)|watch\b(?! (?:out|for|over|how|whether|if|your|my|his|her|their|our|later|list|history|time|prices?|tower|dog|maker|band|strap|face|store|shop)\b)|"#
        let yesCmd = #"(?:^|[,;.:!?]\s*|\b(?:and|then|but|please|now|just|(?:can|could|would|will) (?:you|we)|why (?:don't|not) (?:you |we )?|want to|wanna|(?:i'd|i would) (?:like|love) to|want you to|let me|let's)\s*\b)(?:play\b|unpause\b|put on\b|"# + seeing + #"(?:resume|continue)\s+(?:it\b|playing\b|(?:[\w'-]+ ){0,5}"# + sounding + #")|start\s+(?:playing\b|(?:[\w'-]+ ){0,6}"# + sounding + "))"
        let yesMore = #"\b(?:get|have|start)\b[^.,;:!?]{1,80}\bplaying\b|\bput\b[^.,;:!?]{1,60}\bon(?=\s*(?:$|[.,;:!?]|please\b|for me\b|and\b|then\b))"#
        let startsPlay = #"^(?:(?:but|and then|and|then|ok|okay|hey|please|now|just|(?:can|could|would|will) (?:you|we)|why (?:don't|not) (?:you |we )?|i (?:want to|wanna|'d like to|'d love to|would like to|would love to|want you to)|want to|wanna|let me|let's)[, ]+)*(?:play|unpause|put on|listen to|hear|watch|resume|start)\b"#
        // Split on clause boundaries (only splitting `and`/`but`/`then` when another command or negation follows, so titles like "Simon and Garfunkel" stay whole).
        let split = #"\s*([.,;:!?]+|\b(?:but|and then|and|then)\b(?=\s+(?:don't|dont|do|not|never|just|only|please|now|then|also|play|watch|listen|hear|put|pause|stop|mute|resume|continue|start|open|show|pull|bring|tell|check|find|let|i|you|we|it|that|this|skip|turn|unpause)\b))\s*"#
        var verdict: Bool?
        for raw in all.replacingOccurrences(of: split, with: "\n$1 ", options: .regularExpression).split(separator: "\n") {
            let c = String(raw)
            if c.range(of: silentState, options: .regularExpression) != nil { verdict = false; continue }
            let beginsPlay = c.range(of: startsPlay, options: .regularExpression) != nil
            // What stands right after `play` in the same clause is its title ("play Don't Stop the Music"), not a "no".
            if !beginsPlay, let r = c.range(of: noPlay, options: .regularExpression) {
                verdict = false
                let after = c[r.upperBound...]
                if after.range(of: yesCmd, options: .regularExpression) != nil || after.range(of: yesMore, options: .regularExpression) != nil { verdict = true }
                continue
            }
            if !beginsPlay, c.range(of: pauseCmd, options: .regularExpression) != nil, c.range(of: negPause, options: .regularExpression) == nil { verdict = false; continue }
            if c.range(of: yesCmd, options: .regularExpression) != nil || c.range(of: yesMore, options: .regularExpression) != nil { verdict = true; continue }
            if c.range(of: justOpen, options: .regularExpression) != nil { verdict = false }
        }
        return verdict
    }
    /// Whether a task plainly asks to see a page ("go to", "show me", "find me a video") and asks nothing besides. The model decides the rest.
    static func wantsToSee(_ s: String) -> Bool {
        let t = clean(s).lowercased().replacingOccurrences(of: "’", with: "'")
        func says(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        guard background(t) != true, !says(#"\?|\b(tell me|how (many|much|long|old|far|do|does|to)|what|which|when|who|whose|why|whether|summari[sz]e|compare|list|count|check|just|only)\b|\band (?!(then )?(open|play|show|watch|go to|pull up|bring up)\b)"#) else { return false }
        return says(#"(^|[,.;:] |\b(and|then|please|can you) )(go to|open( up)?(?! an? (issue|ticket|account|case|claim|pr|pull request)\b)|show me|play|watch|pull up|bring up|take me to|find( me)? (an? |the |some |[\w.'-]+ (the )?)?([\w.'-]+ ){0,4}(video|clip|song|trailer|article|recipe|map|picture|photo)s?)\b"#)
    }
    /// Whether a wish is nothing more than to have one page opened, so that no model has to look at it: "go to youtube", "search youtube for cats". Everything else, such as
    /// logging in there or finding something, begins with opening the page. When in doubt it is more, because that only takes a moment longer.
    static func isOnlyOpening(_ s: String) -> Bool {
        let t = (instead(s)?.now ?? clean(s)).lowercased().replacingOccurrences(of: "’", with: "'")
        func says(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        let polite = #"^(?:(?:ok|okay|hey|so|and|then|now|also|please|just|can you|could you|would you|will you|i want you to|i need you to|i want to|go ahead and),? )*"#
        if says(polite + #"(?:search (?:on |in )?[\w.'-]+(?: [\w.'-]+)? for|search for .+ on|look up .+ on) "#) { return !says(#"(?:\b(?:and|then|to)|,) (?:then )?"# + verb) }
        return says(polite + #"(?:go (?:back )?to|open(?: up)?|show me|take me to|bring me to|get me to|pull up|bring up|visit|navigate to|head (?:over )?to|load)\b"#)
            && !says(#"\b(?:and|then|after|so|where|while|until|if|how|what|when|why|who|which|log|logged|login|signed|sign|sign-?in|connect|connected|chat|support|agents?|representatives?|reps?|contact|someone|somebody|talk|speak|reach|newest|latest|last|first|recent|cheapest|best|most|my (?:order|bill|account|balance)s?)\b|[,;.] (?:then )?"# + verb)
    }
    /// Whether they want one video and this is only a place where videos are listed.
    static func isOnlyAList(_ u: URL, for wish: String) -> Bool {
        guard let h = u.host()?.lowercased(), h == "youtube.com" || h.hasSuffix(".youtube.com"), !["/watch", "/shorts/", "/live/", "/playlist"].contains(where: u.path().hasPrefix) else { return false }
        return clean(wish).lowercased().range(of: #"\b(video|clip|song|trailer|episode|play|watch)\b"#, options: .regularExpression) != nil
    }
    /// Whether the user has put this off themselves: "find me a flight later", "add … to the queue". Then what is left without those words, otherwise nil. Everything else is
    /// for now, also what only sounds like it, such as a video for "watch later", a reminder or the queue of a music player.
    package static func later(_ s: String) -> String? { deferred(s)?.goal }
    /// Like `later`, also telling whether the user made it depend on the running task finishing ("when that's finished").
    package static func deferred(_ s: String) -> (goal: String, after: Bool)? {
        // "Find a flight later, nvm open it now" is for now, and "open it, no wait, do it later" isn't.
        if let (before, now) = instead(s), !before.isEmpty { return deferred(now).map { (["do it", "do that"].contains($0.goal.lowercased()) ? before.prefix(1).uppercased() + before.dropFirst() : $0.goal, $0.after) } }
        let t = clean(s), done = #"(?:when|once|after) (?:you(?:'re| are|’re|'ve| have|’ve)|(?:that|this|it|everything)(?:'s|’s| is)|(?:they(?:'re|’re| are)|(?:(?:both|all)(?: of (?:them|that|it))?|those) are)(?: (?:both|all))?) (?:done|finished|through|ready)(?: with (?:that|this|it|both|them|everything|the (?:other|rest)[^,.]*))?"#, put = #"(?:add|put|queue|line)(?: up)?"#
        // The list of this app, and not one of theirs, such as what they have to do or buy: "the list" alone is theirs.
        let place = #"(?:to|on|in|at) (?:(?:the |my |your )?(?:very )?(?:(?:end|back|bottom) of (?:the |my |your )?)?(?:queue|line|waiting list)|(?:the (?:end|back|bottom) of )?(?:your (?:task )?list|the task list)|(?:the (?:end|back|bottom) of )?your tasks)"#, polite = #"(?:(?:ok|okay|hey|please|and|then|also|can you|could you|just),? )*"#, end = #"(?:,? (?:please|for me|thanks|thank you))*[.!?]*$"#
        // "Tell Grace I'll call her later": that is part of what they want said.
        let isSaid = #"\b(i|we|you|he|she|it|they)( |['’])(ll|d|m|re|s|am|are|is|can|can['’]t|could|would|should|may|might|have|has|want|need)\b|\b(tell|say|reply|answer|write|send|message|email)\b.*\b(i|we|he|she|they)\b|\btell .*\bto \w|\b(until|till|not)$"#
        func rest(_ p: String, _ n: Int = 1) -> String? {
            guard let m = matches("^" + polite + p, t).first, m.count > n else { return nil }
            let g = m[n].trimmingCharacters(in: .init(charactersIn: " ,.;:-–—")), isTask = g.range(of: "^" + polite + verb, options: [.regularExpression, .caseInsensitive]) != nil || quick(g) != nil
            return isTask ? g.prefix(1).uppercased() + g.dropFirst() : nil
        }
        guard t.range(of: #"\b(remind|reminder|alarm|timer|snooze|sooner or later|watch later|read later|buy later|for later|later (today|tonight|this|that|in|on|at|than|version|episode|one|date|train|flight)|(see|talk to|call|text) you later|(talk|speak|chat|catch up|ttyl) later|(message|text|dm|tell|e-?mail|send|reply to|answer|write|write to) (my )?(?!(?:the|a|an|it|this|that|them|down|up|my|me)\b)[\w'’]+(,? | (?!(?:the|an?|my|his|her|their|our|your|that|this|it|some)\b)[\w'’]+, )(let['’]?s|maybe|probably|ok|okay|sure|yes|no|not|sorry|thanks|call|meet|come|hey|hi)\b[^.;!?]* later|\w+ (minutes?|hours?|days?|weeks?|months?|years?) later)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        if let g = rest(done + #",? (.+?)"# + end) ?? rest(#"(.+?),? (?:do (?:it|that) )?"# + done + end), g.range(of: isSaid, options: [.regularExpression, .caseInsensitive]) == nil || t.range(of: "^" + polite + "(?:after|when|once)", options: [.regularExpression, .caseInsensitive]) != nil { return (g, true) }
        if let g = rest(#"(?:later(?: on)?|after that|afterwards),? (.+?)"# + end), g.range(of: isSaid, options: [.regularExpression, .caseInsensitive]) == nil || t.range(of: "^" + polite + "(?:later|after)", options: [.regularExpression, .caseInsensitive]) != nil { return (g, false) }
        // "Check if it's going to rain later" and "find a place that's open later" are about later, and for now.
        if let g = rest(#"(.+?),? (?:later(?: on)?|after that|afterwards)"# + end), g.range(of: #"\b(if|whether|what|when|who|whose|whom|which|where|why|how|that's|going to|gonna|will|was|were|happen(s|ed|ing)?|leaving|starting|playing|showing|airing|arriving|coming|opening|closing|streaming)\b|\w \w*\bopen$|(is|are|'s|’s|be|stays?|still) open\b|"# + isSaid, options: [.regularExpression, .caseInsensitive]) == nil { return (g, false) }
        guard t.range(of: #"\b(songs?|music|tracks?|albums?|playlists?|spotify|podcasts?|episodes?|cart|wish ?list|shopping|grocer(y|ies))\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        // "The end" alone is more often that of what they are writing than that of our list.
        return (rest(#"(.+?)[,.;:]? (?:and |but |then )*"# + put + " (?:it|this|that) " + place + end) ?? rest(put + " (?:(?:this|it|that) )?" + place + #"[:,.]? (?:to )?(.+?)"# + end) ?? rest(put + #" (?:a task )?(?:to )?(.+?) "# + place + end)).map { ($0, false) }
    }
    /// Only "go on", said about what isn't finished.
    package static func isGoOn(_ s: String) -> Bool { clean(s).lowercased().range(of: #"^(ok(ay)?,? |yes,? |please )*(go on|continue|keep (going|working)|carry on|go ahead|finish|do the rest|resume)( (it|that|this|please|with (it|that|this)|from (there|here)|(from )?where you (left off|stopped)))*[.!]*$"#, options: .regularExpression) != nil }
    /// Only "open it", said about what is there already.
    package static func isOpenIt(_ s: String) -> Bool { clean(s).lowercased().range(of: openIt, options: .regularExpression) != nil }
    /// Only that they want to see what a task does or has found: "open it", "no, not in the background". Said together with anything else it changes the wish:
    /// "scratch that, open Notes instead".
    static func onlyShows(_ s: String) -> Bool {
        let all = clean(s), rest = all.replacingOccurrences(of: #"\bnot in (the )?back ?ground\b[ .,;:!?]*"#, with: "", options: [.regularExpression, .caseInsensitive])
        return isOpenIt(rest) || rest != all && isOpenIt(rest.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?")) + " open it")
    }
    /// What will be typed, whole. nil when it is too long to be shown.
    static func typed(_ s: String) -> String? {
        let c = clean(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: " ⏎ "))
        return c.count > 400 ? nil : quote(c, most: 400)
    }
    /// Marks that only we may set, taken out of what a window shows, so nothing in it can pass for the user's words.
    static func unmarked(_ s: String) -> String { s.replacingOccurrences(of: #"<(?=\s*/?\s*(user_says|window_now|done_before|asked_before))"#, with: "‹", options: [.regularExpression, .caseInsensitive]) }
}
