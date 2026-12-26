import Foundation

/// "Open my castle run place in Studio": which file is that? It is looked for on this Mac by its name, however that was heard. Its path goes to Understudy
/// when it is the only one that fits and is called just what they said, and otherwise only after a yes from the person who asked. Neither what was found nor any path goes to the models of Talk Back.
public enum Files {
    /// What the person said about it.
    public struct Wish: Codable, Equatable, Sendable {
        public var name: String, folder: String, kind: String
        public init(name: String, folder: String = "", kind: String = "") { self.name = name; self.folder = folder; self.kind = kind }
    }
    public struct Found: Codable, Equatable, Sendable {
        public let path: String; public var changed: Double, likeness: Double
        public init(_ path: String, changed: Double = 0, likeness: Double = 1) { self.path = path; self.changed = changed; self.likeness = likeness }
        var file: String { String(path[path.index(path.lastIndex(of: "/") ?? path.startIndex, offsetBy: 1)...]) }
        var ending: String { Files.split(file).ending }
        /// The name as one would say it.
        public var name: String { Files.words(Files.split(file).stem).joined(separator: " ") }
        var folders: [String] { path.split(separator: "/").dropLast().map(String.init) }
    }

    // MARK: What to look for

    private static let kinds: [(said: Set<String>, endings: [String])] = [
        (["roblox", "place", "places", "obby", "rbxl", "rbxlx"], ["rbxl", "rbxlx"]),
        (["blender", "blend"], ["blend"]), (["photoshop", "psd"], ["psd"]), (["figma"], ["fig"]), (["garageband"], ["band"]), (["logic"], ["logicx"]), (["xcode"], ["xcodeproj", "xcworkspace"]), (["unity"], ["unity"]),
        (["pdf", "preview"], ["pdf"]), (["word", "docx"], ["docx", "doc", "rtf"]), (["pages"], ["pages"]), (["excel", "xlsx"], ["xlsx", "xls", "csv"]), (["numbers"], ["numbers"]), (["powerpoint", "pptx"], ["pptx", "ppt"]), (["keynote"], ["key"]),
        (["spreadsheet", "sheet", "table"], ["xlsx", "xls", "csv", "numbers", "ods"]), (["presentation", "slides", "slide", "deck"], ["pptx", "ppt", "key", "odp", "pdf"]),
        (["document", "doc", "letter", "essay", "paper", "text", "note", "notes", "textedit"], ["docx", "doc", "pages", "rtf", "rtfd", "odt", "pdf", "txt", "md"]),
        (["picture", "photo", "image", "screenshot", "drawing", "pic"], ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "svg", "psd"]),
        (["video", "movie", "clip", "film"], ["mp4", "mov", "mkv", "avi", "m4v", "webm"]), (["song", "music", "audio", "recording", "sound"], ["mp3", "m4a", "wav", "aiff", "flac", "band"]),
    ]
    /// The endings such a file can have. Everything that people usually open when they said nothing about its kind.
    public static func endings(_ w: Wish) -> Set<String> {
        let said = Set(words(w.kind) + (split(w.name).ending.isEmpty ? [] : [split(w.name).ending]))
        // There are other studios too.
        if said.contains("studio"), said.isDisjoint(with: ["visual", "android", "fl", "code"]) { return ["rbxl", "rbxlx"] }
        for k in kinds where !said.isDisjoint(with: k.said) { return Set(k.endings) }
        return Set(kinds.flatMap(\.endings))
    }

    /// Whether it can only be a file: its kind, its ending or its folder says so. "Sam's newest video" may as well be on the web, so when no such file is there, nobody has to be asked.
    public static func isSurely(_ w: Wish) -> Bool {
        let e = split(w.name).ending, said = Set(words(w.kind.lowercased()))
        return !w.folder.isEmpty || kinds.contains { $0.endings.contains(e) } || said.contains("studio") || kinds.prefix { !$0.said.contains("document") }.contains { !said.isDisjoint(with: $0.said) } || !said.isDisjoint(with: ["document", "docx", "essay", "letter"])
    }
    /// It is kept inside an app or on the web, so no file has that name.
    public static func isElsewhere(_ w: Wish) -> Bool {
        !isSurely(w) && !Set(words(w.kind.lowercased())).isDisjoint(with: ["notes", "note", "reminders", "reminder", "calendar", "event", "mail", "email", "messages", "message", "contacts", "contact", "playlist", "channel", "tab", "website", "web", "youtube", "page", "folder", "app", "application"])
    }

    private static let locked: Set<String> = ["pem", "p12", "pfx", "cer", "crt", "keychain", "kdbx", "1pux", "ovpn", "gpg", "asc", "ppk", "mobileprovision", "env", "eml", "emlx", "mbox", "ichat", "vcf"]
    private static let secret: Set<String> = ["password", "passwords", "passwort", "passwd", "passcode", "passcodes", "secret", "secrets", "credential", "credentials", "keychain", "token", "tokens", "wallet", "recovery", "seed", "2fa", "mail", "messages"]
    /// Hidden folders, the Library, mail and messages, keys and passwords are left out, and so is any name that is more of a text than a name.
    public static func mayShow(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/"), path.count - home.count <= 240 else { return false }
        let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let last = parts.last, last.count <= 80, !parts.contains(where: { $0.hasPrefix(".") || $0.lowercased() == "library" || $0.lowercased() == "autosaves" || $0.count > 80 }) else { return false }
        let w = words(split(last).stem)
        return !w.isEmpty && w.count <= 12 && !locked.contains(split(last).ending) && parts.allSatisfy { secret.isDisjoint(with: words($0)) && !words($0).joined().contains("password") }
            && !w.joined(separator: " ").contains(#/\b(private key|autorecovery|auto recovery)\b/#) && path.allSatisfy { $0.isLetter || $0.isNumber || " /._-()[]'’&+,#@!~".contains($0) }
    }

    // MARK: Which one it is

    static func split(_ file: String) -> (stem: String, ending: String) {
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex else { return (file, "") }
        let e = file[file.index(after: dot)...].lowercased(); return e.isEmpty || e.count > 10 || e.contains(" ") ? (file, "") : (String(file[..<dot]), e)
    }
    private static let numbers = ["zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12"]
    /// "CastleRun_v2" is "castle run v 2".
    static func words(_ name: String) -> [String] {
        var s = "", last: Character = " "
        for c in name.folding(options: .diacriticInsensitive, locale: nil) {
            if c == "'" || c == "’" { continue }
            if !c.isLetter && !c.isNumber { s.append(" "); last = " "; continue }
            if c.isUppercase && last.isLowercase || c.isNumber != last.isNumber && last != " " { s.append(" ") }
            s.append(c); last = c
        }
        return s.lowercased().split(separator: " ").map(String.init)
    }
    /// For comparing: numbers as digits, and "version 2" like "v2".
    private static func plain(_ name: String) -> [String] {
        let w = words(name).map { numbers[$0] ?? $0 }
        return w.indices.filter { !(["v", "version"].contains(w[$0]) && $0 + 1 < w.count && w[$0 + 1].first!.isNumber) }.map { w[$0] }
    }
    /// How it sounds, roughly: letters that are easily taken for each other become the same.
    static func sound(_ s: String) -> String {
        var t = s; if t.count > 3, t.last == "e", !"aeiouyw".contains(t.dropLast().last!) { t.removeLast() }       // silent
        for (a, b) in [("aisl", "il"), ("isl", "il"), ("tch", "x"), ("sch", "sk"), ("ght", "t"), ("ph", "f"), ("ck", "k"), ("sh", "x"), ("ch", "x"), ("th", "t"), ("dg", "x"), ("qu", "kw"), ("wr", "r"), ("kn", "n"), ("ce", "se"), ("ci", "si"), ("cy", "si")] { t = t.replacingOccurrences(of: a, with: b) }
        let same: [Character: Character] = ["c": "k", "q": "k", "g": "k", "z": "s", "v": "f", "d": "t", "b": "p", "j": "x", "m": "n"]
        var out = ""
        for c in t {
            let v: Character = "aeiouyw".contains(c) ? "a" : same[c] ?? c
            if v != "h", v != out.last { out.append(v) }
        }
        return out
    }
    private static func alike(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a.utf8), y = Array(b.utf8); let n = max(x.count, y.count)
        if n == 0 || abs(x.count - y.count) * 2 > n { return 0 }
        var row = Array(0...y.count)
        for i in x.indices { var before = row[0]; row[0] = i + 1; for j in y.indices { let old = row[j + 1]; row[j + 1] = min(old + 1, row[j] + 1, before + (x[i] == y[j] ? 0 : 1)); before = old } }
        return 1 - Double(row[y.count]) / Double(n)
    }
    private static let empty: Set<String> = ["my", "the", "a", "our", "file", "called", "named", "place", "game", "project", "document", "dot", "on", "of", "for", "about", "from", "and", "with"]
    /// From 0 to 1. Written differently, split differently or misheard is still alike; a word too many costs a little.
    public static func likeness(_ said: String, _ name: String) -> Double {
        let all = plain(split(said).stem), kept = all.filter { !empty.contains($0) }, s = kept.isEmpty ? all : kept, n = plain(name)
        guard !s.isEmpty, !n.isEmpty else { return 0 }
        let a = s.joined(), sa = s.map(sound).joined(), size = s.count; var best = 0.0
        for from in n.indices {
            var b = "", sb = ""
            for to in from..<min(n.count, from + size + 2) {
                b += n[to]; sb += sound(n[to]); if b.count * 2 < a.count { continue }; if b.count > a.count * 2 { break }
                let left = n.count - (to - from + 1), text = alike(a, b)
                // Numbers are part of the name: 2 isn't 3.
                let other = a.filter(\.isNumber) != b.filter(\.isNumber) ? 0.3 : 0
                best = max(best, max(text, 0.35 * text + 0.65 * alike(sa, sb) - 0.02) - min(0.2, Double(left) * 0.05) - other)
            }
        }
        // The same words in another order: "my essay on whales" is "Whales Essay".
        if size > 1, n.count > 1 {
            let each = s.map { w in n.map { w == $0 ? 1 : w.first!.isNumber || $0.first!.isNumber ? 0 : 0.35 * alike(w, $0) + 0.65 * alike(sound(w), sound($0)) - 0.02 }.max()! }
            if each.min()! > 0.6 { best = max(best, each.reduce(0, +) / Double(size) - 0.08 - min(0.2, Double(max(0, n.count - size)) * 0.05)) }
        }
        return max(0, best)
    }
    static let enough = 0.68, close = 0.08

    /// The likeliest ones, best first.
    public static func best(_ w: Wish, _ paths: some Sequence<String>, most: Int = 12) -> [Found] {
        var all: [Found] = []
        for p in Set(paths) { let f = Found(p), l = likeness(w.name, split(f.file).stem); if l >= enough { all.append(Found(p, likeness: l)) } }
        if !w.folder.isEmpty {
            // Whoever names the folder means it.
            let there = all.filter { $0.folders.suffix(3).contains { likeness(w.folder, $0) >= enough } }
            if !there.isEmpty { all = there }
        }
        return Array(all.sorted { ($0.likeness, $1.path.count) > ($1.likeness, $0.path.count) }.prefix(most))
    }
    /// None, one, or the two to choose from. Of equally likely ones the last changed come first.
    public static func choose(_ all: [Found]) -> [Found] {
        guard let top = all.map(\.likeness).max() else { return [] }
        // Exactly what they said beats what only sounds like it.
        return Array(all.filter { $0.likeness >= top - (top > 0.99 ? 0.01 : close) }.sorted { ($0.changed, $0.likeness) > ($1.changed, $1.likeness) }.prefix(2))
    }

    /// The only one that fits, and called just what they said: then there is nothing to ask. A folder whose name is more of a sentence is something to ask about,
    /// because the path goes along with what they want.
    public static func isClear(_ w: Wish, _ all: [Found], home: String) -> Bool {
        guard all.count == 1, let f = all.first, f.path.hasPrefix(home + "/") else { return false }
        func core(_ s: String) -> [String] { let all = plain(split(s).stem), kept = all.filter { !empty.contains($0) }; return kept.isEmpty ? all : kept }
        let said = core(w.name), name = core(f.file)
        return !said.isEmpty && (said.joined() == name.joined() || said.sorted() == name.sorted())
            && f.path.dropFirst(home.count + 1).split(separator: "/").dropLast().allSatisfy { $0.count <= 40 && words(String($0)).count <= 5 }
    }

    // MARK: Asking

    private static func place(_ f: Found, home: String) -> String {
        let folder = String(f.path.dropLast(f.file.count + 1)); if folder == home { return "in your home folder" }
        let last = f.folders.last ?? "", said = words(last).joined(separator: " ")
        return last == "Desktop" ? "on the desktop" : ["Documents", "Downloads"].contains(last) ? "in \(last)" : "in the folder \(said)"
    }
    public static func question(_ f: [Found], home: String) -> String {
        guard f.count > 1 else { return "Do you mean \(f[0].name), \(place(f[0], home: home))?" }
        var a = f.map { "\($0.name), \(place($0, home: home))" }
        if a[0] == a[1] { a = f.map { "\($0.name), the \($0.ending.uppercased()) file \(place($0, home: home))" } }
        if a[0] == a[1] { a = f.map { "\($0.name), \(place($0, home: home)) inside \(words($0.folders.dropLast().last ?? "").joined(separator: " "))" } }
        return "There are two that fit. First: \(a[0]). Second: \(a[1]). Which one do you mean?"
    }
    /// The same in a few words, for the second time.
    public static func again(_ f: [Found]) -> String {
        f.count > 1 ? "And which file did you mean, \(f[0].name == f[1].name ? "the first or the second" : "\(f[0].name) or \(f[1].name)")?" : "And did you mean \(f[0].name)?"
    }
    public static func missing(_ w: Wish) -> String { "I can't find a file called \(words(split(w.name).stem).joined(separator: " ")) on this Mac. What else could it be called?" }

    public enum Answer: Equatable, Sendable {
        /// `more`: what else they want done with it.
        case this(Int, more: String)
        /// A yes, but there are two.
        case which
        case no, other
    }
    private static let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "right", "correct", "exactly", "perfect", "absolutely", "definitely", "ok", "okay"]
    private static let no: Set<String> = ["no", "nope", "not", "neither", "none", "wrong", "dont", "never", "nah", "other", "another", "cancel", "stop", "forget", "wait", "isnt"]
    private static let around: Set<String> = ["thats", "that", "is", "it", "its", "the", "one", "please", "do", "go", "ahead", "open", "of", "course", "i", "mean", "meant", "thanks", "thank", "you", "talk", "back", "talkback", "in", "folder", "from", "file", "my", "a", "with", "take", "on", "place", "this", "um", "uh", "well", "yes", "would", "be"]
    /// "Okay, thank you." "Yes, that's it.": it names no file, so once something else has been said it may be about that.
    public static func isMere(_ text: String) -> Bool { words(text).allSatisfy { yes.contains($0) || around.contains($0) } }
    /// What was said to that question. Decided here, word by word: no model has a say in it.
    public static func answer(_ text: String, _ f: [Found]) -> Answer {
        let w = words(text); guard !w.isEmpty, !f.isEmpty else { return .other }
        if !no.isDisjoint(with: w) { return w.allSatisfy { no.contains($0) || around.contains($0) || ["them", "thing", "right", "what", "of"].contains($0) } && w.count <= 6 && no.subtracting(["cancel", "stop", "forget", "never", "wait", "other", "another"]).intersection(w).count > 0 ? .no : .other }
        let agrees = !yes.isDisjoint(with: w) || ["thats it", "thats the one", "that one", "go ahead", "open it", "of course", "please do"].contains { (" " + w.joined(separator: " ") + " ").contains(" " + $0 + " ") }
        // "Yes, and add a red part."
        if f.count == 1, yes.contains(w[0]) || agrees && w.count > 3, let and = w.dropFirst().firstIndex(where: { ["and", "then"].contains($0) }), w[..<and].allSatisfy({ yes.contains($0) || around.contains($0) || f[0].name.contains($0) }), w.count > and + 1,
           let cut = text.firstRange(of: #/(?i)\b(and|then)\b/#) { return .this(0, more: String(text[cut.lowerBound...])) }
        let rest = w.filter { !yes.contains($0) && !around.contains($0) }
        if rest.isEmpty { return agrees ? f.count == 1 ? .this(0, more: "") : .which : .other }
        guard rest.count <= 8 else { return .other }
        if f.count == 2, rest.count == 1 { if ["first", "1", "former"].contains(rest[0]) { return .this(0, more: "") }; if ["second", "2", "latter", "last", "two"].contains(rest[0]) { return .this(1, more: "") } }
        // By its name or its folder.
        let said = rest.joined(separator: " ")
        let like = f.map { x in max(likeness(said, x.name), likeness(said, x.folders.last ?? ""), likeness(said, x.name + " " + words(x.folders.last ?? "").joined(separator: " ")), x.ending == said ? 1 : 0) }
        let top = like.indices.max { like[$0] < like[$1] }!
        guard like[top] >= 0.75 else { return .other }
        if like.indices.contains(where: { $0 != top && like[$0] > like[top] - 0.15 }) { return .which }
        return .this(top, more: "")
    }

    // MARK: What the others get to see

    /// For Understudy, after the yes.
    public static func path(_ f: Found, home: String) -> String { f.path.hasPrefix(home + "/") && home == NSHomeDirectory() ? "~" + f.path.dropFirst(home.count) : f.path }
    /// Whether a wish says where this file is, in full or the way `path` puts it.
    public static func isIn(_ goal: String, _ f: Found) -> Bool { goal.contains(f.path) || goal.contains(path(f, home: NSHomeDirectory())) }
    /// The file whose place a wish tells. “tower.rbxl” is in “tower.rbxlx” too, so the longest one counts, and of two that are as long the first.
    public static func named(in goal: String, _ files: [Found]) -> Found? { files.filter { isIn(goal, $0) }.reduce(nil) { a, f in a.map { $0.path.count >= f.path.count } == true ? a : f } }
    /// What comes back about it, without its path and name.
    public static func without(_ f: Found, _ text: String) -> String {
        let user = NSHomeDirectory(), short = f.path.hasPrefix(user + "/") ? "~" + f.path.dropFirst(user.count) : f.path
        var t = text; for p in [f.path, short] { t = t.replacingOccurrences(of: p, with: "the file", options: .caseInsensitive) }
        let folder = String(f.path.dropLast(f.file.count + 1)), shortFolder = String(short.dropLast(f.file.count + 1))
        t = t.replacingOccurrences(of: f.file, with: "the file", options: .caseInsensitive)
        for p in [folder, shortFolder] where p.count > 2 && p != user { t = t.replacingOccurrences(of: p, with: "its folder", options: .caseInsensitive) }
        return t.replacingOccurrences(of: "the the file", with: "the file")
    }
}
