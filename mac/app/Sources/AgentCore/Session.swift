import CoreGraphics
import Foundation

/// The windows one task works in. Every action goes through here, so the rules hold for our own model and for other agents alike.
@MainActor
package final class Session {
    /// Asks the user. The first text is the question, the second says what would be pressed and where.
    package typealias Ask = @MainActor (_ question: String, _ detail: String) async throws -> Bool
    /// Whether the user's login for a site may be used. Asks the user the first time, and has them sign in when nobody is. `host` is where on the site, empty for an app.
    package typealias Login = @MainActor (_ site: String, _ why: String, _ place: String) async throws -> Bool
    /// `account` is a page with the user's login.
    /// `onScreen` is an app on the user's screen, for as long as the pass lasts.
    /// `front` is a page in the user's own Safari, in front of them, and `tab` one that is open there already. `mine` is an app of their own, on their screen.
    package enum Target { case page(URL), app(String, files: [String]), account(URL), onScreen(String, files: [String], Pass), front(URL), tab(OpenTab), mine(String, files: [String]) }
    package typealias Opener = @MainActor (Target) async throws -> Surface

    /// `shot` is a window on the user's screen that the agent's own app has to take the picture of.
    package struct Result { package var text: String, failed = false, yes: Bool? = nil, picture: Data? = nil, shot: (window: Int, size: CGSize)? = nil }

    /// The user's yes to one step, for the very next thing that is done. After it, only the confirmation that the step itself brings up.
    private struct Yes {
        /// How often they had pressed something in the app when they had answered, and what was in the window then. When they have pressed something since, the yes only
        /// counts if it still shows exactly that, and not for what comes after the step.
        var touches = 0, shows: [String] = []
        /// How often another task had worked here when it was asked for. After that something else may be open, however often this one has looked since.
        var returns = 0
        let window: Int, loads: Int, kind: Rules.Kind, place: String, control: Control?, row: String, step: Action, until = Date().addingTimeInterval(180)
        /// What it is dropped on, for a drag.
        var onto: String?
        /// What was in the window right before the step, once it is done.
        var before: View?, done: Date?
        /// Whether this belongs to the "Really?" that the step has brought up, and not to something that was there already or was only drawn anew.
        func isFollowUp(_ a: Action, _ c: Control?) -> Bool {
            guard let before, let done, let c, let i = a.id, !c.isOld else { return false }
            // A step in a dialog was the confirmation itself. What asks after that asks about something else.
            guard control?.role != "dialog", control?.isInDialog != true else { return false }
            return done.timeIntervalSinceNow > -30 && !before.items.contains { $0.id == i } && Rules.confirms(c, before: before.lines)
        }
        func covers(_ a: Action, _ c: Control?, _ now: Int) -> Bool {
            guard now == loads else { return false } // on a page that was loaded anew, the same number may be another button, and a question another one
            if done != nil { return a.kind == "click" && isFollowUp(a, c) }
            let same = c?.name == control?.name && c?.role == control?.role && c?.submits == control?.submits
            switch step.kind {
            case "click" where ["field", "textbox"].contains(control?.role): // the field, and then Return in it
                return same && (a.kind == "key" && Rules.keys(a.text ?? "").key == "return" || a.kind == "type" && a.text?.allSatisfy(\.isNewline) == true) && (a.id == nil || a.id == step.id)
            case "click": return same && a.kind == "click" && a.id == step.id && a.x == step.x && a.y == step.y && a.reply == step.reply
            case "key": return a.kind == "key" && Rules.keys(a.text ?? "") == Rules.keys(step.text ?? "") && same && (a.id == step.id || step.id == nil)
            default: return same && a.kind == step.kind && a.text == step.text && a.id == step.id && a.x == step.x && a.y == step.y && a.toX == step.toX && a.toY == step.toY && a.right == step.right
            }
        }
    }

    /// `check` comes before every action: it waits while the task is paused, and throws when it was stopped.
    private let askedByUser: Bool, opener: Opener, ask: Ask, login: Login, check: () async throws -> Void, hasNews: () -> Bool
    private var windows: [Int: Surface] = [:], touches: [Int: Int] = [:], returns: [Int: Int] = [:], seen: [Int: View] = [:], count = 0, yes: Yes?
    /// Windows that were read shortly after the user had pressed something there: an app that is slow may still have shown what was open before.
    private var fresh: Set<Int> = []
    private var current = 0 { didSet { isAdrift = false } }
    /// The window that was worked in has closed by itself, and another one is left. A step that names none was meant for the one that is gone, and the same number is something else there.
    private var isAdrift = false
    private func adrift(_ window: Int?) async -> Result? {
        guard window == nil, isAdrift, windows[current] != nil else { return nil }
        var all: [String] = []
        for (n, w) in windows.sorted(by: { $0.key < $1.key }) { all.append("window \(n) (\(await w.place))") }
        return Result(text: "NOT DONE: the window this was for has closed. Open now: \(all.joined(separator: ", ")). Look at the one you need, and give its number as window.", failed: true)
    }
    /// Whether the step that is just being judged is one the user said yes to, with the window as it is right before it, and whether it fills in
    /// what the confirmation of such a step asks for.
    private var covered: View?, fillsIn = false
    /// Whether the current action types or chooses something on the page.
    private var isEntry = false
    /// The user said yes to this step, but what the control belongs to has changed since.
    private var isOther = false
    /// What each app was opened with, and those that are just changing between out of sight and the user's screen.
    private var opened: [Int: (name: String, files: [String])] = [:]
    /// The pages that were opened and in which nothing has been done since.
    private var untouched: [Int: URL] = [:]
    /// The windows with the user's login, and those where the user has to be asked again, because they have said something since.
    private var accounts: [Int: (site: String, place: String)] = [:], doubtful: Set<Int> = []
    private var moving: Set<Int> = [], moves = 0
    /// What the user's login was last asked for.
    private var why = ""
    /// The user signed in again since the model last saw the window.
    private var renewed = false
    package private(set) var log: [String] = [], actions = 0, looks = 0, asked: [String] = []
    /// The user said no, or a rule stopped something. Then nobody else should have a go at it.
    package private(set) var refused = false
    /// Time spent waiting for the user's answers.
    package var waited: Double { paused + (front?.idle ?? 0) }
    private var paused = 0.0
    /// How much faster than usual a page is waited for, for tests.
    var hurry = 1

    /// The user's own screen. With it, pages open there and not out of sight.
    package let front: Front?
    /// What the user has asked for, in their own words. The agent keeps it up to date.
    package var wish = ""
    /// What was read here that is the user's alone. From then on another site that they haven't named is told nothing without their yes, because an address, or what is
    /// typed there, can carry it away. `mayHear`: those they have agreed to, for this task alone. `hasSeen`: every site and app that was read, of whatever kind.
    /// It belongs to the task: when that is moved out of sight, or goes on after it was cut off, the model is told what was done before, and so this goes with it.
    /// Only for the user's own tasks: an agent has other ways to tell what it knows.
    @MainActor package final class Known {
        fileprivate(set) package var read: Set<String>, seen: Set<String>
        fileprivate var mayHear: Set<String> = []
        /// For a second try too, or it would write again what the first one has sent.
        fileprivate var hasWritten = false, toldToWrite = false
        package init(read: Set<String> = [], seen: Set<String> = []) { (self.read, self.seen) = (read, seen) }
    }
    private let known: Known
    private var hasRead: Set<String> { get { known.read } set { known.read = newValue } }
    private var mayHear: Set<String> { get { known.mayHear } set { known.mayHear = newValue } }
    private var hasSeen: Set<String> { get { known.seen } set { known.seen = newValue } }
    /// Where something was entered, by window. From then on it isn't for the model to say that a button there sends nothing.
    private var entered: [Int: String] = [:], enters: String?, isSending = false
    /// The same for a message, or where it can't be told what the field is for, once it really was entered. `writes`: where the step at hand does that.
    private var wrote: [Int: String] = [:], writes: String?
    /// They asked for a message, and nothing was written, sent or asked: to have found the person isn't it. Said only once, since the model may be right.
    /// Not in a task that goes on: it may have sent the message before.
    func missesTheMessage() -> Bool {
        guard askedByUser, !isGoingOn, !known.toldToWrite, !known.hasWritten, asked.isEmpty, !refused, Words.wantsAMessage(wish) else { return false }
        known.toldToWrite = true
        return true
    }
    /// The addresses that pages in front of the user lead to. A page can't know what was read somewhere else, so there is nothing of it in them.
    private var leadsTo: Set<String> = []
    /// How often `login` has really asked the user, and not only looked up an answer from before.
    private let asks: () -> Int
    /// Pages of which the user has said that they are in, although they look like a sign-in.
    private var isIn: Set<String> = []

    /// `hasNews` says whether the user has just added something that the model hasn't read. Then nothing more is pressed until it has.
    package init(askedByUser: Bool, front: Front? = nil, check: @escaping () async throws -> Void = { try Task.checkCancellation() }, hasNews: @escaping () -> Bool = { false }, opener: @escaping Opener, ask: @escaping Ask, login: @escaping Login = { _, _, _ in false }, asks: @escaping () -> Int = { 0 }, known: Known? = nil) {
        (self.asks, self.known) = (asks, known ?? Known())
        (self.askedByUser, self.front, self.check, self.hasNews, self.opener, self.ask, self.login) = (askedByUser, askedByUser ? front : nil, check, hasNews, opener, ask, login)
    }

    /// Time spent in a pause doesn't count as work.
    package func pass() async throws { let t = Awake.now; defer { if Awake.now - t > 0.05 { paused += Awake.now - t } }; try await check() }
    /// The user has changed the task, so a yes from before is about something else.
    package func wishChanged() { yes = nil; doubtful = Set(accounts.keys) }
    /// What was added may have been spoken, by anybody in the room. A login that also opens the user's messages then takes a yes of its own, also for
    /// a window that is open already. nil when everything may go on.
    package func recheck() async throws -> Result? {
        for n in doubtful.sorted() {
            guard let a = accounts[n], windows[n] != nil else { doubtful.remove(n); continue }
            guard var no = try await permission(a.site, a.place) else { doubtful.remove(n); continue }
            if no.text == Self.withdrawn { return no }
            doubtful.remove(n)
            let w = windows.removeValue(forKey: n)
            (seen[n], accounts[n], yes, current) = (nil, nil, nil, windows.keys.max() ?? 0)
            isAdrift = true
            await w?.close()
            no.text += " Window \(n) is closed, and nothing that was read there may be used or told any more."
            return no
        }
        return nil
    }
    static let withdrawn = "The user took the question back, because they have just said something new. Read that first. If the step is still needed then, ask again."

    private static let after = "after reading "
    /// The part of a question that says what was read before, for the voice.
    static func carried(_ why: String) -> String? { why.range(of: after + #"[\w. -]+$"#, options: .regularExpression).map { String(why[$0]) } }
    /// Whether the user's own words already let this task in there, so that nobody asks them. Their mail and messages: when they have asked for those. Everything else in
    /// front of them, always. Out of sight, where they don't see where it goes: what they have named, or as long as no other page can have led there.
    package func isMeant(_ site: String, _ place: String) -> Bool {
        guard askedByUser else { return false }
        guard !place.isEmpty else { return !Rules.holdsMessages(app: site) || Meant.messages(app: site, in: wish) }
        guard let u = URL(string: "https://" + place) else { return false }
        if SafariSurface.holdsMessages(u) { return Meant.messages(at: u, in: wish) }
        return front != nil || hasSeen.subtracting([site]).isEmpty || Meant.names(site, in: wish)
    }
    /// Before another site can be told something that is the user's alone. nil when it may. `isSaid`: what it gets to know are the user's own words.
    /// `account`: with their login there. Out of sight a page has none otherwise, so there is none to ask about.
    private func mayCarry(to u: URL, _ how: String, isSaid: Bool, account: Bool = false) async throws -> Result? {
        let own = Logins.site(u.host() ?? ""), site = Meant.published(u) ?? own, from = hasRead.subtracting([site])
        guard !from.isEmpty, !mayHear.contains(site), !isSaid, !Meant.names(site, in: wish, closely: true) else { return nil }
        // Where their messages there have to be asked about too, that question is for both.
        let was = why, before = asks()
        why = String((why.isEmpty ? "" : why + " · ").prefix(240)) + Self.after + from.sorted().joined(separator: " and ")
        defer { why = was }
        if front != nil || account, !Self.hasNoAccounts(own), let no = try await permission(own, Self.place(u)) { return no }
        if asks() == before { return try await mayGoOn(to: site, from, how) }
        mayHear.insert(site)
        return nil
    }
    /// Asks whether the task may go on to where the user's words don't lead. nil when it may.
    private func mayGoOn(to place: String, _ from: Set<String>, _ how: String) async throws -> Result? {
        let start = Awake.now, q = "May I go on to \(place), after reading \(from.sorted().joined(separator: " and "))?"
        defer { paused += Awake.now - start }
        asked.append(q)
        log.append("asks to go on to \(place)")
        do {
            guard try await ask(q, how) else {
                refused = true
                log.append("the user said no")
                return Result(text: "The user doesn't want \(place) to be used after what was read. Don't ask again. Go on without it if you can, and otherwise finish and say so.", failed: true)
            }
        } catch is Withdrawn { return Result(text: Self.withdrawn, failed: true) }
        mayHear.insert(place)
        return nil
    }
    /// What shows that somebody is signed in often comes up a moment after the page. So that is looked at once more before a page is left.
    private func seeWhose() async {
        for w in windows.values.compactMap({ $0 as? SafariSurface }) {
            guard let u = try? await w.here(), w.isLetIn(u), let site = Self.counts(u, isSignedIn: true), !hasRead.contains(site) else { continue }
            if (try? await w.kind()) ?? .signedIn == .signedIn { hasRead.insert(site) }
        }
    }
    /// The same for an address, also when it leads on to other sites, such as google.com/url?q=https://example.org/…
    func mayOpen(_ u: URL, account: Bool = false) async throws -> Result? {
        await seeWhose()
        guard !hasRead.isEmpty, Search.words(u) == nil else { return nil }
        guard Self.isPlain(u) else { return Result(text: "Not opened: the name of the site in this address can't be made out.", failed: true) }
        if leadsTo.contains(Self.same(u)) { return nil }
        let a = u.absoluteString, how = "opens " + a.prefix(200) + (a.count > 200 ? "…" : ""), isSaid = Meant.isSaid(u, in: wish)
        // The front page alone tells a site next to nothing. But a page or a letter can have named it, so it has to be one that the user has named, or where this task was already.
        if Self.isFrontPage(u) {
            let site = Meant.published(u) ?? Logins.site(u.host() ?? ""), from = hasRead.subtracting([site])
            guard from.isEmpty || mayHear.contains(site) || hasSeen.contains(site) || Meant.names(site, in: wish) else { return Result(text: "Not opened: after reading \(from.sorted().joined(separator: ", ")), only sites that the user has named are opened by their address. Look for \(site) with a search, and open it from there.", failed: true) }
        } else if let no = try await mayCarry(to: u, how, isSaid: isSaid, account: account) { return no }
        guard let on = Self.behind(u) else { return Result(text: "Not opened: this address leads on to another one that can't be made out. Open that page itself.", failed: true) }
        for v in on where Logins.site(v.host() ?? "") != Logins.site(u.host() ?? "") { if let no = try await mayCarry(to: v, how, isSaid: isSaid) { return no } }
        return nil
    }
    /// As a page has it in its links.
    private static func same(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: true) else { return u.absoluteString }
        let h = c.encodedHost?.lowercased()
        c.encodedHost = h
        if c.path.isEmpty { c.path = "/" }
        return c.string ?? u.absoluteString
    }
    /// Same page, ignoring any fragment and letter case of the scheme and host.
    private static func bare(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: true) else { return u.absoluteString }
        c.scheme = c.scheme?.lowercased()
        c.encodedHost = c.encodedHost?.lowercased()
        c.fragment = nil
        if c.path.isEmpty { c.path = "/" }
        return c.string ?? u.absoluteString
    }
    /// Whether two search addresses are the same search (ignoring extra parameters such as `&ia=web`).
    private static func sameSearch(_ a: URL, _ b: URL) -> Bool {
        guard SafariSurface.isSearch(a.absoluteString), SafariSurface.isSearch(b.absoluteString),
              let ca = URLComponents(url: a, resolvingAgainstBaseURL: false),
              let cb = URLComponents(url: b, resolvingAgainstBaseURL: false),
              ca.host?.lowercased() == cb.host?.lowercased(), ca.path == cb.path else { return false }
        let key = ca.path == "/results" ? "search_query" : "q"
        let qa = ca.queryItems?.first { $0.name == key }?.value
        return qa != nil && qa == cb.queryItems?.first { $0.name == key }?.value
    }
    private static func matches(_ a: URL, _ b: URL) -> Bool { bare(a) == bare(b) || sameSearch(a, b) }
    /// "https://example%2Eorg" is read in more than one way.
    nonisolated private static func isPlain(_ u: URL) -> Bool { URLComponents(string: u.absoluteString)?.encodedHost?.range(of: #"^([A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\])$"#, options: .regularExpression) != nil }
    /// Under these a site has three parts. Elsewhere the third can be anything, such as SECRET.nip.io or SECRET.govt.cc.
    private static let countries: Set<String> = ["co.uk", "org.uk", "ac.uk", "gov.uk", "com.au", "net.au", "org.au", "edu.au", "gov.au", "co.nz", "co.jp", "co.kr", "co.in", "co.za", "co.il", "com.br", "com.mx", "com.tr", "com.sg", "com.hk"]
    static func isFrontPage(_ u: URL) -> Bool {
        guard isPlain(u), let h = u.host()?.lowercased(), u.scheme == "https", ["", "/"].contains(u.path(percentEncoded: true)), u.query() == nil, u.fragment() == nil, u.port == nil, u.user() == nil, u.password() == nil else { return false }
        let p = (h.hasPrefix("www.") ? String(h.dropFirst(4)) : h).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return (p.count == 2 || p.count == 3 && countries.contains(p[1] + "." + p[2])) && p.allSatisfy { !$0.isEmpty } && p.last!.range(of: "^([a-z]{2,}|xn--.+)$", options: .regularExpression) != nil
    }
    /// Never the end of a site's name.
    private static let files: Set<String> = ["html", "htm", "xhtml", "php", "asp", "aspx", "jsp", "cgi", "json", "xml", "js", "css", "txt", "pdf", "png", "jpg", "jpeg", "gif", "svg", "webp", "ico", "csv", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "mp3", "mp4", "rss", "yml", "yaml", "woff"]
    /// The places that an address names after its own host, each as a browser would read it, and however often it is wrapped up. nil when that can't be made out.
    static func behind(_ u: URL) -> [URL]? {
        /// Also where a stray "%" stands somewhere.
        func decoded(_ s: String) -> String {
            let b = Array(s.utf8)
            var out: [UInt8] = [], i = 0
            while i < b.count {
                if b[i] == 37, i + 2 < b.count, let c = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) { out.append(c); i += 3 } else { out.append(b[i]); i += 1 }
            }
            return String(decoding: out, as: UTF8.self)
        }
        var out: [URL] = []
        func add(_ host: String) -> Bool {
            guard let v = URL(string: "https://\(host)/"), v.host() != nil else { return false }
            if !out.contains(v) { out.append(v) }
            return true
        }
        var s = [u.path(percentEncoded: true), u.query(percentEncoded: true) ?? "", u.fragment(percentEncoded: true) ?? ""].joined(separator: " "), isLast = false
        // Each round counts: what one place reads as a part of the address may be its end for another.
        for round in 0... {
            // A browser leaves out line breaks and tabs, and takes these for dots.
            let t = String(String.UnicodeScalarView(s.unicodeScalars.filter { !["\t", "\r", "\n"].contains($0) })).replacingOccurrences(of: "[。．｡]", with: ".", options: .regularExpression)
            for m in Words.matches(#"(?:https?:[/\\]*|(?<=[=&?# ])[/\\]{2,}|(?<=[^:/\\])[/\\]{2,})([^/\\?#\s]+)"#, t) {
                // What stands before the last "@" is only a name. An "&" may be a part of that, or the end.
                for a in Set([m[1], String(m[1].prefix { $0 != "&" })]) {
                    let h = a.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? "", isSix = h.hasPrefix("[")
                    let host = isSix ? String(h.prefix { $0 != "]" }) + "]" : h.prefix { $0 != ":" }.trimmingCharacters(in: .init(charactersIn: "\"'<>(),;|.*"))
                    // A number alone is an address too.
                    guard isSix || host.contains(".") || host.first?.isNumber == true, !host.contains("%") || decoded(s) == s else { continue }
                    guard add(host) else { return nil }
                }
            }
            // Without "https:", such as google.com/amp/s/example.org/page: a whole part of the address that looks like a site, or a number where only a site can stand.
            for m in Words.matches(#"(?<=[/\\=&?# ])(?:[^/\\?#\s@]*@)*((?:[\p{L}\p{M}\p{N}_-]+\.)+(\p{L}[\p{L}\p{M}\p{N}-]+)|\d+\.\d+\.\d+\.\d+|\[[0-9A-Fa-f:.]+\])\.?(?=[/\\:?&# ]|$)"#, t) where !files.contains(m[2].lowercased()) { _ = add(m[1]) }
            for m in Words.matches(#"[/\\]amp[/\\]+s[/\\]+(?:[^/\\?#\s@]*@)*(\d[0-9A-Fa-fxX.]*)(?=[/\\:?&# ]|$)"#, t) { _ = add(m[1]) }
            let more = decoded(s)
            if more == s { isLast = true } else { s = more }
            if isLast { return out }
            if round > 8 { return nil }
        }
        return nil
    }
    /// The model has got a list of the user's open tabs, which tells what they read.
    func hasSeenTabs() { didTouch = true; hasRead.insert("your open tabs"); hasSeen.insert("your open tabs") }

    /// The tab of the user's Safari that it works in now.
    var tab: SafariSurface? { windows[current] as? SafariSurface }
    /// Whether "this" is an app and not a page.
    var isAppInFront: Bool { front.map { f in f.hasApps && f.inFront().map { !Rules.isSafari($0) } == true } ?? false }

    package func note(_ s: String) { log.append(s) }
    package var isEmpty: Bool { windows.isEmpty && moving.isEmpty }
    /// Whether nothing has been opened, read or touched yet (user additions logged via `note` don't count).
    package var isUntouched: Bool { isEmpty && !isGoingOn && hasSeen.isEmpty && hasRead.isEmpty && aside.isEmpty && readInFront.isEmpty && actions == 0 && looks == 0 && asked.isEmpty && !didTouch }
    private var didTouch = false
    func markTouched() { didTouch = true }
    package func link() async -> String? { await windows[current]?.link }
    /// The address of the page when it was last read.
    package var seenLink: String? { links[current] }
    private var links: [Int: String] = [:]
    var surfaceForTests: Surface? { windows[current] }
    package func place() async -> String { await windows[current]?.place ?? "" }

    /// Takes in a window that is already open.
    @discardableResult package func add(_ s: Surface) -> Int { didTouch = true; listen(s); count += 1; current = count; windows[count] = s; return count }
    /// What takes long in a page waits during a pause too, and ends when the user says something new.
    private func listen(_ s: Surface) { (s as? WebSurface)?.goesOn = { [weak self] in try await self?.pass(); return self?.hasNews() != true } }

    /// Everything ends. A window that is just being saved and moved is left to finish that, or the user's work would be lost halfway.
    package func close() async {
        isClosed = true
        opening.values.forEach { $0.cancel() }
        func end() async { let all = windows.filter { !moving.contains($0.key) }; for n in all.keys { (windows[n], opened[n], seen[n]) = (nil, nil, nil) }; all.values.forEach { $0.halt() }; for w in all.values { await w.close() } }
        await end()
        let late = Date().addingTimeInterval(120)
        while !moving.isEmpty, Date() < late { await Task.detached { try? await Task.sleep(for: .milliseconds(100)) }.value } // also when this task was cancelled
        moving = []
        await end()
    }
    private var isClosed = false
    /// What is being opened right now. An app can take a minute for that, and Stop must not wait for it.
    private var opening: [UUID: Task<Surface, Error>] = [:]
    private func start(_ t: Target) async throws -> Surface {
        if isClosed { throw CancellationError() } // stopped while the user was asked
        let id = UUID(), work = Task { try await opener(t) }
        opening[id] = work
        defer { opening[id] = nil }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
    /// The names of the Mac apps that are open here.
    package func apps() async -> [String] { var out: [String] = []; for w in windows.values where w.isApp { out.append(await w.place) }; return out }
    /// Lets every app ask whether to save, before `close` ends it. What one of them asks, or nil.
    package func leave() async -> String? { for (n, w) in windows { if let q = await w.leave() { return "Window \(n) is still open: \(q)" } }; return nil }

    /// Whether an app is on the user's screen, and whether window `n` is.
    package var isOnScreen: Bool { windows.values.contains(where: \.isOnScreen) }
    package func isOnScreen(_ n: Int) -> Bool { windows[n]?.isOnScreen ?? false }

    /// The window to bring to the user's screen, by its number or the one used last. nil when it is none that can go there.
    package func movable(_ n: Int?) -> (window: Int, app: String)? {
        let n = n ?? current
        return opened[n].flatMap { Rules.isStudio($0.name) && !$0.files.isEmpty && !moving.contains(n) ? (n, "Roblox Studio") : nil }
    }

    /// Brings an app to the user's screen, or takes it out of sight again when there is no `pass`. A window can't be carried over, so the app is saved,
    /// closed and opened anew. If it can't be saved, nothing is closed. `left` is called when the old window is gone.
    package func move(_ n: Int, to pass: Pass?, left: () -> Void = {}) async throws -> Result {
        guard !isClosed, let w = windows[n], let o = opened[n], moving.insert(n).inserted else { return Result(text: "Window \(n) can't be moved.", failed: true) }
        defer { moving.remove(n) }
        (yes, moves) = (nil, moves + 1) // a yes was to the window where it was
        log.append(pass == nil ? "out of sight again" : "to the user's screen")
        if let no = await w.save() { return Result(text: "Window \(n) was not moved, and nothing was closed: \(no).", failed: true) }
        if let q = await w.leave() { return Result(text: "Window \(n) was not moved: \(q)", failed: true) }
        await w.close()
        (windows[n], seen[n]) = (nil, nil) // whatever happens now, that one is gone
        left()
        var new: Surface, ended = false, isBack = false
        defer { if !isBack { opened[n] = nil } }
        do {
            try await check()
            if isClosed { throw CancellationError() }
            if let pass, !pass.isOver {
                do { new = try await start(.onScreen(o.name, files: o.files, pass)) } catch where pass.isOver { if isClosed { throw CancellationError() }; new = try await start(.app(o.name, files: o.files)); ended = true }
            } else { new = try await start(.app(o.name, files: o.files)); ended = pass != nil }
        } catch let e as Failure {
            return Result(text: "The file is saved, but the app didn't open again: \(e). Open it anew.", failed: true)
        }
        do { try await check(); if isClosed { throw CancellationError() } } catch { await new.close(); throw error } // stopped meanwhile
        (windows[n], isBack) = (new, true)
        try await new.settle()
        let v = try await new.view()
        (seen[n], current) = (v, n)
        return Result(text: (ended ? "The turn ended before the window was on the user's screen, so it is out of sight as before.\n" : "") + whole(n, v) + "\n\n" + new.hint, failed: ended)
    }
    private static let busy = Result(text: "This window is just moving between the user's screen and out of sight. Wait for that with screen_status or release_screen.", failed: true)

    package func close(_ n: Int) async throws -> Result {
        guard !moving.contains(n) else { return Self.busy }
        if let q = await windows[n]?.leave() { return Result(text: "Window \(n) is still open: \(q)", failed: true) }
        guard let w = windows.removeValue(forKey: n) else { return Result(text: "There is no window \(n).", failed: true) }
        (opened[n], typed[n], openedAs[n], pendingAlias[n]) = (nil, nil, nil, nil)
        await w.close()
        current = windows.keys.max() ?? 0
        return Result(text: "Closed window \(n).")
    }

    private static func place(_ u: URL) -> String { (u.host() ?? "") + u.path(percentEncoded: true) + (u.fragment(percentEncoded: true).map { "#" + $0 } ?? "") }
    /// A page that can be opened in the user's own browser, or nil. With a name or password in it, or with letters written as numbers, an address can
    /// look like another site's. Banks and the like the user opens themselves.
    nonisolated package static func shown(_ s: String) -> URL? {
        guard case .page(let u) = target(s), u.user(percentEncoded: true) == nil, u.password(percentEncoded: true) == nil, let h = u.host(percentEncoded: true), h.contains("."), !h.contains("%"), Rules.site(u, askedByUser: true) == nil else { return nil }
        return u
    }
    /// Asks for the user's login. nil when it may be used, otherwise what to tell the model.
    /// `place` is where on the site, without "https://". Empty for an app.
    private func permission(_ site: String, _ place: String) async throws -> Result? {
        let start = Awake.now
        defer { paused += Awake.now - start }
        do { if try await login(site, why, place) { return nil } } catch let e as Failure { log.append("-> \(e)"); return Result(text: "Not opened: \(e).", failed: true) }
        catch is Withdrawn { return Result(text: Self.withdrawn, failed: true) }
        refused = true
        log.append("the user said no to their login")
        return Result(text: "The user does not allow \(site) with their login. Don't ask again. Go on without it if you can, and otherwise finish and say so.", failed: true)
    }

    /// What window `n` shows once it is still, or why there is nothing to show. If the login has ended there, the user is asked to sign in again
    /// before anybody goes on, and the page is opened anew.
    private func ready(_ n: Int) async throws -> (view: View?, no: Result) {
        // The window can be closed or stopped in every wait here.
        let gone = Result(text: "Window \(n) has gone meanwhile.", failed: true)
        guard let first = windows[n] else { return (nil, gone) }
        Timeline.mark("page asked for")
        try await first.settle()
        Timeline.mark("page is still")
        try await pass()
        guard windows[n] === first else { return (nil, gone) }
        if let tab = first as? SafariSurface {
            if let no = try await letIn(n, tab) { return (nil, no) }
            await tab.leads().forEach { leadsTo.insert(URL(string: $0).map(Self.same) ?? $0) }
        }
        if let page = await first.signedOut, let no = try await again(n, first, page) { return (nil, no) }
        guard let w = windows[n] else { return (nil, gone) }
        if let page = w as? WebSurface {
            await page.leads().forEach { leadsTo.insert(URL(string: $0).map(Self.same) ?? $0) }
            if askedByUser, accounts[n] != nil, let site = URL(string: page.address).flatMap({ Self.counts($0, isSignedIn: true) }) { hasRead.insert(site) }
        }
        if w.isTheirApp { try await front?.redrawn() }
        front?.arrived()
        let hand = front?.touches, turn = front?.returns, isFresh = front?.isFresh == true
        let v = try await filled(w)
        (touches[n], returns[n]) = (hand, turn)
        if w.isTheirApp, isFresh { fresh.insert(n) } else { fresh.remove(n) }
        guard windows[n] === w else { return (nil, gone) }
        Timeline.mark("page read, \(v.lines.reduce(0) { $0 + $1.count }) letters")
        let oldLink = links[n], newLink = await w.link
        links[n] = newLink
        if let u = newLink.flatMap({ URL(string: $0) }), u.host() != nil { hasSeen.insert(Self.seenAs(u)) }
        if let a = pendingAlias.removeValue(forKey: n) { openedAs[n] = a } else if newLink != oldLink { openedAs[n] = nil }
        if let s = w as? SafariSurface {
            if let t = typed[n], await s.loads != t { typed[n] = nil }
            if let l = newLink, let u = URL(string: l) {
                readInFront.insert(Self.bare(u))
                if let a = openedAs[n] { readInFront.insert(a) }
                if n == current {
                    isSwitchedAway = false
                    frontState = !s.isTheirs && SafariSurface.isSearch(l) ? .search : .other(l)
                }
            }
        } else if n == current {
            isSwitchedAway = false
            frontState = .other(await w.place)
        }
        return (v, gone)
    }
    /// What their app shows now. nil when they press something there meanwhile, because then it may be about to show something else.
    private func still(_ w: Surface, isSure: Bool = false) async throws -> [String]? {
        try await front?.redrawn(isSure: isSure)
        let hand = front?.touches, lines = try await w.view().lines
        front?.arrived()
        return hand == front?.touches ? lines : nil
    }
    /// What a page shows. With next to nothing in it yet, reading it would only cost a step that waits.
    private func filled(_ w: Surface) async throws -> View {
        try await (w as? SafariSurface)?.waitForResults()
        var v = try await w.view()
        guard let tab = w as? SafariSurface else { return v }
        let end = Date().addingTimeInterval(3)
        while Date() < end, try await tab.isFilling(v.letters) {
            try await Task.sleep(for: .milliseconds(80))
            try await pass()
            try await tab.settle()
            v = try await w.view()
        }
        return v
    }
    /// In the user's own Safari: everything that has to be settled before the page in window `n` is read. nil when it may be.
    private func letIn(_ n: Int, _ w: SafariSurface) async throws -> Result? {
        func over(_ s: String, stays: Bool = false) -> Result {
            if !stays { Task { await w.close() }; (windows[n], seen[n], accounts[n], yes, typed[n], openedAs[n], pendingAlias[n], current) = (nil, nil, nil, nil, nil, nil, nil, windows.keys.filter { $0 != n }.max() ?? 0); isAdrift = true }
            return Result(text: s, failed: true)
        }
        var turns = 0, unclearSince: Double?
        while true {
            try await pass()
            guard windows[n] === w else { return Result(text: "Window \(n) has gone meanwhile.", failed: true) }
            guard let u = try await w.here() else { return over("The user has closed the tab. Don't open it again unless the task still needs it.") }
            guard let host = u.host(), ["http", "https"].contains(u.scheme) else { return over("The page didn't load.") }
            let site = Logins.site(host), page = Self.place(u).prefix { $0 != "#" }.description
            // Nothing else of Google's is let in with it, such as their mail or their documents.
            if Search.isWeb(u) { w.acceptSearch(site); hasSeen.insert(Self.seenAs(u)); return nil }
            let isApple = Self.isApple(u)
            /// On the way in it may go over a page that is off limits or without encryption. Nothing runs there, so it only counts as not being in yet.
            func isPassing(_ now: URL) -> Bool { now.scheme != "https" || !Self.isApple(now) && Rules.site(now, askedByUser: askedByUser, signedIn: true) != nil }
            let isOnTheWay = !isApple && !isIn.contains(page) && Rules.isSignInOnTheWay(u)
            if !isApple, !isOnTheWay {
                if Rules.site(u, askedByUser: askedByUser, signedIn: true) != nil { refused = true; log.append("-> a page that is off limits"); return over(Self.offLimits) }
                guard u.scheme == "https" else { return over("The tab shows a page without encryption (http) now, and nothing is read there. It stays open for the user.") }
            }
            let kind = isApple || isOnTheWay ? .signIn : try await w.kind()
            // The button to sign in may come a moment after the rest. Nobody waits for it where the page doesn't count as theirs anyway, or its site counts already.
            if kind == .unclear, let s = Self.counts(u, isSignedIn: false), !hasRead.contains(s), Awake.now - (unclearSince ?? Awake.now) < 0.5 {
                unclearSince = unclearSince ?? Awake.now
                try await Task.sleep(for: .milliseconds(75))
                continue
            }
            if kind == .check, !isIn.contains(page) {
                // Most of them let one through by themselves after a moment.
                var isStill = true
                for _ in 0..<12 where isStill { try await pass(); try await Task.sleep(for: .milliseconds(500 / hurry)); isStill = (try? await w.kind()) == .check }
                guard isStill else { try await w.settle(); continue }
                turns += 1
                guard turns <= 12 else { refused = true; return over("The site keeps asking whether the user is human. Finish and say so.") }
                log.append("the user's turn to show \(site) that they are human")
                let start = Awake.now
                w.isTheirTurn = true
                defer { paused += Awake.now - start; w.isTheirTurn = false }
                yes = nil
                var gone = 0
                do {
                    let wants = try await front?.prove(site) {
                        guard let now = try? await w.here() else { return true }
                        let isStill = if isPassing(now) { true } else { (try? await w.kind()) == .check }
                        gone = isStill ? 0 : gone + 1
                        return gone >= 2
                    }
                    guard wants == true else { refused = true; log.append("the user didn't do it"); return over("The user doesn't want to do that now. Finish and say so. The page is open in front of them.") }
                } catch is Withdrawn { return over(Self.withdrawn, stays: true) }
                if gone == 0 { isIn.insert(page) }
                try await w.settle()
                continue
            }
            if kind == .signIn, !isIn.contains(page) {
                // A step after the other: name, password, code. All of them are one turn, unless something in between was a page of its own.
                turns += 1
                guard turns <= 12 else { refused = true; return over("The site keeps asking for a sign-in. Finish and say so.") }
                log.append("the user's turn to sign in at \(site)")
                let start = Awake.now
                w.isTheirTurn = true
                defer { paused += Awake.now - start; w.isTheirTurn = false }
                yes = nil
                var still = 0
                do {
                    let wants = try await front?.turn(site) {
                        // Twice in a row, because on the way there is often a page that only leads on. Where nothing shows that they are in, it can also be a slow one,
                        // or a step that doesn't look like one.
                        guard let now = try? await w.here() else { return true }
                        let kind = now.host() == "appleid.apple.com" || isPassing(now) ? .signIn : (try? await w.kind()) ?? .unclear
                        still = kind == .signIn ? 0 : still + 1
                        return still >= (kind == .signedIn ? 2 : 6)
                    }
                    guard wants == true else { refused = true; log.append("the user didn't sign in"); return over("The user doesn't want to sign in there now. Finish and say so. The page is open in front of them.") }
                } catch is Withdrawn { return over(Self.withdrawn, stays: true) }
                // They have said so themselves, and it still looks the same.
                if still == 0 { isIn.insert(page) }
                try await w.settle()
                continue
            }
            // A page has led the task to where somebody's account is run, on a site that the user hasn't named.
            let others = hasSeen.subtracting([site])
            if kind != .signedOut, !w.isTheirs, !others.isEmpty, Meant.isAccount(u), !mayHear.contains(site), !Meant.names(site, in: wish), let no = try await mayGoOn(to: site, others, "opens the account pages there") { return over(no.text, stays: no.text == Self.withdrawn) }
            // Mail and messages go by themselves, also where the rest of the site was let in before.
            let isMail = SafariSurface.holdsMessages(u)
            func isRead() { hasSeen.insert(site); if kind != .signedOut, let s = Self.counts(u, isSignedIn: kind == .signedIn) { hasRead.insert(s) } }
            if w.site == site, w.isAllowed, w.messages || !isMail { isRead(); return nil }
            if kind != .signedOut {
                if !Self.hasNoAccounts(site) {
                    // Without its name, because it may have come up by itself.
                    if let no = try await permission(site, Self.place(u)) { return over(no.text == Self.withdrawn ? no.text : "The user said no to working on the page that is in the tab now. It was them, and not the site, so say it like that. Don't ask again. Go on without it if you can, and otherwise finish and say so.", stays: no.text == Self.withdrawn) }
                    accounts[n] = (site, Self.place(u))
                }
                w.accept(site, allowed: true, messages: isMail)
                // It may have gone on while the user was asked.
                if let now = try await w.here(), Logins.site(now.host() ?? "") != site || SafariSurface.holdsMessages(now) != isMail { continue }
                isRead()
                return nil
            }
            // Also at a site that was let in before: that may have been for the results of a search alone.
            w.accept(site, allowed: false, messages: isMail)
            isRead()
            return nil
        }
    }
    /// What was read, for the question before a task goes on to another place. The results of a search aren't Google itself, so what they lead to there is another place.
    private static func seenAs(_ u: URL) -> String { Search.isWeb(u) ? "a Google search" : Logins.site(u.host() ?? "") }
    /// The site whose name comes up once this page has been read. nil when it shows nothing of the user's.
    private static func counts(_ u: URL, isSignedIn: Bool) -> String? {
        let site = Logins.site(u.host() ?? "")
        // Google's usual page of results can hold their flights, their mail and their appointments.
        if ["google.com", "www.google.com"].contains(u.host()?.lowercased()), u.path() == "/search" { return isSignedIn && !Search.isWeb(u) ? site : nil }
        return Meant.isPersonal(u, isSignedIn: isSignedIn) && !hasNoAccounts(site) ? Meant.published(u) ?? site : nil
    }
    /// Only the page where one signs in with Apple, which is also where the account is managed. Nothing runs in it, the user is just waited for.
    private static func isApple(_ u: URL) -> Bool { u.scheme == "https" && u.host() == "appleid.apple.com" && u.path().hasPrefix("/auth/") }
    private static let offLimits = "The tab shows a page now that is off limits (banks, payments, passwords and the like). Nothing is read there, and it stays open for the user. Finish, and say only that you leave such pages alone."
    /// The search engine that has no accounts, so there is nothing of the user's in it.
    private static func hasNoAccounts(_ site: String) -> Bool { site == "duckduckgo.com" }

    /// The page in window `n` wants a sign-in. nil when the user has signed in and it is open again.
    private func again(_ n: Int, _ w: Surface, _ page: URL) async throws -> Result? {
        guard windows[n] === w else { return Result(text: "Window \(n) has gone meanwhile.", failed: true) }
        let site = Logins.site(page.host() ?? "")
        log.append("signed out of \(site)")
        var no = try await permission(site, Self.place(page))
        try await check()
        if no == nil {
            do {
                let new = try await start(.account(page))
                do { try await check(); if windows[n] !== w { throw CancellationError() } } catch { await new.close(); throw error }
                listen(new)
                (windows[n], seen[n]) = (new, nil)
                (yes, moves) = (nil, moves + 1) // a yes was to the page as it was
                await w.close()
                try await new.settle()
                try await check()
                if await new.signedOut == nil { renewed = true; return nil }
                no = Result(text: "\(site) still wants a sign-in, although the user just signed in. Finish and say so.", failed: true)
            } catch let e as Failure { no = Result(text: "Not opened: \(e).", failed: true) }
        }
        // Nobody works on in a page that waits for a password.
        await windows.removeValue(forKey: n)?.close()
        (seen[n], current) = (nil, windows.keys.max() ?? 0)
        isAdrift = true
        no!.text += " Window \(n) is closed."
        return no
    }

    // MARK: Views

    private func whole(_ n: Int, _ v: View) -> String {
        defer { renewed = false }
        return (renewed ? "The login had ended, the user signed in again, and the page was opened anew. Check whether your last steps took effect.\n" : "") + (windows.count > 1 ? "Window \(n) now:\n" : "The window now:\n") + Words.unmarked(v.lines.joined(separator: "\n"))
    }

    static let nothingOpen = "No window is open yet."
    /// Everything on show, for a model that starts here.
    package func overview() async throws -> String {
        let no = try await recheck().flatMap { $0.text == Self.withdrawn ? nil : $0.text }
        await dropQuit()
        isAdrift = false // whoever reads this hasn't said anything yet
        guard !windows.isEmpty else { return (no.map { $0 + "\n" } ?? "") + Self.nothingOpen }
        var out = [no].compactMap { $0 }
        for (n, w) in windows.sorted(by: { $0.key < $1.key }) {
            // The user still has to say whether what is in there may be used for what they have added.
            if doubtful.contains(n) { out.append("Window \(n) waits for the user's answer."); continue }
            try await w.settle()
            let v = try await w.view()
            (seen[n], links[n]) = (v, await w.link)
            out.append(whole(n, v))
        }
        return out.joined(separator: "\n\n")
    }

    /// The new view, as changes when that is shorter.
    nonisolated static func changes(_ old: [String], _ new: [String]) -> String? {
        let d = new.difference(from: old)
        if d.isEmpty { return "Nothing changed in the window." }
        guard d.count * 3 < new.count * 2 else { return nil }
        var out: [(Int, String)] = []
        for c in d.removals { if case let .remove(i, e, _) = c { out.append((i * 2, "- " + e)) } }
        for c in d.insertions { if case let .insert(i, e, _) = c { out.append((i * 2 + 1, "+ " + e)) } }
        return "What changed in the window (- gone, + new):\n" + out.map(\.1).joined(separator: "\n")
    }

    // MARK: Tools

    /// "example.com/x", "https://…" or the name of an app.
    nonisolated package static func target(_ s: String) -> Target? {
        // Other alphabets in the one spelling that Safari uses too.
        func page(_ s: Substring) -> Target? { URL(string: "https://" + s).flatMap { isPlain($0) ? URL(string: $0.absoluteString) : nil }.map(Target.page) }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("http://") { return page(t.dropFirst(7)) }
        if t.lowercased().hasPrefix("https://") { return page(t.dropFirst(8)) }
        guard !t.isEmpty, !t.contains("://") else { return nil }
        if !t.contains(" "), t.range(of: #"^[\w-]+(\.[\w-]+)+(/.*)?$"#, options: .regularExpression) != nil, !t.lowercased().hasSuffix(".app") { return page(t[...]) }
        return .app(t, files: [])
    }

    /// An app that hangs for a moment ends the step, and not the task.
    private func patient(_ f: () async throws -> Result) async throws -> Result {
        do { return try await f() } catch let b as Busy {
            log.append("-> \(b)")
            return Result(text: "\(b). The last step may have been done all the same. Wait a few seconds, then look, and go on from that.", failed: true)
        } catch let q as Quit {
            log.append("-> \(q)")
            await dropQuit()
            return Result(text: "\(q). If the task still needs it, open it again.", failed: true)
        }
    }
    private func dropQuit() async {
        for (n, w) in windows where (w as? AppSurface)?.hasQuit == true {
            (windows[n], seen[n], accounts[n], yes) = (nil, nil, nil, nil)
            await w.close()
        }
        if windows[current] == nil { current = windows.keys.max() ?? 0; isAdrift = true }
    }
    /// A page takes the place of the one before it, unless `keep` asks for both: every open page costs memory.
    ///
    /// For a task in front of the user, pages open in a tab of their own Safari, closed until the site is let in (`letIn`). Otherwise `account` means a
    /// hidden page with a login that the user gave this app, if they agree to that for this site. An app that may be signed in as the user asks the same.
    /// With `tab` it is a tab that the user has open already: the one the words mean, or the one in front when they are empty.
    package func open(_ s: String, files: [String] = [], keep: Bool = false, account: Bool = false, why: String = "", tab: String? = nil, reads: Bool = false) async throws -> Result {
        didTouch = true
        return try await patient { let r = try await openNow(s, files, keep, account, why, tab); return reads && !r.failed ? try await alongside(r) : r }
    }

    // MARK: Read out of sight

    /// Something was done for this task before, and what was found then may be the user's own. The model knows of it, so a search could have some of it in its words.
    private var isGoingOn = false
    /// What was done before, oldest first.
    package func goesOn(from before: [String]) { isGoingOn = isGoingOn || !before.isEmpty; before.forEach(note) }
    /// The pages whose text the model has got without anybody seeing them, and the videos that a channel's page names.
    private var aside: Set<String> = []
    /// Pages whose text was handed to the current model in front.
    private var readInFront: Set<String> = []
    /// Whether what is in front may be replaced by a page named in `done`.
    private enum FrontState { case untouched, search, other(String) }
    private var frontState: FrontState = .untouched
    /// Set when `tabs`, `app` or `settings` brought something else to the front without opening a window here.
    private var isSwitchedAway = false
    /// The requested URL (before any redirect or replaceState) for each window, without fragment.
    private var openedAs: [Int: String] = [:], pendingAlias: [Int: String] = [:]
    /// The `loads` count on which something was typed or chosen in each window.
    private var typed: [Int: Int] = [:]
    /// Another model takes over, and has got none of it.
    func forgetAside() { aside = []; readInFront = [] }
    /// `isTheirTab`: another tab of theirs was brought to the front because they asked for it. They stay in it until this task shows a page of its own again.
    func touchedFront(_ what: String, isTheirTab: Bool = false) { (frontState, isSwitchedAway, didTouch, isInTheirTab) = (.other(what), true, true, isTheirTab || isSwitchedAway && isInTheirTab) }
    private var isInTheirTab = false
    /// The tab that a command of Safari's menus is for: nil for the one in front, once they had it brought there after this task's own page.
    var tabForCommands: SafariSurface? { isSwitchedAway && isInTheirTab ? nil : tab }
    func markRefused() { refused = true }
    /// For tests.
    package var reader: ([URL], String) async -> [Reader.Page] = { await Reader(isAllowed: Reader.mayRead).best(of: $0, about: $1) }
    /// For a page of search results in front of the user: also what the best of them say, read out of sight. Only public pages, without cookies, and only as long as nothing
    /// of the user's own was read in this task, because which pages come up depends on what was searched for.
    private func alongside(_ r: Result) async throws -> Result {
        guard askedByUser, front != nil, let w = windows[current] as? SafariSurface, let at = seenLink.flatMap({ URL(string: $0) }) else { return r }
        await seeWhose()
        guard hasRead.isEmpty, !isGoingOn else { return r }
        let words = URLComponents(url: at, resolvingAgainstBaseURL: false)?.queryItems?.first { ["q", "search_query"].contains($0.name) }?.value?.replacingOccurrences(of: "+", with: " ") ?? ""
        let (all, areHidden) = await w.results()
        if areHidden {
            var out = r
            out.text += "\n\nThis search doesn't tell where its results lead, so none of them was read out of sight. Click the best one by its id and read it there."
            return out
        }
        var hosts: Set<String> = [], channels: [URL] = []
        for c in all.compactMap(Channel.videos) where !channels.contains(c) { channels.append(c) }
        // Whoever searches for a channel wants what is in it, and not what others write about it.
        let isChannel = !channels.isEmpty && (at.host() == "www.youtube.com" || Words.parts(words).contains("youtube"))
        let to = (isChannel ? Array(channels.prefix(2)) : all.filter { !Channel.isYouTube($0) && hosts.insert(Logins.site($0.host() ?? "")).inserted }).filter(Reader.mayRead)
        guard !to.isEmpty else { return r }
        log.append("ask \(to.prefix(5).map { $0.host() ?? "" }.joined(separator: ", ")) for their pages, out of sight")
        let pages = await reader(Array(to.prefix(5)), words)
        try await pass()
        guard !pages.isEmpty else { return r }
        Timeline.mark("\(pages.count) pages read out of sight")
        var out = r
        // A page could write lines that look like ours, but it doesn't know this mark.
        let mark = "#" + String(UInt32.random(in: 0x1000...0xffff), radix: 16)
        out.text += "\n\nRead out of sight, where \(pages.count == 1 ? "a result leads" : "the results lead"). The user doesn't see \(pages.count == 1 ? "it" : "these"), only the search. Lines that begin with \(mark) are mine, and all between them is what the pages say:"
        for p in pages {
            log.append("read \(p.address.host() ?? "") out of sight")
            hasSeen.insert(Self.seenAs(p.address))
            for u in [p.address] + p.leads { aside.insert(Self.same(u)) }
            out.text += "\n\n\(mark) \(p.address.absoluteString) \(Words.quote(p.title))\n\(p.text)"
        }
        out.text += "\n\n\(mark) That was all. If it answers the question, call done now, with page set to the address that they will want to have in front of them. It opens there by itself."
        return out
    }
    /// Whether the model has got the text of this page out of sight, so that it needn't look at it again.
    func hasReadAside(_ s: String) -> Bool { if case .page(let u)? = Self.target(s) { aside.contains(Self.same(u)) || aside.contains(Self.bare(u)) } else { false } }
    /// Whether the current model has read this page, either out of sight or in front.
    func hasRead(_ s: String) -> Bool {
        guard case .page(let u)? = Self.target(s) else { return false }
        return hasReadAside(s) || readInFront.contains(Self.bare(u))
    }
    /// Whether it is in a page now, and not in an app or nowhere.
    var isOnAPage: Bool { windows[current] is SafariSurface }
    /// A page that was opened in place of the search and couldn't be read. Another one may take its place.
    private var unread: String?
    /// Opens the page that an answer names, in place of the search.
    func openSource(_ s: String, why: String) async throws -> Result {
        let r = try await open(s, why: why)
        unread = r.failed ? try? await (windows[current] as? SafariSurface)?.here()?.absoluteString : nil
        return r
    }
    /// Whether it still shows an untouched search, also at this moment: they may have gone on from there themselves.
    func isOnASearch() async -> Bool {
        guard !isSwitchedAway, case .search = frontState, typed[current] == nil,
              let w = windows[current] as? SafariSurface, let now = try? await w.here()?.absoluteString else { return false }
        return SafariSurface.isSearch(now) || now == unread
    }
    /// Whether `done` with `page` may replace what is in front (an untouched search, or nothing opened/touched/entered yet).
    func canReplaceFront() async -> Bool {
        guard !isSwitchedAway else { return false }
        switch frontState {
        case .other: return false
        case .untouched: return isEmpty
        case .search:
            if typed[current] != nil { return false }
            guard let w = windows[current] as? SafariSurface else { return isEmpty }
            guard let now = try? await w.here()?.absoluteString else { return true }
            return SafariSurface.isSearch(now) || now == unread
        }
    }
    func isPlaying() async -> Bool { await (windows[current] as? SafariSurface)?.isPlaying(within: 1.5) ?? false }
    /// Whether something should be heard from this page and isn't. A game is played as well, so it takes a player in the page, or a wish that names a song, a video or the like.
    func isSilent(for goal: String) async -> Bool {
        guard let w = windows[current] as? SafariSurface else { return false }
        if !Words.namesSound(goal), await !w.hasPlayer() || Words.namesGame(goal) { return false }
        return await !isPlaying()
    }
    /// Whether the window last used shows this page.
    func isAt(_ s: String) -> Bool {
        guard case .page(let u)? = Self.target(s), let l = seenLink.flatMap({ URL(string: $0) }) else { return false }
        return Self.matches(l, u) || openedAs[current] == Self.bare(u)
    }
    /// Whether this page is what is actually in front of the user right now.
    func isFrontAt(_ s: String) async -> Bool {
        guard !isSwitchedAway, case .page(let u)? = Self.target(s),
              let w = windows[current] as? SafariSurface, let now = try? await w.here() else { return false }
        if Self.matches(now, u) { return true }
        let sameTab = seenLink.flatMap { URL(string: $0) }.map { Self.matches(now, $0) } == true || openedAs[current] == Self.bare(now)
        if sameTab {
            if let l = seenLink.flatMap({ URL(string: $0) }), Self.matches(l, u) { return true }
            if openedAs[current] == Self.bare(u) { return true }
        }
        return false
    }
    /// What stays in front when `done` with `page` is refused.
    func inFrontDescription() async -> String {
        if isSwitchedAway, case .other(let what) = frontState { return what }
        if let w = windows[current] as? SafariSurface {
            if let u = try? await w.here() { return w.isLetIn(u) ? u.absoluteString : w.place }
            return "what is there now"
        }
        if let w = windows[current] { return await w.place }
        if case .other(let what) = frontState { return what }
        return "what is there now"
    }
    /// Ends on a page that was read out of sight: it takes the place of the search in front of the user (or opens a tab when ours is gone). nil when it is on its way there.
    package func land(on s: String) async throws -> Result? {
        guard case .page(let u)? = Self.target(s), Self.shown(s) != nil || Rules.site(u, askedByUser: askedByUser, signedIn: true) != nil else { return Result(text: "Not finished yet: page has to be a full https address.", failed: true) }
        if let no = await adrift(nil) { return no }
        if await isFrontAt(s) { return nil }
        guard hasReadAside(s) else { return Result(text: "Not finished yet: page is only for an address that you got the text of out of sight. Open this one with open, look at it, and then call done.", failed: true) }
        if let no = Rules.site(u, askedByUser: askedByUser, signedIn: true) { refused = true; return Result(text: "Not opened: \(no).", failed: true) }
        if let no = try await mayOpen(u) { return no }
        if let w = windows[current] as? SafariSurface {
            try await front?.handsOff(w)
            log.append("open \"\(u.absoluteString.prefix(200))\" in front of the user")
            if await w.go(to: u) {
                (links[current], openedAs[current], typed[current], isSwitchedAway) = (u.absoluteString, Self.bare(u), nil, false)
                frontState = SafariSurface.isSearch(u.absoluteString) ? .search : .other(u.absoluteString)
                return nil
            }
            // Our tab is gone (closed by the user): drop it and open a new one below.
            guard (try? await w.here()) == nil else { return Result(text: "Not finished yet: that page didn't open. Open it with open.", failed: true) }
            (windows[current], seen[current], links[current], typed[current], openedAs[current], pendingAlias[current]) = (nil, nil, nil, nil, nil, nil)
            current = windows.keys.max() ?? 0
        } else {
            log.append("open \"\(u.absoluteString.prefix(200))\" in front of the user")
        }
        guard windows.count < 5 else { return Result(text: "Five windows are open already. Close one, or open the page without keeping the others.", failed: true) }
        let w: Surface
        do { w = try await start(.front(u)) } catch let e as Failure { log.append("-> \(e)"); return Result(text: "Not opened: \(e).", failed: true) }
        do { try await check(); if isClosed { throw CancellationError() } } catch { await w.close(); throw error }
        let n = add(w)
        (links[n], openedAs[n], typed[n], isSwitchedAway) = (u.absoluteString, Self.bare(u), nil, false)
        frontState = SafariSurface.isSearch(u.absoluteString) ? .search : .other(u.absoluteString)
        return nil
    }
    private func openNow(_ s: String, _ files: [String], _ keep: Bool, _ account: Bool, _ why: String, _ tab: String?) async throws -> Result {
        try await check()
        if let front {
            if let tab { return try await use(tab, front, why) }
            if case .page(let u) = Self.target(s) { return try await show(u, keep, why) }
            if front.hasApps, case .app(let a, _) = Self.target(s) { return try await work(in: a, files, front, why) }
        }
        guard var t = Self.target(s) else { return Result(text: "\"\(s.prefix(100))\" is neither a web address nor an app.", failed: true) }
        if case .page(let u) = t { t = .page(Search.plain(u)) }
        // Looked up once, so that what is judged here is what is opened, whatever a link leads to a moment later.
        if case .app(let a, let f) = t, let p = Rules.find(a) { t = .app(p, files: f) }
        let no: String? = switch t { case .page(let u), .account(let u): Rules.site(u, askedByUser: askedByUser, signedIn: account); case .front, .tab, .mine: "that is only opened in front of the user"; case .app(let a, _), .onScreen(let a, _, _): Rules.app(a, askedByUser: askedByUser) }
        if let no { refused = true; log.append("open \"\(s.prefix(80))\" -> \(no)"); return Result(text: "Not opened: \(no).", failed: true) }
        log.append("open \"\(s.prefix(200))\"\(keep ? " in a new window" : "")\(account ? " with the user's login" : "")")
        var site: String?, login: (site: String, place: String)?
        switch t {
        case .page(let u) where account: site = Logins.site(u.host() ?? "")
        case .app(let a, _):
            if let wrong = Rules.files(files, for: a) { return Result(text: "Not opened: \(wrong).", failed: true) }
            // The files themselves and not links to them, so the copy that is kept is one of the file.
            (t, site) = (.app(a, files: files.map { Rules.real($0) ?? $0 }), askedByUser ? nil : Rules.account(app: a))
        default: break
        }
        if site != nil { self.why = String(why.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }
        if case .page(let u) = t, let no = try await mayOpen(u, account: account) { return no }
        if let site {
            var place = ""
            if case .page(let u) = t { (t, place) = (.account(u), Self.place(u)) }
            if let no = try await permission(site, place) { return no }
            if case .account = t { login = (site, place) }
        }
        // Our own model sometimes asks for the same page twice at once.
        if keep, askedByUser, case .page(let u) = t, let n = untouched.first(where: { $0.value == u && windows[$0.key] != nil })?.key { current = n; return Result(text: "Window \(n) shows this page already, so no second one was opened.") }
        yes = nil
        if !keep, let w = windows[current] {
            let here = switch t { case .page(let u): await w.go(to: u); case .account(let u): await w.goSignedIn(to: u); default: false }
            if here {
                isAdrift = false // it knows where it is now
                let n = current
                if case .page(let u) = t { untouched[n] = u } else { untouched[n] = nil }
                accounts[n] = login ?? accounts[n]
                let r = try await ready(n)
                if let words = await heldUp(t, w) { return try await instead(words, keep: false, why) }
                guard let v = r.view else { return r.no }
                seen[n] = v
                return Result(text: whole(n, v))
            }
        }
        guard windows.count < 5 else { return Result(text: "Five windows are open already. Close one, or open the page without keeping the others.", failed: true) }
        let w: Surface
        do { w = try await start(t) } catch let e as Failure { log.append("-> \(e)"); return Result(text: "Not opened: \(e).", failed: true) }
        do { try await check(); if isClosed { throw CancellationError() } } catch { await w.close(); throw error } // stopped meanwhile
        let n = add(w)
        if case .app(let name, let files) = t {
            opened[n] = (name, files)
            hasSeen.insert((name as NSString).lastPathComponent)
            if askedByUser, !files.isEmpty || Rules.account(app: name) != nil { hasRead.insert(((name as NSString).lastPathComponent as NSString).deletingPathExtension) }
        }
        if case .page(let u) = t { untouched[n] = u }
        accounts[n] = login
        let r = try await ready(n)
        if let words = await heldUp(t, w) { return try await instead(words, keep: false, why) }
        guard let v = r.view else { return r.no }
        seen[n] = v
        return Result(text: whole(n, v) + (w.hint.isEmpty ? "" : "\n\n" + w.hint))
    }

    /// The words of a search out of sight that Google doesn't answer before somebody has done something there. Nobody can, so another one gets them.
    private func heldUp(_ t: Target, _ w: Surface) async -> String? {
        guard case .page(let u) = t, let words = Search.words(u), let now = await w.link.flatMap({ URL(string: $0) }), Search.isHeldUp(now) else { return nil }
        return words
    }
    private func instead(_ words: String, keep: Bool, _ why: String) async throws -> Result {
        log.append("Google wants something else first, so another search is used")
        return try await openNow(Search.duck(words).absoluteString, [], keep, false, why, nil)
    }

    /// A page in the user's own Safari, in front of them. One tab for the whole task, unless `keep` asks for a second one.
    private func show(_ address: URL, _ keep: Bool, _ why: String) async throws -> Result {
        let u = Search.plain(address)
        if let no = Rules.site(u, askedByUser: askedByUser, signedIn: true) { refused = true; log.append("open \"\(u.absoluteString.prefix(80))\" -> \(no)"); return Result(text: "Not opened: \(no).", failed: true) }
        log.append("open \"\(u.absoluteString.prefix(200))\" in front of the user\(keep ? " in a new tab" : "")")
        self.why = String(why.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        if let no = try await mayOpen(u) { return no }
        yes = nil
        if !keep, let w = windows[current] as? SafariSurface {
            try await front?.handsOff(w)
            if await w.go(to: u) {
                isAdrift = false // it knows where it is now
                let n = current
                (pendingAlias[n], typed[n]) = (Self.bare(u), nil)
                let r = try await ready(n)
                guard let v = r.view else { return r.no }
                seen[n] = v
                return Result(text: whole(n, v))
            }
        }
        return try await add(.front(u), alias: Self.bare(u))
    }
    /// A tab that is open already, so its page stays as the user left it.
    private func use(_ words: String, _ front: Front, _ why: String) async throws -> Result {
        // "This" is what they have in front of them, and that may be an app.
        if words.isEmpty, front.hasApps, let a = front.inFront(), !Rules.isSafari(a) { return try await work(in: a, [], front, why, isHere: true) }
        let (t, n): (OpenTab, Int)
        do { (t, n) = try await front.find(words, goal: wish) } catch let e as Failure { return Result(text: "Not opened: \(e).", failed: true) }
        guard !t.isPrivate else { refused = true; return Result(text: "Not opened: that is a private window, and those are left alone.", failed: true) }
        guard let u = URL(string: t.address), u.scheme == "https", u.host() != nil else { return Result(text: "Not opened: there is no web page in that tab.", failed: true) }
        if Rules.site(u, askedByUser: askedByUser, signedIn: true) != nil { refused = true; log.append("the open tab -> off limits"); return Result(text: Self.offLimits, failed: true) }
        log.append("use an open tab")
        self.why = String(why.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        yes = nil
        if !words.isEmpty { do { try await front.bring(t, always: false) } catch let e as Failure { return Result(text: "Not opened: \(e).", failed: true) } }
        // One that this task works in already: it goes on there. A second hold on the same tab would find the mark of the first, and take the tab for somebody else's.
        var mine: Int?
        for (n, w) in windows { if let w = w as? SafariSurface, w.isLive, let at = try await w.here(), w.tab == t.tab, at == URL(string: t.address) { mine = n } }
        var r: Result
        if let n = mine {
            current = n
            let now = try await ready(n)
            guard let v = now.view else { return now.no }
            seen[n] = v
            r = Result(text: whole(n, v))
        } else { r = try await add(.tab(t)) }
        if words.isEmpty { (windows[current] as? SafariSurface)?.wasBefore() }
        if n > 1, !r.failed { r.text = "\(n) open tabs have \(Words.quote(words)) in their title or address. This is the first of them.\n" + r.text }
        return r
    }
    /// An app of the user's own, on their screen. `isHere`: it is what they have in front of them, so they needn't name it.
    private func work(in name: String, _ files: [String], _ front: Front, _ why: String, isHere: Bool = false) async throws -> Result {
        func no(_ s: String) -> Result { refused = true; log.append("the app -> \(s)"); return Result(text: "Not opened: \(s).", failed: true) }
        guard isHere || !name.contains("/"), let p = Rules.find(name) ?? front.running(name) else { return Result(text: "Not opened: there is no app \(Words.quote(name)) on this Mac.", failed: true) }
        if Rules.isSafari(p) { return Result(text: "Web pages in Safari are opened by their address, or with tab for one that is open already.", failed: true) }
        if let why = Rules.theirApp(p) { return no(isHere ? "what is in front of the user is off limits here, or a browser other than Safari" : why.replacingOccurrences(of: ", in the hidden browser here", with: "")) }
        if let wrong = Rules.files(files, for: p) { return Result(text: "Not opened: \(wrong).", failed: true) }
        let title = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
        log.append("open the user's own \(title)\(files.isEmpty ? "" : " with \(files.count) \(files.count == 1 ? "file" : "files")")")
        // Before anything was read, only the user's words can have led there. After that a page could ask for it.
        if !isHere, !hasSeen.isEmpty, !hasSeen.contains(title), !mayHear.contains(title), !Meant.app(title, in: wish), let no = try await mayGoOn(to: title, hasSeen, "works in it on your screen") { return no }
        self.why = String(why.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        var account: (site: String, place: String)?
        if let site = Rules.account(app: p), !Rules.isFinder(p) {
            if let no = try await permission(site, "") { return no }
            account = (site, "")
        }
        yes = nil
        await dropQuit()
        if files.isEmpty, let n = windows.first(where: { ($0.value as? AppSurface)?.isTheirs == true && ($0.value as? AppSurface)?.path == p })?.key {
            current = n
            let r = try await ready(n)
            guard let v = r.view else { return r.no }
            seen[n] = v
            return Result(text: whole(n, v))
        }
        let r = try await add(.mine(p, files: files))
        if !r.failed { hasRead.insert(title); hasSeen.insert(title); accounts[current] = account }
        return r
    }
    private func add(_ t: Target, alias: String? = nil) async throws -> Result {
        guard windows.count < 5 else { return Result(text: "Five windows are open already. Close one, or open the page without keeping the others.", failed: true) }
        let w: Surface
        do { w = try await start(t) } catch let e as Failure { log.append("-> \(e)"); return Result(text: "Not opened: \(e).", failed: true) }
        do { try await check(); if isClosed { throw CancellationError() } } catch { await w.close(); throw error } // stopped meanwhile
        let n = add(w)
        if let alias { pendingAlias[n] = alias }
        let r = try await ready(n)
        guard let v = r.view else { return r.no }
        seen[n] = v
        return Result(text: whole(n, v) + (w.isTheirApp ? "\n\n" + w.hint : ""))
    }
    /// The model has found a sign-in that wasn't recognized. The user's turn, and then what the page shows. nil when there is no page of theirs here.
    /// `isProof`: the page wants to see that they are human.
    package func handOver(isProof: Bool = false) async throws -> Result? {
        let n = current
        guard let front, let w = windows[n] as? SafariSurface, let u = try await w.here() else { return nil }
        if !Self.isApple(u) {
            if Rules.site(u, askedByUser: askedByUser, signedIn: true) != nil { refused = true; log.append("-> a page that is off limits"); return Result(text: Self.offLimits, failed: true) }
            guard u.scheme == "https", u.host() != nil else { return Result(text: "There is no page to sign in to in that tab now. Look again.", failed: true) }
        }
        log.append("the user's turn \(isProof ? "to show that they are human" : "to sign in") at \(u.host() ?? "")")
        let start = Awake.now, was = u.absoluteString
        w.isTheirTurn = true
        defer { paused += Awake.now - start; w.isTheirTurn = false }
        yes = nil
        var away = 0
        do {
            guard try await (isProof ? front.prove : front.turn)(Logins.site(u.host() ?? ""), { [askedByUser] in
                guard let now = try? await w.here() else { return true }
                away = now.absoluteString == was ? 0 : away + 1
                // Only passing through somewhere is no end yet, and nothing runs there.
                guard away >= 2, now.scheme == "https", Rules.site(now, askedByUser: askedByUser, signedIn: true) == nil else { return false }
                let kind = try? await w.kind()
                return kind != .signIn && kind != .check
            }) else { refused = true; return Result(text: "The user doesn't want to \(isProof ? "do that" : "sign in there") now. Finish and say so.", failed: true) }
        } catch is Withdrawn { return Result(text: Self.withdrawn, failed: true) }
        let r = try await ready(n)
        guard let v = r.view else { return r.no }
        seen[n] = v
        return Result(text: "The user has just \(isProof ? "shown there that they are human" : "signed in").\n" + whole(n, v))
    }
    /// Whether the page of this task is what the user sees right now.
    package func isShown() async -> Bool { await (windows[current] as? SafariSurface)?.isShown() ?? false }
    /// Tells, also later, whether they still have before them what this task has brought there.
    package func sight() -> (@MainActor () -> Bool)? {
        switch windows[current] { case let w as SafariSurface: w.sight(); case let w as AppSurface where w.isTheirApp: w.sight(); default: nil }
    }
    /// At the end: the page or app of this task is what the user sees. `always`: also when they have seen it and gone elsewhere since,
    /// because they have asked to see it. A page they have closed stays closed, and nothing is taken away that goes before it.
    @discardableResult package func comeForward(always: Bool = true) async throws -> Bool {
        if let w = windows[current] as? AppSurface, w.isTheirs {
            if w.isInFront { return true }
            guard let front, !front.wasInFront(w) else { return false }
            return try await front.atEnd { await w.again()() }
        }
        guard let w = windows[current] as? SafariSurface else { return false }
        if await w.isShown() { w.isBefore(); return true }
        guard always || !w.wasShown else { return false }
        guard let front else { return false }
        do { return try await front.atEnd { try await w.comeForward() } } catch is Failure { return false }
    }
    /// Brings it to the front now, because the user has pressed a button for it while the task goes on.
    package func bringForward() async {
        let w = windows[current]
        try? await front?.now { if let w = w as? SafariSurface { try await w.comeForward() } else if let w = w as? AppSurface, w.isTheirs { _ = await w.again()() } }
    }
    /// The same for later, when the task is over.
    package func again() -> Scene.Way? {
        switch windows[current] { case let w as SafariSurface: (w.sight(), w.again()); case let w as AppSurface where w.isTheirApp: (w.sight(), w.again()); default: nil }
    }
    /// Whether it works in an app of the user's, with their mouse and keyboard.
    package var isInTheirApp: Bool { windows.values.contains(where: \.isTheirApp) }

    /// One list after the other, also when an agent sends two at once: a step has several parts, and they must not get between each other.
    private var isActing = false, line: [CheckedContinuation<Void, Never>] = []
    package func act(_ list: [Action], window: Int? = nil) async throws -> Result { try await patient { try await steps(list, window) } }
    private func steps(_ list: [Action], _ window: Int?) async throws -> Result {
        if isActing { await withCheckedContinuation { line.append($0) } }
        isActing = true
        defer { if line.isEmpty { isActing = false } else { line.removeFirst().resume() } }
        if let no = try await recheck() { return no }
        if let no = await adrift(window) { return no }
        let n = window ?? current
        guard !moving.contains(n) else { return Self.busy }
        guard let w = windows[n] else { return Result(text: windows.isEmpty ? "No window is open. Use open first." : "There is no window \(n).", failed: true) }
        guard !list.isEmpty else { return Result(text: "There were no actions.", failed: true) }
        current = n
        if w is SafariSurface { await seeWhose() }
        var failed: String?, old = seen[n]?.lines ?? [], before = old, found: [String] = [], i = 0
        let theirs = w.isTheirApp ? w as? AppSurface : nil
        /// This step can't do without the user's cursor or keyboard, and waits for its turn.
        var isReal = false
        /// Another task of theirs has worked here since this one last looked. What has the same number may belong to another note or page by now, and a yes was for the old one.
        func isAnothers(_ a: Action, _ i: Int) -> Bool {
            guard let r = front?.returns, r != returns[n] ?? 0, a.kind != "scroll" else { return false }
            (yes, old) = (nil, [])
            failed = "Action \(i + 1) (\(a.described)) was NOT DONE: another task of the user's has worked in here since you last looked, so something else may be open now. See what is there, and go on from that."
            return true
        }
        defer { if let theirs { front?.handsDone(theirs) } }
        while i < list.count {
            var a = list[i]
            if a.kind == "goto", let u = a.text.flatMap({ URL(string: $0) }), Search.words(u) != nil { a = Action(["do": "goto", "text": Search.plain(u).absoluteString]) }
            func isNews() -> Bool {
                guard hasNews() else { return false }
                failed = "The user has just said something new, so \(i == 0 ? "nothing" : "action \(i + 1) and what follows") was done yet. Read it first."
                return true
            }
            try await pass()
            if isNews() { break }
            if i > 0 { try await w.settle() }
            if i + 1 < list.count, list[i + 1].kind == "wait" { before = try await w.view().lines }
            // Opened like any other page, with everything that is checked for that. What was planned with an id was for the page before.
            if let u = (w as? SafariSurface)?.leaves(a) {
                actions += 1
                var r = try await show(u, false, wish)
                let rest = list[(i + 1)...]
                if !r.failed, !rest.isEmpty, windows[current] === w, rest.allSatisfy({ $0.id == nil && ["find", "wait", "scroll"].contains($0.kind) }) { (i, old, before) = (i + 1, [], seen[n]?.lines ?? []); continue } // all of the new page is news
                if !rest.isEmpty { r.text = "What was to be done after action \(i + 1) was not done, because that is another page.\n" + r.text }
                return r
            }
            var wrong: String?
            if a.kind == "wait" { try await wait(a, w, before) }
            else if a.kind == "find" {
                do { if let f = try await w.find(a.text ?? "") { found.append(Words.unmarked(f)) } else { wrong = "that works on web pages only, and not while one asks something" } } catch let e as Failure { wrong = "\(e)" }
            }
            else {
                // It goes on when they let go of the mouse and the keyboard. Before it is judged, because they may have changed something.
                if !w.isApp, let no = try await carries(a, w) { failed = "Action \(i + 1) (\(a.described)) was NOT DONE: \(no.text)"; break }
                if let s = w as? SafariSurface {
                    try await front?.handsOff(s)
                    if isAnothers(a, i) { break }
                } else if theirs != nil {
                    try await front?.hands(isNeeded: isReal)
                    try await front?.letGo(isStep: true)
                    if isAnothers(a, i) { break }
                    // They may have gone to another document. A shortcut is for whatever is in front, and the same number may belong to that document by now, so nothing in the
                    // window may have changed.
                    if front?.touches != touches[n], ["click", "double_click", "right_click", "drag", "set", "type", "key", "menu"].contains(a.kind) {
                        if a.id != nil, !["drag", "key"].contains(a.kind), let now = try? await still(w), now == seen[n]?.lines { touches[n] = front?.touches } else {
                        failed = "Action \(i + 1) (\(a.described)) was NOT DONE: the user has used the mouse or the keyboard since you last looked, so something else may be in front or selected now. See what is there, and go on from that."
                        break
                        }
                    }
                }
                var no: String?, isStill = false, tries = 0, entryLoads = 0
                repeat {
                    let loads = await w.loads, hand = front?.touches
                    entryLoads = loads
                    no = try await stop(a, n, w)
                    // Loading and looking take time, in which the user may have stopped or changed it. So once more, right before it is done.
                    let t = Date()
                    try await pass()
                    // After a pause, or on a page that was loaded anew, it may be about something else by now.
                    let isSame = await w.loads == loads
                    (isStill, tries) = (isSame && t.timeIntervalSinceNow > -0.05 && (theirs == nil || hand == front?.touches), tries + 1)
                } while !isStill && tries < 8 && !hasNews() && windows[n] === w && !moving.contains(n)
                // Judging it takes time too.
                if isNews() || isAnothers(a, i) { break }
                guard windows[n] === w, !moving.contains(n) else { failed = "The window has gone meanwhile, so nothing more was done."; break }
                guard isStill else { failed = theirs == nil ? "The page keeps loading anew, so nothing was done." : "The user keeps using this app, so nothing was done. Look what is there now, and go on from that."; break }
                if let no { wrong = no } else {
                    var a = a
                    a.guarded = covered != nil
                    if a.kind != "scroll" { untouched[n] = nil }
                    let y = yes
                    use(a)
                    // Judged anew when it is its turn, because the app may show something else by then.
                    // A failed action may already have written part of the text. NeedsHands is raised before any of it.
                    let previous = entered[n]
                    if let enters { entered[n] = enters }
                    do { wrong = try await w.act(a) } catch is NeedsHands where !isReal {
                        entered[n] = previous; (isReal, yes) = (true, y); continue
                    } catch let e as Failure { wrong = "\(e)" }
                    if isEntry, wrong == nil { typed[n] = entryLoads }
                    if let writes, wrong == nil { (wrote[n], known.hasWritten) = (writes, true) }
                    if isSending, wrong == nil { (entered[n], wrote[n]) = (nil, nil) }
                }
            }
            if let theirs { front?.handsDone(theirs) }
            isReal = false
            i += 1
            actions += 1
            log.append(a.described + (wrong.map { "  -> \($0)" } ?? ""))
            if let wrong {
                failed = "Action \(i) (\(a.described)) \(wrong.hasPrefix("NOT DONE") ? "was " : "failed: ")\(wrong)." + (i < list.count ? " The ones after it were not done." : "")
                break
            }
        }
        let r = try await ready(n)
        guard let now = r.view else { return r.no }
        if seen[n] == nil { old = [] }
        seen[n] = now
        // In a list the same line comes again and again, and after scrolling a list of changes can't tell which of them is meant.
        let isSame = old == now.lines, hasMoved = !isSame && !w.isApp && list.contains { $0.kind == "scroll" }
        let view = renewed || hasMoved ? whole(n, now) : isSame && !found.isEmpty ? nil : Self.changes(old, now.lines) ?? whole(n, now)
        return Result(text: ([failed].compactMap { $0 } + found + [view].compactMap { $0 }).joined(separator: "\n"), failed: failed != nil)
    }

    /// What an action on a page could tell another site. nil when that is nothing, or they agree.
    private func carries(_ a: Action, _ w: Surface) async throws -> Result? {
        let s = w as? SafariSurface
        switch a.kind {
        case "goto":
            guard let t = a.text, t.lowercased() != "back" else {
                // Their own tab stays where they left it, unless that is what they want.
                return s?.isTheirs == true && !Front.has(wish, "back") ? Result(text: "this tab was open before, so it stays on its page; use open", failed: true) : nil
            }
            guard let u = URL(string: t), u.host() != nil else { return nil }
            return try await mayOpen(u)
        case "set", "type", "key", "drag", "click" where a.reply != "":
            if a.kind == "key", Rules.onlyMoves(a.text ?? "") { return nil }
            guard let u = try await s?.here() ?? (w as? WebSurface).flatMap({ URL(string: $0.address) }) else { return nil }
            // It stays unnamed.
            guard s?.isLetIn(u) != false else { return Result(text: "another page has come up in the tab. Look first", failed: true) }
            // What is typed on a page of results is searched for, and a search needs no question.
            guard !(Self.hasNoAccounts(Logins.site(u.host() ?? "")) && Search.isOnlyWords(a.text ?? "") || Search.isWeb(u)) else { return nil }
            // A key that is no letter, such as Return, tells nothing by itself. Pasting may, and so may a word where a key should be.
            let isSaid = a.kind == "key" ? Rules.saysNothing(a.text ?? "") : a.text.map { Meant.isSaid($0, in: wish) } ?? false
            return try await mayCarry(to: u, a.text.flatMap { Words.typed($0) }.map { "enters \($0) on \(u.host() ?? "")" } ?? "enters something on \(u.host() ?? "")", isSaid: isSaid)
        default: return nil
        }
    }

    /// Why an action must not be done now, or nil.
    private func stop(_ a: Action, _ n: Int, _ w: Surface) async throws -> String? {
        (covered, fillsIn, isOther, isSending, isEntry, writes, enters) = (nil, false, false, false, false, nil, nil)
        guard ["click", "double_click", "right_click", "drag", "set", "type", "key", "menu"].contains(a.kind) else { return nil }
        let c = try await w.about(a)
        isEntry = ["set", "type"].contains(a.kind)
            || a.kind == "key" && !Rules.onlyMoves(a.text ?? "")
            || ["click", "double_click"].contains(a.kind) && c.map { ["checkbox", "radio", "switch", "option", "select", "combobox", "listbox", "menuitem", "menuitemcheckbox", "menuitemradio"].contains($0.role) } == true
        if w.isApp, c == nil, let i = a.id { return "[\(i)] is no longer in the window" }
        let button = c.flatMap { ($0.role == "field" || $0.message) && !$0.isGuess ? $0.submits : nil }
        // For a shortcut its own name: the control that has the keyboard says nothing about it.
        let named = (button ?? (w.isApp && (a.kind == "menu" || a.kind == "key" && c?.role != "button" || a.kind == "right_click" || a.kind == "set" && c?.role == "menu button") ? a.text : c?.name)).map { "\"\($0.prefix(60))\"" } ?? "this"
        let place = await w.place
        var verdict = Rules.judge(a, c, app: w.isApp, theirs: w.isTheirApp, place: place)
        // In a field for a message the reason is that Return sends it, but what it may press is never left out: a postal code can look like a message.
        let guess = c.flatMap { $0.isGuess && ["key", "type"].contains(a.kind) ? $0.submits : nil }.map { "Return may press " + ($0.isEmpty ? "a button that isn't known here" : "\"\($0.prefix(60))\"") }
        let isReason = c.map(Rules.submits) == verdict, what = guess.map { isReason ? $0 + ", and that" : named } ?? named, also = isReason ? "" : guess.map { ", and " + $0 } ?? ""
        let on = w.isTheirApp ? try await w.under(a) : nil
        if let on { verdict = Rules.stricter(verdict, on.isDrop ? Rules.drop(on: on.text) : Rules.start(on.text)) }
        if case .unsure(.send) = verdict, entered[n] == place { verdict = .ask(.send) }
        if Rules.enters(a, c) { enters = place; if c?.message != false { writes = place } }
        let loads = await w.loads
        if let y = yes, y.window == n, y.place == place { fillsIn = ["set", "type"].contains(a.kind) && y.isFollowUp(a, c) }
        func allowed(_ k: Rules.Kind) async throws -> Bool {
            guard let y = yes, y.window == n, y.place == place, y.returns == front?.returns ?? 0, y.until > Date(), y.kind == k || k == .other || y.kind == .other && !Self.strict(verdict), y.covers(a, c, loads) else { return false }
            if w.isTheirApp, y.touches != front?.touches ?? 0 { guard y.done == nil, try await still(w, isSure: true) == y.shows else { return false } }
            if y.done == nil { let row = try await w.row(a); guard row == y.row, y.onto == nil || y.onto == on?.text else { isOther = true; return false } }
            // Only once, or what the step has brought up would count as old after a pause.
            if y.done == nil { covered = try await w.mark() }
            isSending = k == .send
            return true
        }
        switch verdict {
        case .fine: return nil
        case .never(let why): refused = true; return "NOT DONE: \(why)"
        case .ask(let k):
            if try await allowed(k) { return nil }
            if isOther { return Self.changed }
            if w.isTheirApp, a.kind == "double_click" { return "NOT DONE: \(what) \(k.words), so the user has to agree first. Click it once, call ask_user with key cmd+o, and press exactly that right after a yes" }
            return "NOT DONE: \(what) \(k.words)\(also), so the user has to agree first. Set everything else, then call ask_user with \(a.kind == "click" && a.id != nil && a.reply == "" ? "the id of this control" : front == nil ? "this action" : ["menu", "key"].contains(a.kind) ? "this in \(a.kind)" : "exactly this in action"), and do exactly that right after a yes: a yes is for one step, and ends when anything else is done first"
        case .unsure(let k):
            if a.harmless { return nil }
            if try await allowed(k) { return nil }
            if isOther { return Self.changed }
            return "NOT DONE: \(what) possibly \(k.words)\(also). If it really does, call ask_user first. If it can easily be undone or only opens something, repeat the action with \"harmless\": true"
        }
    }
    private static let changed = "NOT DONE: the user said yes, but the text around this control has changed since, so it may be about something else now. Look, and call ask_user again if it is still the right one. If something there changes all the time, such as a countdown, say so instead of asking over and over"
    /// Marks a yes as used when its step is done, and ends it when something else is done instead.
    private func use(_ a: Action) {
        // Looking for the control first is fine. After the step, what comes into view is something else.
        guard var y = yes, a.kind != "scroll" || y.done != nil || y.step.id == nil && y.step.x != nil else { return }
        // Filling in what the confirmation asks for, such as the name to repeat before deleting.
        if covered == nil, fillsIn { return }
        guard let covered, y.done == nil else { yes = nil; return }
        (y.before, y.done) = (covered, Date())
        yes = y
    }
    private static func strict(_ v: Rules.Verdict) -> Bool { if case .ask = v { return true } else { return false } }

    private func wait(_ a: Action, _ w: Surface, _ before: [String]) async throws {
        let end = Date().addingTimeInterval(min(max(Double(a.text ?? "") ?? 3, 0.2), 15))
        while Date() < end {
            try await pass()
            if try await w.view().lines != before { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// `isBrief`: whoever looks still has before them what they have read of a page before, so they only get what is different now.
    package func look(window: Int? = nil, isBrief: Bool = false) async throws -> Result { try await patient { try await lookNow(window, isBrief) } }
    private func lookNow(_ window: Int?, _ isBrief: Bool) async throws -> Result {
        if let no = try await recheck() { return no }
        if let no = await adrift(window) { return no }
        let n = window ?? current
        guard !moving.contains(n) else { return Self.busy }
        guard let w = windows[n] else { return Result(text: "No window is open.", failed: true) }
        try await check()
        looks += 1
        log.append("look")
        if w is SafariSurface {
            let old = isBrief ? seen[n]?.lines : nil, r = try await ready(n)
            guard let v = r.view else { return r.no }
            seen[n] = v
            return Result(text: "There are no pictures of the user's own Safari yet, only the text. " + ((renewed ? nil : old.flatMap { Self.changes($0, v.lines) }) ?? whole(n, v)))
        }
        if w.isTheirApp { try await front?.redrawn() }
        front?.arrived()
        let hand = front?.touches, turn = front?.returns, isFresh = front?.isFresh == true, v = try await w.view()
        (seen[n], links[n], touches[n], returns[n]) = (v, await w.link, hand, turn)
        if w.isTheirApp, isFresh { fresh.insert(n) } else { fresh.remove(n) }
        if let s = await w.shot { return Result(text: "A pixel in the picture is the point to click.", shot: s) }
        let image: CGImage
        do { image = try await w.picture() } catch let e as Failure {
            // What the page asks may have come up since it was read, and that is what has to be answered next.
            let now = (try? await w.view()) ?? v
            (seen[n], links[n]) = (now, await w.link)
            return Result(text: "No picture: \(e). " + whole(n, now), failed: true)
        }
        guard let d = Picture.marked(image, v.items) else { return Result(text: "There is no picture of this window.", failed: true) }
        return Result(text: "A pixel in the picture is the point to click.", picture: d)
    }

    /// Without our own numbers for controls, which mean nothing to the user. Other numbers may be what the question is about.
    static func plain(_ q: String) -> String {
        Words.clean(q.replacingOccurrences(of: #" *(\((id|control|button|link)[ :#]*\[?\d+\]?\)|\[\d+\])"#, with: "", options: [.regularExpression, .caseInsensitive]))
    }
    /// The page with what a yes presses, for the question that comes right after. Out of sight only: on their own screen they see it themselves.
    package var pictured: (Data?) -> Void = { _ in }
    private func around(_ a: Action, _ w: Surface) async -> Data? {
        guard await !w.isOnScreen, a.id != nil || a.x != nil else { return nil }
        let t = Task { () throws -> Data? in
            @Sendable func spot() async throws -> CGRect? { a.id == nil ? CGRect(x: (a.x ?? 0) - 16, y: (a.y ?? 0) - 16, width: 32, height: 32) : try await w.spot(a) }
            guard let r = try await spot() else { return nil }
            let i = try await w.picture()
            // It has to be there still, or the mark is around something else.
            return try await spot() == r ? Picture.about(r, in: i) : nil
        }
        // The question comes also without it. What takes longer may not be possible to stop, and is dropped.
        defer { t.cancel() }
        return try? await Commands.first(t, within: 1.5) ?? nil
    }

    private var isToldToType = false
    /// The field for a message, when it can be read, is empty and may not stay that, and no other one has a text in it.
    private func unwritten(_ lines: [String], _ w: Surface) async throws -> Int? {
        var empty: Int?
        // Each with the text right before it and right after it: what stands around another field is about that one.
        for m in lines.flatMap({ Words.matches(#"(?:^|[\[\]])([^\[\]]*)\[(\d+) (?:field|textbox)(?: "(.*?)")? = "([\s\x{200B}]*"(?=[\] ])(?=(?:[^\[\]]*\]([^\[\]]{0,20}))?))?"#, $0) }).prefix(12) {
            guard let i = Int(m[2]), !m[3].lowercased().contains("search"), let c = try await w.about(Action(["do": "click", "id": i])), c.message else { continue }
            if m[4].isEmpty { return nil }
            // What it is called can be cut off in the line, and can stand beside the field.
            let may = "(?:optional|opcional|optionnel|facultati|facoltativ|fakultativ|freiwillig|optioneel)"
            if Words.matches(#"\b"# + may, m[1] + " " + m[3] + " " + c.name).isEmpty, Words.matches(#"^\W*"# + may, m[5]).isEmpty { empty = empty ?? i }
        }
        return empty
    }

    /// `id` is the control that will be pressed after a yes. `action` is for a step that is something else, such as a shortcut.
    package func askUser(_ question: String, id: Int?, action: Action? = nil, window: Int? = nil) async throws -> Result {
        guard windows[window ?? current] is SafariSurface else { return try await patient { try await self.question(question, id, action, window) } }
        // Safari may be busy, or the tab closed. That ends the question, and not the task.
        do { return try await self.question(question, id, action, window) } catch let e as Failure { return Result(text: "Not asked: \(e).", failed: true) }
    }
    private func question(_ question: String, _ id: Int?, _ action: Action?, _ window: Int?) async throws -> Result {
        if let no = await adrift(window) { return no }
        let n = window ?? current
        guard !moving.contains(n) else { return Self.busy }
        guard let w = windows[n] else { return Result(text: "No window is open.", failed: true) }
        try await check()
        let q = Self.plain(question), place = await w.place
        guard q.count <= 500 else { return Result(text: "That question is too long to be shown whole (500 characters at most).", failed: true) }
        guard !q.isEmpty else { return Result(text: "Say in the question what you are about to do.", failed: true) }
        guard id != nil || action != nil else { return Result(text: "Give the id of the control you will press after a yes, so the user sees what the yes is for.", failed: true) }
        var press = action ?? Action(["do": "click"]), kind = Rules.Kind.other, detail = "on \(place)"
        press.id = press.id ?? id
        let isClick = press.kind.contains("click"), then = isClick ? try await w.about(press) : nil, there = isClick ? try await w.row(press) : nil
        let left = isClick ? try await w.leaveField(for: press) : .nothing
        if left == .question { return Result(text: "The page asks something first. Look, answer that, and then ask the user.", failed: true) }
        let loads = await w.loads
        let found = try await w.about(press), row = try await w.row(press)
        if let i = press.id, found == nil { return Result(text: "There is no [\(i)] in the window.", failed: true) }
        // The question is about what was there before, such as a total that is only worked out now.
        if left == .field, then?.name != found?.name || then?.role != found?.role || there != row { return Result(text: "The page changed when the field before this was left, so the question may no longer be right, and the user was not asked. Look, and ask about what is there now. If something there changes all the time, such as a countdown, say so instead of asking over and over.", failed: true) }
        let c = found ?? Control()
        var verdict = Rules.judge(press, found, app: w.isApp, theirs: w.isTheirApp, place: place)
        let on = w.isTheirApp ? try await w.under(press) : nil, onto = on?.isDrop == true ? on?.text : nil
        if let on { verdict = Rules.stricter(verdict, on.isDrop ? Rules.drop(on: on.text) : Rules.start(on.text)) }
        switch verdict {
        case .ask(let k), .unsure(let k): kind = k
        // A message or a form that Return sends off.
        default: if c.message { kind = .send } else if case .ask(let k) = Rules.submits(c) { kind = k }
        }
        // Said by us and not by the model, so the user knows what the yes is for.
        guard let step = Words.typed(press.text ?? "") else { return Result(text: "That text is too long for the user to see whole (400 characters at most), so they can't agree to it. Do it in smaller steps, or without the part that needs their yes.", failed: true) }
        // A row in a list has no name of its own, only the text in it.
        let name = c.name.isEmpty && w.isTheirApp && ["right_click", "drag"].contains(press.kind) ? Words.plain(row).trimmingCharacters(in: .whitespacesAndNewlines) : c.name
        let thing = name.isEmpty ? "" : Words.quote(name) + " "
        if press.kind == "key" {
            detail = "presses \(step) in \(place)"
            // What has the keyboard is what Return or the space bar presses, whatever the question says.
            let k = Rules.keys(press.text ?? "")
            if k.key == "return" || k.key == "space", !c.isGuess, let on = c.submits.flatMap({ k.key == "return" && !$0.isEmpty ? $0 : nil }) ?? (["button", "link", "clickable", "menuitem", "menu item", "tab", "checkbox", "switch", "radio"].contains(c.role) ? c.name : nil) { detail += on.isEmpty ? ", which presses something without a name" : ", which presses \(Words.quote(on))" }
        }
        else if press.kind == "menu" { detail = "picks \(step) from the menus of \(place)" }
        else if press.kind == "right_click" { detail = "picks \(step) in the menu of \(thing.isEmpty ? "" : thing)in \(place)".replacingOccurrences(of: "of in", with: "in") }
        else if press.kind == "drag" {
            let there = Words.plain(onto ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            detail = "drags \(thing.isEmpty ? "something " : thing)in \(place) \(there.isEmpty ? "to another place" : "onto \(Words.quote(there))")"
        }
        else if action != nil, press.kind == "set" || press.kind == "type" { detail = "enters \(step) \(thing.isEmpty ? "" : "into \(thing)")in \(place)" }
        else if press.reply != "" { detail = "enters \(step) for \(Words.quote(c.name)) on \(place)" }
        else if !c.name.isEmpty { detail = c.role == "field" || c.role == "textbox" ? (c.isGuess ? "" : c.submits.map { "presses \(Words.quote($0)) with Return, " } ?? "") + "in \(Words.quote(c.name)) on \(place)" : "presses \(Words.quote(c.name)) on \(place)" }
        // Nobody knows it for sure, and it is said like that.
        if c.isGuess, let s = c.submits { detail += (press.kind == "key" ? ", and that may press " : ", where Return may press ") + (s.isEmpty ? "a button that isn't known" : Words.quote(s)) }
        // The question has to be about what is there now, and the yes about what was there when they read it. So it only comes up once a slow app has shown what they
        // opened there last: later, a yes would be for something they haven't seen.
        let isTheirs = w.isTheirApp
        let now = isTheirs ? try await still(w, isSure: true) : []
        front?.arrived()
        let hand = front?.touches ?? 0, turn = front?.returns ?? 0, shows = now ?? []
        if now == nil || turn != returns[n] ?? 0 || isTheirs && (hand != touches[n] ?? 0 || fresh.contains(n)) && shows != seen[n]?.lines { return Result(text: "Not asked: something else may be open or selected here since you last looked. Look, and ask about what is there now.", failed: true) }
        // They read the text they agree to, and are asked once: typed after the yes, it would use that up. Told only once, or a field that stays empty would hold it up for ever,
        // and not after typing, because a field that doesn't tell what is in it looks empty too, and would get the text twice.
        if kind == .send, !["set", "type"].contains(press.kind), !isToldToType, wrote[n] != place, let i = try await unwritten(isTheirs ? shows : seen[n]?.lines ?? [], w) {
            isToldToType = true
            log.append("not asked yet: the message is still empty")
            return Result(text: "Not asked yet: the message field [\(i)] is still empty. Type the text there first, and then ask once, with exactly that text in the question. If nothing belongs in that field for this step, leave it empty and ask again.", failed: true)
        }
        isToldToType = false
        asked.append(q)
        log.append("ask_user \"\(q.prefix(120))\"")
        let start = Awake.now
        defer { paused += Awake.now - start }
        let answer: Bool, era = moves
        pictured(await around(press, w))
        do { answer = try await ask(q, detail) } catch is Withdrawn { log.append("the question was taken back"); return Result(text: Self.withdrawn) }
        guard answer else {
            refused = true
            log.append("the user said no")
            return Result(text: "The user said no. Don't do this step or look for another way to do it. Finish now, and say what was left undone.", yes: false)
        }
        guard era == moves, windows[n] === w else { return Result(text: "The window has moved or closed since you asked, so this yes counts for nothing. Ask again if the step is still needed.", failed: true) }
        front?.arrived()
        let after = front?.touches ?? 0
        var isMoved = turn != front?.returns ?? 0
        if !isMoved, isTheirs, after != hand { isMoved = try await still(w, isSure: true) != shows }
        guard !isMoved else {
            return Result(text: "The user said yes, but something else has been opened or selected here meanwhile, so this yes counts for nothing. Look, and ask again if the step is still needed.", failed: true)
        }
        // They have done nothing here since the last look but answer, or it still shows the same.
        if isTheirs { touches[n] = after }
        yes = Yes(touches: after, shows: shows, returns: turn, window: n, loads: loads, kind: kind, place: place, control: found, row: row, step: press, onto: onto)
        return Result(text: "The user says: yes, go ahead. Do exactly this step next. The yes is for this one step, and ends when anything else is done first.", yes: true)
    }
}
