import Foundation

/// A name that may have been misheard: "Carmen", from somebody who has just had two tasks about Garmin. Then it asks "Garmin?" before the task goes out.
/// It goes only by what the user themselves said or typed for earlier tasks, never by words from a page or an answer.
public struct SoundsAlike: Codable, Equatable, Sendable {
    /// The word in the new request, and the name it could be.
    public let heard: String, name: String
    public init(heard: String, name: String) { (self.heard, self.name) = (heard, name) }

    /// `recent`: their last requests, newest first. `isWord`: whether it is in the dictionary as an ordinary word, in small letters. It is only asked about words that sound alike.
    public static func doubt(_ request: String, recent: [String], isWord: (String) -> Bool = isInDictionary) -> SoundsAlike? {
        let new = words(request), old = recent.map(words), all = old.flatMap(\.self).map { $0.text.lowercased() }
        func often(_ w: String) -> Int { all.count { $0 == w.lowercased() } }
        for h in new where h.text.count > 4 && !fixed.contains(h.text.lowercased()) && decides(h.text, request) {
            let sound = Self.sound(h.text)
            for r in old {
                for k in r where k.text.count > 4 && !fixed.contains(k.text.lowercased()) && !new.contains(where: { $0.text.lowercased() == k.text.lowercased() }) {
                    guard let (was, instead) = differs(sound, Self.sound(k.text)) else { continue }
                    // They have used this one as well, and just as much: an earlier mistake of the ears must not count for more than what they typed.
                    guard often(k.text) > often(h.text) else { continue }
                    // An ordinary word in the middle of a sentence is just that. The ears write names with a capital.
                    guard h.capital || !isWord(h.text.lowercased()) else { continue }
                    let shouted = r.count > 2 && r.count { $0.text.first!.isUppercase } * 2 > r.count
                    guard k.capital && !k.first && !shouted || !isWord(k.text.lowercased()) && !(k.text.first!.isLowercase && neighbours(was, instead)) else { continue }
                    return SoundsAlike(heard: h.text, name: k.text.first!.isLowercase ? k.text.prefix(1).uppercased() + k.text.dropFirst() : k.text)
                }
            }
        }
        return nil
    }

    /// Whether it depends on this word where the task goes: which page, app, person or thing. What is only to be written down is on their screen to see and to put right,
    /// so nothing waits for it: "add Carmen to my list", "write a note that Carmen is late".
    static func decides(_ word: String, _ request: String) -> Bool {
        let t = request.replacingOccurrences(of: "\u{2019}", with: "'"), w = NSRegularExpression.escapedPattern(for: word)
        if t.range(of: #"\bsearch\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let before = #"^(ok(ay)?|please|can you|could you|would you|will you|and|then|also|just|now|i want you to|i need you to|(open|go to) [^,.;]{1,30} and|,| )*"#
        let written = [
            // To a list or a note of theirs, and what they want to be reminded of.
            before + #"(add|put|note|jot|write|type|enter|save)\b(?! (to|a (message|mail|text|letter) to)\b).*\b\#(w)\b.*\b(to|on|onto|in|into) (my|the|this|a|our)\b[^.;!?]*\b(lists?|notes?|reminders?|to-?dos?|calendar|document|doc|file|page|sheet)\b"#,
            before + #"(remind me|note down|jot down|write down|(type|write)\b(?! (to|a (message|mail|text|letter) to)\b))\b.*\b\#(w)\b"#,
            // The words of a message or a note, and not whom it goes to.
            before + #"(send|leave|make|create|add|message|text|mail|email|note|post|reply|comment|tell|write|type)\b.*(\b(that|saying|says|say)\b|:|["“]).*\b\#(w)\b"#,
        ]
        return !written.contains { t.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
    /// Whether a name they have confirmed earlier in the conversation is what they mean in this request too. It has to be about the same thing: "the Garmin strap" and then "the Carmen strap in blue".
    /// Otherwise the word may well be right as it is this time.
    public func fits(_ request: String, _ earlier: [String]) -> Bool {
        func rest(_ s: String) -> Set<String> { Set(Self.words(s).map { $0.text.lowercased() }.filter { $0.count > 3 && !Self.common.contains($0) && $0 != heard.lowercased() && $0 != name.lowercased() }) }
        let new = rest(request)
        return earlier.contains { e in Self.words(e).contains { $0.text.lowercased() == name.lowercased() } && !rest(e).isDisjoint(with: new) }
    }
    /// They are in requests about anything.
    private static let common: Set<String> = ["open", "look", "find", "show", "search", "check", "tell", "give", "take", "make", "play", "website", "site", "page", "store", "shop", "prices", "price", "cost", "costs", "this", "that", "these", "those", "what", "when", "where", "which", "with", "from", "about", "their", "there", "them", "they", "then", "have", "want", "need", "would", "could", "should", "please", "latest", "newest", "next", "last", "again", "back", "into", "background", "browser", "safari", "best", "cheapest", "much", "many", "does", "will", "some", "more", "also", "just", "first"]

    public enum Answer: Equatable, Sendable {
        /// `more`: what they added.
        case yes(more: String), no
        /// Only the word as it was heard before. That can be either of the two.
        case unclear
        /// They don't want it at all any more.
        case drop
        /// Something else. `not`: it wasn't that either, so the request can't go out as it is.
        case other(not: Bool)
    }
    /// What they said to "Garmin?".
    public func answer(_ text: String) -> Answer {
        let said = text.split(whereSeparator: \.isWhitespace).map { ($0, SpokenText.words(String($0)).joined()) }.filter { !$0.1.isEmpty }, w = said.map(\.1), me = heard.lowercased(), it = name.lowercased()
        guard !w.isEmpty else { return .other(not: false) }
        if ["never mind", "nevermind", "forget it", "cancel", "cancel that", "cancel it", "stop", "leave it", "drop it", "no never mind", "no forget it"].contains(w.joined(separator: " ")) { return .drop }
        let nots: Set<String> = ["no", "nope", "not", "nah", "wrong"]
        if !nots.isDisjoint(with: w) {
            // "No, Carmen" and "No, I said Carmen". The name itself in it, or another one, is for the models.
            return w.allSatisfy { nots.contains($0) || $0 == me || Self.small.contains($0) } ? .no : .other(not: true)
        }
        if w.allSatisfy({ $0 == me || Self.small.contains($0) }), w.contains(me), Self.yes.isDisjoint(with: w) { return .unclear }
        // "Okay, forget it" is no yes, and neither is "never mind the Garmin".
        let after = Array(w.drop { Self.yes.contains($0) || Self.small.contains($0) })
        if let first = after.first, ["nevermind", "forget", "cancel", "drop", "leave"].contains(first) || first == "never" && after.dropFirst().first == "mind" {
            return after.dropFirst(first == "never" ? 2 : 1).allSatisfy { Self.small.contains($0) || $0 == it || $0 == me } ? .drop : .other(not: true)
        }
        guard Self.yes.contains(w[0]) || w.count < 8 && (w.contains(it) || !Self.yes.isDisjoint(with: w) && w.allSatisfy { Self.yes.contains($0) || Self.small.contains($0) }) else { return .other(not: ["mean", "meant", "instead", "actually", "wait", "mind", "nevermind", "forget", "cancel", "leave", "drop", "don't", "stop"].contains { w.contains($0) }) }
        let rest = said.drop { Self.yes.contains($0.1) || Self.small.contains($0.1) || $0.1 == it || $0.1 == me }
        return .yes(more: rest.map { String($0.0) }.joined(separator: " "))
    }
    private static let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "right", "correct", "exactly", "ok", "okay", "absolutely", "definitely"]
    private static let small: Set<String> = ["i", "i'm", "it's", "its", "it", "is", "that", "that's", "thats", "said", "mean", "meant", "please", "the", "one", "with", "a", "an", "um", "uh", "oh", "well", "thanks", "thank", "you", "do", "go", "ahead", "so", "just"]

    /// The request with the name in it. "Carmen's" becomes "Garmin's".
    public func corrected(_ text: String) -> String {
        guard let r = try? Regex("\\b" + NSRegularExpression.escapedPattern(for: heard) + "\\b").ignoresCase().wordBoundaryKind(.simple) else { return text }
        return text.replacing(r, with: name)
    }

    /// "Garmin, with a G?", when "Garmin?" got "Carmen" for an answer again.
    public var spelled: String { let c = name.prefix(1).uppercased(); return "\(name), with \("AEFHILMNORSX".contains(c) ? "an" : "a") \(c)?" }

    // MARK: How it sounds

    private struct Word { let text: String, first: Bool; var capital: Bool { text.first!.isUppercase } }
    private static func words(_ s: String) -> [Word] {
        var out: [Word] = [], first = true, w = ""
        func end() { if !w.isEmpty { out.append(Word(text: w, first: first)); first = false; w = "" } }
        let all = Array(s.replacingOccurrences(of: "\u{2019}", with: "'"))
        for (i, c) in all.enumerated() {
            if c.isLetter { w.append(c) } else if c == "'", !w.isEmpty, i + 1 < all.count, all[i + 1].isLetter {
                // "Garmin's" is about Garmin.
                if all[i + 1] == "s", i + 2 == all.count || !all[i + 2].isLetter { end() } else { w.append(c) }
            } else { end(); if ".!?\n:".contains(c) { first = true } }
        }
        end(); return out.filter { $0.text.count > 1 }
    }
    /// Roughly the sounds of an English word, one character each. Vowels that stand together are one.
    static func sound(_ word: String) -> [Character] {
        var s = word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
        for (a, b) in [("sch", "S"), ("tch", "C"), ("sh", "S"), ("ch", "C"), ("th", "T"), ("ph", "f"), ("ck", "k"), ("qu", "kw"), ("wh", "w"), ("x", "ks"), ("q", "k")] { s = s.replacingOccurrences(of: a, with: b) }
        if s.hasPrefix("kn") || s.hasPrefix("wr") { s.removeFirst() }
        if s.count > 3, s.hasSuffix("e") { s.removeLast() }
        let l = Array(s); var out: [Character] = [], vowel = false
        for (i, c) in l.enumerated() {
            let next = i + 1 < l.count ? l[i + 1] : " ", before = i > 0 ? l[i - 1] : " "
            var c = c
            if c == "y" { c = i == 0 ? "j" : "i" }
            if "aeiou".contains(c) { if !vowel { out.append(c) }; vowel = true; continue }
            if vowel, c == "w" || c == "h", !"aeiouy".contains(next) { continue }
            if c == "c" { c = "eiy".contains(next) ? "s" : "k" }
            if c == "s", "aeiou".contains(before), "aeiouy".contains(next) { c = "z" }
            if c == "g", next == "h" { c = i == 0 ? "g" : " " }; if c == "h", before == "g" || c == " " { continue }
            if c != " ", vowel || out.last != c { out.append(c) }; vowel = false
        }
        return out
    }
    /// The one consonant in which two words differ that are otherwise the same but for a vowel at most. Nil: they aren't that much alike, or sound the same, and then a question wouldn't help.
    private static func differs(_ a: [Character], _ b: [Character]) -> (Character, Character)? {
        guard a.count == b.count, a.count > 4 else { return nil }
        var hard: (Character, Character)?, soft = 0
        for (x, y) in zip(a, b) where x != y {
            switch ("aeiou".contains(x), "aeiou".contains(y)) {
            case (true, true): soft += 1
            case (false, false): if hard != nil { return nil }; hard = (x, y)
            default: return nil
            }
        }
        return soft <= (a.count > 5 ? 1 : 0) ? hard : nil
    }
    /// Beside each other on the keyboard: then the one in small letters is more likely a slip of the finger.
    private static func neighbours(_ a: Character, _ b: Character) -> Bool {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
        func at(_ c: Character) -> (Double, Double)? { for (r, row) in rows.enumerated() { if let i = row.firstIndex(of: c) { return (Double(r), Double(i) + [0, 0.3, 0.8][r]) } }; return nil }
        guard let p = at(a), let q = at(b) else { return false }
        return abs(p.0 - q.0) < 1.5 && abs(p.1 - q.1) < 1.2
    }
    /// Everybody says these, and they aren't names of anything one could mix up.
    private static let fixed: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april", "august", "september", "october", "november", "december", "today", "tomorrow", "tonight", "english", "understudy"]

    /// macOS has a list of a good 200,000 ordinary words. It has no brand names, and few new words, but only names that sound like another word get this far.
    public static func isInDictionary(_ word: String) -> Bool {
        guard let all = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"), options: .mappedIfSafe) else { return true }
        // "Prices", "opened", "booking".
        var forms = [word]; for (end, put) in [("ies", "y"), ("es", ""), ("s", ""), ("ied", "y"), ("ed", ""), ("ed", "e"), ("ing", ""), ("ing", "e"), ("er", ""), ("ly", "")] where word.hasSuffix(end) && word.count > end.count + 2 { forms.append(word.dropLast(end.count) + put) }
        return forms.contains { all.range(of: Data("\n\($0)\n".utf8)) != nil }
    }
}
