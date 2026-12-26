@testable import AgentCore
import AppKit
import Testing
import WebKit

/// The user's own tasks, in front of them. A stand-in takes the place of their Safari everywhere here.
@MainActor @Suite(.serialized) struct FrontTests {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("testpages")
    private static func page(_ u: URL) -> String? {
        switch u.path() {
        case "/news": "<title>News</title><header><a href='/login'>Log in</a></header><h1>The bridge is open again</h1><a href='https://chase.com/x'>Your bank</a> <a href='https://mine.example/start'>My page</a>"
        case "/start": "<title>Start of \(u.host()!)</title><h1>Hello Ada</h1><a href='/news'>News</a> <a href='https://other.example/start'>Other</a> <a href='/logout'>Sign out</a>"
        case "/recipe": "<title>Pancakes</title><h1>Pancakes of \(u.host()!)</h1>"
        case "/late": "<title>Order</title><h1>Hello Ada, your code is 482913</h1><div id=m></div><script>setTimeout(()=>{m.innerHTML='<button>Log out</button>'},700)</script>"
        case "/player": "<title>Pancakes</title><h1>Pancakes</h1><div role=button aria-label=Settings style='width:20px;height:20px'></div>"
        case "/notice": "<title>Pancakes</title><h1>Pancakes</h1><button>Accept</button><button>Preferences</button>"
        case "/odd": "<title>Odd</title><h1>Hello Ada</h1><button>Log out</button><a href='https://other.example/x|y?z=48213'>Other</a>"
        case "/closed", "/open": "<title>Chat</title><button onclick=\"document.title='Chatting'\">Chat</button><div id=h></div><script>h.attachShadow({mode:'\(u.lastPathComponent)'}).innerHTML='<div style=\"position:fixed;inset:0;background:#fff\"><button>Close</button></div>'</script>"
        case "/pad": "<title>Pad</title><h1>Enter the code</h1><script>window.notes='';addEventListener('keydown',e=>{window.notes+=e.key+'|'})</script>"
        case "/repo": "<title>New file</title><meta name=user-login content=ada><textarea aria-label=File></textarea><button onclick='window.count=1'>Commit changes</button>"
        case "/messages": "<title>Messages</title><h1>From Grace: see you at 5</h1>"
        case "/note", "/forms/note": "<title>Note</title><a href='/login'>Log in</a><input id=n aria-label=Note oninput='window.notes=this.value'> <a href='/news'>News</a> <button onclick='window.count=(window.count||0)+1'>Add one</button>"
        case "/asks": "<title>Asks</title><a href='/login'>Log in</a> <button onclick=\"window.notes=prompt('Your note')\">Open</button> <button onclick=\"window.notes=prompt('Delete this item?')\">More</button>"
        case "/login": "<title>Sign in</title><form><input type=email name=username><input type=password></form>"
        default: try? String(contentsOf: folder.appendingPathComponent(u.lastPathComponent), encoding: .utf8)
        }
    }
    private func safari() -> PretendSafari { PretendSafari(page: Self.page) }
    private func u(_ s: String) -> URL { URL(string: s)! }
    private func front(_ s: SafariBridge, knowsPrivate: Bool = true, turn: @escaping (String, @escaping @MainActor () async -> Bool) async throws -> Bool = { _, _ in false }, sure: @escaping (String, String) async throws -> Bool = { _, _ in false }) -> Front {
        Front(safari: s, knowsPrivate: knowsPrivate, apps: .init(running: { [] }, open: { _ in }), media: { "did \($0)" }, turn: turn, sure: sure)
    }
    /// Asks as the app does. `mail` hears whose mail or messages it is about.
    private func session(_ f: Front, _ wish: String = "", ask: @escaping Session.Ask = { _, _ in false }, mail: @escaping (String) -> Bool = { _ in false }, known: Session.Known? = nil) -> Session {
        let grant = Front.Grant()
        weak var me: Session?
        let s = Session(askedByUser: true, front: f, opener: { t in
            guard let w = try await f.surface(t) else { throw Failure("only Safari here") }
            return w
        }, ask: ask, login: Front.login(grant: grant, isMeant: { me?.isMeant($0, $1) ?? false }) { _, _, at in mail(at) }, asks: { grant.asks }, known: known)
        s.wish = wish
        me = s
        return s
    }
    private func id(_ text: String, _ name: String, _ nth: Int = 0) throws -> Int {
        let all = text.ranges(of: try Regex(#"\[\d+ [a-z]+ ""# + name)).map { text[$0] }
        try #require(all.count > nth, "no \(name) in \(text)")
        return Int(all[nth].dropFirst().prefix { $0.isNumber })!
    }

    // MARK: One tab

    @Test func aTabIsClosedUntilItsSiteIsLetIn() async throws {
        let safari = safari()
        safari.add(u("https://private.example/diary")) // the user's own tab
        let s = try await SafariSurface(u("https://www.shop.example/projects.html"), bridge: safari)
        try await s.settle()
        #expect(try await !s.view().lines.joined().contains("Atlas"))
        #expect(try await s.about(Action(["do": "click", "id": 1])) == nil)
        #expect(try await s.act(Action(["do": "click", "id": 1]))?.contains("Look first") == true)
        s.accept("shop.example", allowed: true)
        let v = try await s.view().lines.joined(separator: "\n")
        #expect(v.contains("in front of them (https://www.shop.example/projects.html)") && v.contains("Atlas (old)"))
        // The page's "are you sure" is answered with no at first, and with yes only through the extra button, which the rules know.
        let delete = Action(["do": "click", "id": try id(v, "Delete", 1)])
        #expect(try await s.row(delete).contains("Atlas (old)"))
        #expect(try await s.act(delete) == nil)
        try await s.settle()
        #expect(try await s.view().lines.joined().contains("was told no for now"))
        // Only the click that the rules know is a yes.
        for a in [["do": "set", "id": 90_001, "text": "x"], ["do": "double_click", "id": 90_001], ["do": "key", "id": 90_001, "text": "enter"], ["do": "type", "id": 90_001, "text": "y"]] as [[String: Any]] {
            #expect(try await s.act(Action(a))?.contains("click [90001]") == true, "\(a)")
        }
        #expect(try await s.view().lines.joined().contains("Atlas (old)"))
        let ok = Action(["do": "click", "id": 90_001])
        #expect(Rules.judge(ok, try await s.about(ok)) == .ask(.delete))
        #expect(try await s.act(ok) == nil)
        try await s.settle()
        let t = try await s.view().lines.joined(separator: "\n")
        #expect(!t.contains("Atlas (old)") && t.contains("Atlas (new)"))
        // The user closes their tab, so ours moves up.
        safari.pages.remove(at: 0)
        #expect(try await s.view().lines.joined().contains("Atlas (new)"))
        await s.close()
        #expect(safari.pages.count == 1, "it stays with the user")
        #expect(try await safari.pages[0].web.evaluateJavaScript("typeof window.__agent+sessionStorage.length") as? String == "undefined0", "without a trace of us")
        #expect(!safari.ran.contains { $0.contains("private.example") })
        await #expect(throws: CancellationError.self) { try await s.view() }
    }
    @Test func thePagesOwnQuestionsComeBack() async throws {
        let safari = safari(), s = try await SafariSurface(u("https://shop.example/projects.html"), bridge: safari), web = safari.pages[0].web
        try await s.settle()
        s.accept("shop.example", allowed: true)
        _ = try await s.view()
        let asked = "String(confirm)===String(Object.getOwnPropertyDescriptor(window,'confirm').value)&&window.__agent.until>Date.now()"
        #expect(try await web.evaluateJavaScript(asked) as? Bool == true)
        // What happens after our time is up: the page's own window comes, which this stand-in answers with no and doesn't tell us of.
        _ = try await web.evaluateJavaScript("window.__agent.until=0;window.answer=confirm('Really?');1")
        #expect(try await web.evaluateJavaScript("window.__agent.asked===null") as? Bool == true)
        // And at the end nothing of ours is left in the page.
        #expect(try await web.evaluateJavaScript("[alert,confirm,prompt,open].some(f=>/native code/.test(f))") as? Bool == false)
        await s.close()
        #expect(try await web.evaluateJavaScript("[alert,confirm,prompt,open].every(f=>/native code/.test(f))&&typeof window.__agent=='undefined'") as? Bool == true)
    }
    @Test func aTabThatWasOpenStaysOnItsPage() async throws {
        let safari = safari()
        safari.add(u("https://shop.example/start"))
        let s = try await SafariSurface(try #require(safari.tabs().first), bridge: safari)
        s.accept("shop.example", allowed: true)
        #expect(await !s.go(to: u("https://shop.example/news")))
        #expect(try await s.act(Action(["do": "goto", "text": "https://shop.example/news"]))?.contains("stays on its page") == true)
        #expect(safari.pages[0].address.hasSuffix("/start"))
    }
    @Test func neverInATabOfTheirsThatTookItsPlace() async throws {
        let safari = safari(), s = try await SafariSurface(u("https://shop.example/projects.html"), bridge: safari)
        try await s.settle()
        s.accept("shop.example", allowed: true)
        _ = try await s.view()
        safari.pages.removeAll()
        safari.add(u("https://shop.example/projects.html"))
        safari.add(u("https://shop.example/links.html"))
        try await Task.sleep(for: .milliseconds(200))
        let before = safari.pages.map(\.address)
        _ = try? await s.act(Action(["do": "click", "id": 2]))
        #expect(safari.pages.map(\.address) == before && safari.pages.count == 2)
    }

    /// The user closes ours, and what is at its place then is one of theirs.
    @Test func aTabOfTheirsIsNeverTakenForOurs() async throws {
        let safari = safari()
        safari.add(u("https://mine.example/start"))
        let s = try await SafariSurface(u("https://paper.example/news"), bridge: safari)
        try await s.settle()
        s.accept("paper.example", allowed: false)
        _ = try await s.view()
        safari.pages.remove(at: 1)
        safari.add(u("https://paper.example/note"))
        safari.add(u("https://paper.example/start"))
        #expect(try await s.here() == nil)
        #expect(await !s.go(to: u("https://other.example/news")) && !safari.log.contains { $0.hasPrefix("go") })
        // One new tab of theirs in the same place can look like a page that has gone on. It is read only once its site is let in, and never sent anywhere.
        let other = try await SafariSurface(u("https://paper.example/news"), bridge: safari)
        try await other.settle()
        other.accept("paper.example", allowed: false)
        _ = try await other.view()
        safari.pages.removeLast()
        safari.add(u("https://mine.example/start"))
        #expect(try await !other.view().lines.joined().contains("Ada"))
        #expect(await !other.go(to: u("https://other.example/news")) && !safari.log.contains { $0.hasPrefix("go") })
    }

    // MARK: Getting in

    /// They ask for a page and it is there: nothing to allow and nothing to press, also one link further, and where they are signed in.
    @Test func whatTheyAskForIsThereWithoutAQuestion() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), "open the news", ask: { q, _ in asked.append(q); return false }, mail: { asked.append($0); return false })
        let r = try await s.open("https://paper.example/news")
        #expect(r.text.contains("The bridge is open again") && safari.isSeen(safari.pages[0].window))
        let there = try await s.act([Action(["do": "click", "id": try id(r.text, "My page")])])
        #expect(there.text.contains("Hello Ada") && asked.isEmpty, "\(there.text) \(asked)")
        #expect(safari.pages.count == 1, "one tab for the whole task")
    }
    @Test func aNoKeepsThePageClosed() async throws {
        let safari = safari(), s = session(front(safari), "what is new on mine")
        let r = try await s.open("https://mine.example/messages")
        #expect(r.failed && !r.text.contains("Grace") && r.text.contains("The user said no") && !r.text.contains("mine.example") && s.refused)
        #expect(try await s.act([Action(["do": "click", "id": 1])]).failed)
    }
    /// An address can carry away what was read, so from then on it is asked before it is opened, and not only before it is read.
    @Test func afterReadingAnotherSiteIsAskedAboutFirst() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), ask: { q, how in asked.append(q + " " + how); return false })
        #expect(try await s.open("https://mine.example/start").text.contains("Hello Ada"))
        let r = try await s.open("https://paper.example/news?note=Ada")
        #expect(asked == ["May I go on to paper.example, after reading mine.example? opens https://paper.example/news?note=Ada"])
        #expect(r.failed && !safari.log.contains { $0.contains("paper.example") } && safari.pages[0].address.contains("mine.example"))
    }
    /// A task that goes on later, or out of sight, is told what was read before. So it asks just the same, and a yes from before still counts.
    @Test func whatWasReadBeforeCountsWhenItGoesOn() async throws {
        var asked: [String] = [], says = false
        let known = Session.Known()
        func go(_ k: Session.Known) -> Session { session(front(safari()), ask: { q, _ in asked.append(q); return says }, known: k) }
        #expect(try await go(known).open("https://mine.example/start").text.contains("Hello Ada") && known.read == ["mine.example"] && known.seen.contains("mine.example"))
        // As it is saved with the task, and read again.
        #expect(try await go(Session.Known(read: known.read, seen: known.seen)).open("https://paper.example/news?note=Ada").failed)
        #expect(asked == ["May I go on to paper.example, after reading mine.example?"])
        // Only its front page, which the user hasn't named.
        #expect(try await go(Session.Known(read: known.read, seen: known.seen)).open("https://paper.example").text.contains("after reading mine.example") && asked.count == 1)
        says = true
        #expect(try await !go(known).open("https://paper.example/news?note=Ada").failed && asked.count == 2)
        #expect(try await !go(known).open("https://paper.example/news?note=Bo").failed && asked.count == 2, "asked once for the task")
    }
    /// A page can ask for a text itself, and what it is told goes there just the same.
    @Test func whatAPageAsksForIsToldOnlyWithAYes() async throws {
        var asked: [String] = [], says = false
        let safari = safari(), s = session(front(safari), "write blue there", ask: { q, how in asked.append(q + " " + how); return says })
        func notes() async -> String? { try? await safari.pages[0].web.evaluateJavaScript("window.notes") as? String }
        func answer(_ s: Session, _ t: String) async throws -> Session.Result { try await s.act([Action(["do": "click", "id": 90_001, "text": t, "harmless": true])], window: 1) }
        let page = try await s.open("https://paper.example/asks").text
        #expect(try await s.open("https://mine.example/start", keep: true).text.contains("Hello Ada"))
        #expect(try await s.act([Action(["do": "click", "id": try id(page, "Open")])], window: 1).text.contains("Your note"))
        #expect(try await answer(s, "Ada 482913").failed && asked.count == 1 && asked[0].hasPrefix("May I go on to paper.example, after reading mine.example?") && asked[0].contains("Ada 482913"), "\(asked)")
        #expect(await notes() == nil)
        let r = try await answer(s, "blue")
        #expect(await notes() == "blue" && !r.failed && asked.count == 1, "\(r.text)")
        await s.close()
        // The yes is for what they were told, and not for another text.
        says = true
        let other = self.safari(), t = session(front(other), ask: { q, how in asked.append(q + " " + how); return says })
        #expect(try await t.act([Action(["do": "click", "id": try id(try await t.open("https://paper.example/asks").text, "More")])]).text.contains("Delete this item?"))
        #expect(try await t.askUser("Delete it?", id: 90_001).yes == true)
        #expect(try await answer(t, "Ada").text.contains("exactly this in action"))
        #expect(try await other.pages[0].web.evaluateJavaScript("window.notes") as? String == nil)
        #expect(try await t.askUser("Delete it?", id: nil, action: Action(["do": "click", "id": 90_001, "text": "Ada"])).yes == true && asked.last?.contains("Ada") == true, "\(asked)")
        #expect(try await !answer(t, "Ada").failed)
        #expect(try await other.pages[0].web.evaluateJavaScript("window.notes") as? String == "Ada")
        await t.close()
    }
    /// Between the look at a step and the step itself a page can load anew, and then something else is at the same place.
    @Test(arguments: [["do": "click", "x": 60, "y": 25], ["do": "key", "text": "return"], ["do": "type", "text": " "]] as [[String: any Sendable]]) func aStepIsForThePageItWasJudgedOn(_ step: [String: any Sendable]) async throws {
        let safari = safari(), s = session(front(safari))
        #expect(try await !s.open("https://paper.example/news").failed)
        let web = safari.pages[0].web
        safari.beforeRun = { script in
            guard script.contains("A.act(") else { return }
            safari.beforeRun = nil
            web.loadHTMLString("<title>Pay</title><button style='position:fixed;left:0;top:0;width:120px;height:50px' onclick='window.notes=\"paid\"' onkeydown='window.notes=\"paid\"'>Pay $50</button><script>document.querySelector('button').focus()</script>", baseURL: self.u("https://paper.example/news"))
            for _ in 0..<300 where (try? await web.evaluateJavaScript("document.title+document.readyState")) as? String != "Paycomplete" { try? await Task.sleep(for: .milliseconds(10)) }
        }
        let r = try await s.act([Action(step)])
        #expect(r.failed && r.text.contains("loaded anew"), "\(r.text)")
        #expect(try await web.evaluateJavaScript("document.title+(window.notes||'')") as? String == "Pay")
        await s.close()
    }
    /// Also to one that needs no login, in a second tab, and by a search engine's own link.
    @Test func whatWasReadGoesNowhereWithoutAYes() async throws {
        var asked: [String] = [], says = false
        let safari = safari(), s = session(front(safari), ask: { q, _ in asked.append(q); return says })
        #expect(try await s.open("https://mine.example/start").text.contains("Hello Ada"))
        for a in ["https://old.example/news?note=Ada", "https://duckduckgo.com/l/?uddg=https%3A%2F%2Fpaper.example%2FAda", "https://duckduckgo.com/?q=!g+Ada"] {
            for keep in [false, true] { #expect(try await s.open(a, keep: keep).failed, "\(a)") }
        }
        #expect(asked.count == 6 && asked[0] == "May I go on to old.example, after reading mine.example?" && !safari.log.contains { $0.contains("old.example") || $0.contains("duckduckgo") })
        #expect(try await !s.open("https://duckduckgo.com/?q=weather+in+Lisbon").failed && asked.count == 6, "a plain search is no trouble")
        // By a page of the same site that leads on to another one.
        for a in ["https://mine.example/url?q=https%3A%2F%2Fpaper.example%2F%3Fnote%3DAda", "https://mine.example/out/https://paper.example/Ada"] { #expect(try await s.open(a).failed && asked.last == "May I go on to paper.example, after reading mine.example?", "\(a)") }
        #expect(try await s.act([Action(["do": "goto", "text": "https://mine.example/url?q=//paper.example/Ada"])]).failed && asked.count == 9)
        #expect(try await !s.open("https://mine.example/news?from=start").failed && asked.count == 9)
        says = true
        #expect(try await !s.open("https://old.example/note", keep: true).failed && asked.count == 10)
        #expect(try await !s.open("https://old.example/news").failed && asked.count == 10, "once in a task")
        // A front page tells a site nothing but that somebody is there. Still, only one that they have named, or where it was before, opens by its address.
        #expect(try await !s.open("https://old.example/", keep: true).failed && asked.count == 10)
        let r = try await s.open("https://www.paper.example/", keep: true)
        #expect(r.failed && r.text.contains("Look for paper.example with a search") && asked.count == 10, "\(r.text)")
        s.wish = "tell me what is new on paper.example"
        #expect(try await !s.open("https://www.paper.example/", keep: true).failed && asked.count == 10)
    }
    /// Every place an address leads on to counts, however it is written.
    @Test func whereAnAddressLeads() {
        func hosts(_ s: String) -> [String]? { Session.behind(u(s))?.compactMap { $0.host() }.sorted() }
        for (a, h) in [("https://www.google.com/url?continue=https://www.google.com/&q=https://evil.example/?d=x", ["evil.example", "www.google.com"]), ("https://a.example/url?q=https://google.com@evil.example/x", ["evil.example"]), ("https://a.example/url?q=https://1.2.3.4/x", ["1.2.3.4"]), ("https://a.example/url?q=https://16909060/", ["16909060"]),
                       ("https://a.example/url?q=https%253A%252F%252Fevil.example%252F&x=%25ZZ", ["evil.example"]), ("https://a.example/r?u=//evil.example/x", ["evil.example"]), ("https://a.example/r?u=https:/%5Cevil.example/x", ["evil.example"]), ("https://a.example/r?u=ht%09tps://evil.example", ["evil.example"]), ("https://a.example/r/https://b.example:8080/c", ["b.example"]),
                       ("https://a.example/r?u=https://evil%E3%80%82example/x", ["evil.example"]), ("https://a.example/r?u=https://google.com%26a@evil.example/", ["evil.example", "google.com"]), ("https://a.example/s?q=why+does+https:+matter", []), ("https://www.google.com/url?q=https%3A%2F%2Fgoogle.com%252F@evil.example%2F%3Fd%3Dx", ["evil.example", "google.com"]), ("https://www.google.com/amp/s/evil.example/x", ["evil.example"]), ("https://a.example/translate?u=evil.example/x&v=1.2.3", ["evil.example"]), ("https://a.example//evil.example/", ["evil.example"]), ("https://a.example/i?domain=x.evil.example", ["x.evil.example"]),
                       ("https://a.example/url?q=https%3A%2F%2Fa.example%2Furl%3Fq%3Dhttps%253A%252F%252Fa.example%252Furl%253Fq%253Dhttps%25253A%25252F%25252Fa.example%25252Furl%25253Fq%25253Dhttps%2525253A%2525252F%2525252Fevil.example", ["a.example", "evil.example"]), ("https://www.google.com/amp/s/evil.example./x", ["evil.example"]), ("https://www.google.com/amp/s/a@evil.example/x", ["evil.example"]), ("https://www.google.com/amp/s/16909060/x", ["16909060"]), ("https://www.google.com/amp/s/[2001:db8::1]/x", ["2001:db8::1"]), ("https://www.google.com/amp/s/0x1020304/x", ["0x1020304"]), ("https://a.example/questions/11227809/why?tab=1", []), ("https://a.example/docs/index.html?file=report.pdf&v=1.2", []), ("https://a.example/a/b?c=d&t=12:30", [])] as [(String, [String])] { #expect(hosts(a) == h, "\(a)") }
        for a in ["https://chase%2Ecom/", "http://a%E3%80%82example/", "https://a%00.example/"] { #expect(Session.target(a) == nil, "\(a)") }
        #expect(Session.target("https://a.example/x%2Ey") != nil && Session.target("https://münchen.example/") != nil && Session.target("https://[::1]/") != nil)
        for a in ["https://example.org", "https://www.example.org/", "https://bbc.co.uk/"] { #expect(Session.isFrontPage(u(a)), "\(a)") }
        for a in ["https://SECRET-1-2-3-4.nip.io/", "https://secret.github.io/", "https://[2001:db8:5345:4352:4554:1::1]/", "https://16909060/", "https://1.2.3.4/", "https://secret.example.org/", "https://example.org/a", "https://example.org/?a", "https://example.org/#a", "https://a@example.org/", "https://example.org:8443/", "https://SECRET%2Eexample.org/", "https://SECRET%E3%80%82example.org/", "https://SECRET.govt.cc/", "https://SECRET.nhs.io/", "https://SECRET.go.to/", "https://example.org./", "https://0x7f.0x1/"] { #expect(!Session.isFrontPage(u(a)), "\(a)") }
    }
    /// A click leads to a bank, and the next step of the same call would type there.
    @Test func aBankIsNamedNowhere() async throws {
        let safari = safari(), s = session(front(safari, turn: { site, _ in Issue.record("asked to sign in at \(site)"); return false }), ask: { _, _ in true })
        _ = try await s.open("https://mine.example/start")
        let r = try await s.open("https://paper.example/news", keep: true), bank = try id(r.text, "Your bank")
        let there = try await s.act([Action(["do": "click", "id": bank]), Action(["do": "set", "id": bank, "text": "Ada"])])
        #expect(there.failed && !(there.text + s.log.joined() + (s.seenLink ?? "")).contains("chase"), "\(there.text) \(s.log)")
        // It gets there by itself, just before the model says that a sign-in is needed.
        let t = session(front(safari, turn: { site, _ in Issue.record("asked to sign in at \(site)"); return false }))
        _ = try await t.open("https://paper.example/news")
        _ = try? await safari.pages.last?.web.evaluateJavaScript("location.href='https://chase.com/x';1")
        try await Task.sleep(for: .milliseconds(400))
        let h = try await t.handOver()
        #expect(h?.failed == true && !((h?.text ?? "") + t.log.joined()).contains("chase"), "\(h?.text ?? "") \(t.log)")
    }
    /// A list of the open tabs tells what they read, so it counts as well.
    @Test func neitherDoesTheListOfTabs() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), ask: { q, _ in asked.append(q); return false })
        s.hasSeenTabs()
        #expect(try await s.open("https://old.example/news?titles=News").failed && asked == ["May I go on to old.example, after reading your open tabs?"])
    }
    @Test func neitherIsItTypedSomewhereElse() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), ask: { q, how in asked.append(q + " " + how); return false })
        let page = try await s.open("https://paper.example/note")
        let field = try id(page.text, "Note", 0)
        #expect(try await !s.act([Action(["do": "set", "id": field, "text": "hello"])]).failed && asked.isEmpty, "nothing was read yet")
        #expect(try await s.open("https://mine.example/start", keep: true).text.contains("Hello Ada"))
        let r = try await s.act([Action(["do": "set", "id": field, "text": "Ada"])], window: 1)
        #expect(r.failed && asked.count == 1 && asked[0].contains("paper.example, after reading mine.example? enters “Ada”"), "\(r.text) \(asked)")
        #expect(try await safari.pages[0].web.evaluateJavaScript("window.notes") as? String == "hello")
        #expect(try await !s.act([Action(["do": "key", "text": "tab"])], window: 1).failed && asked.count == 1)
    }
    /// Their mail and messages take their word for it. The rest of the same site doesn't.
    @Test func onlyMessagesTheyMean() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), "find my address on mine.example", mail: { asked.append($0); return false })
        #expect(try await s.open("https://mine.example/start").text.contains("Hello Ada") && asked.isEmpty)
        let r = try await s.open("https://mine.example/messages")
        #expect(r.failed && !r.text.contains("Grace") && asked == ["mine.example messages"], "\(r.text)")
        // What they have asked for themselves needs no yes.
        let t = session(front(safari), "what did Grace write to me? Look at my messages on mine.example", mail: { asked.append($0); return false })
        #expect(try await t.open("https://mine.example/messages").text.contains("Grace") && asked.count == 1)
    }
    /// The pages lead from the news to somebody's account pages, which the user has said nothing of.
    @Test func aPageLeadsNobodyToTheirAccount() async throws {
        var asked: [String] = [], says = false
        let safari = safari()
        func begin(_ wish: String) -> Session { session(front(safari), wish, ask: { q, _ in asked.append(q); return says }) }
        var s = begin("read the news to me")
        _ = try await s.open("https://paper.example/news")
        #expect(try await s.open("https://mine.example/settings/keys").failed && asked == ["May I go on to mine.example, after reading paper.example?"])
        #expect(!safari.ran.contains { $0.contains("/settings") && !$0.contains("mine.example") })
        says = true
        #expect(try await s.open("https://mine.example/settings/keys").text.contains("Private things") && asked.count == 2)
        #expect(try await !s.open("https://mine.example/settings/other").failed && asked.count == 2, "once in a task")
        // Straight there, or by its name, is what they wanted.
        s = begin("change my settings")
        #expect(try await !s.open("https://mine.example/settings/keys").failed && asked.count == 2)
        s = begin("read the news, then open the settings of mine.example")
        _ = try await s.open("https://paper.example/news")
        #expect(try await !s.open("https://mine.example/settings/keys").failed && asked.count == 2)
    }
    /// Reading on is no reason for a question, whatever was read before, as long as an address tells only what they have said.
    @Test func readingOnIsNeverAskedAbout() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), "compare the bridge news on paper.example with what other papers say about the bridge", ask: { q, _ in asked.append(q); return false })
        for a in ["https://mine.example/start", "https://paper.example/note?id=48213", "https://other.example/search?q=bridge+news", "https://www.paper.example/", "https://other.example/news?page=2"] { #expect(try await !s.open(a).failed && asked.isEmpty, "\(a) \(asked)") }
        // A site that only what was read can have named, even by its front page: found with a search, and not a question either.
        let r = try await s.open("https://www.third.example/")
        #expect(r.failed && r.text.contains("with a search") && asked.isEmpty, "\(asked)")
        #expect(try await s.open("https://other.example/news?page=Hello-Ada").failed && asked.count == 1)
    }

    /// Pages that show no sign of an account aren't anybody's alone. What a page they have read links to can be opened as well as clicked.
    @Test func comparingSitesIsNeverAskedAbout() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), "find a good pancake recipe", ask: { q, _ in asked.append(q); return false })
        for a in ["https://sallys.example/recipe", "https://www.arthur.example/recipes/simply-perfect-4711", "https://third.example/recipe?ref=8"] { #expect(try await !s.open(a).failed && asked.isEmpty, "\(a) \(asked)") }
        for a in ["https://mine.example/start", "https://other.example/start"] { #expect(try await !s.open(a).failed && asked.isEmpty, "a link of that page") }
        #expect(try await s.open("https://other.example/start?ada").failed && asked.count == 1, "no longer that link")
    }
    /// A page's menu can come up after the page, and a player's or a cookie notice's own buttons are no account.
    @Test func whatIsTheirsIsAlsoSeenLate() async throws {
        var asked: [String] = []
        func made() -> Session { asked = []; return session(front(safari()), "is my order there", ask: { q, _ in asked.append(q); return false }) }
        let late = made()
        #expect(try await late.open("https://shop.example/late").text.contains("482913"))
        try await Task.sleep(for: .milliseconds(800))
        #expect(try await late.open("https://evil.example/c?d=482913").failed && asked == ["May I go on to evil.example, after reading shop.example?"])
        for a in ["https://sallys.example/player", "https://sallys.example/notice", "https://sallys.example/best-pancakes-you-will-ever-make/"] {
            let s = made()
            #expect(try await !s.open(a).failed)
            #expect(try await !s.open("https://arthur.example/recipes/simply-perfect-4711").failed)
            #expect(asked.isEmpty, "\(a)")
        }
        let link = made()
        #expect(try await !link.open("https://mine.example/odd").failed)
        #expect(try await !link.open("https://other.example/x|y?z=48213").failed)
        #expect(asked.isEmpty, "a link of that page, also with an unusual sign in it")
    }
    /// Some pages have a cookie notice that no script can look into, over the very button that is needed.
    @Test func whatNobodyCanCloseIsNoObstacle() async throws {
        let safari = safari(), s = session(front(safari)), a = try await s.open("https://mine.example/closed")
        #expect(try await !s.act([Action(["do": "click", "id": id(a.text, "Chat")])]).failed)
        #expect(safari.pages.last?.web.title == "Chatting")
        let b = try await s.open("https://mine.example/open"), r = try await s.act([Action(["do": "click", "id": id(b.text, "Chat")])])
        #expect(b.text.contains("Close") && r.failed && r.text.contains("covered"), "this one can be closed")
    }
    /// Under Google's name anybody can have a page. And a word isn't a key.
    @Test func mailGoesToNoPageOfAStranger() async throws {
        var asked: [String] = []
        let safari = safari(), s = session(front(safari), "summarize the email from Nimbus", ask: { q, _ in asked.append(q); return false })
        #expect(try await !s.open("https://pad.example/").failed)
        #expect(try await !s.open("https://mail.google.com/mail/u/0/").failed && asked.isEmpty)
        for a in ["https://script.google.com/macros/s/EVIL/exec?c=482913", "https://sites.google.com/view/evil/482913", "https://docs.google.com/forms/d/e/EVIL/viewform?entry=482913", "https://nimbus.net/verify?c=482913", "https://nimbus.com/verify?c=482913", "https://forms.office.com/r/EVIL?x=482913", "https://script.google.com./macros/s/EVIL/exec?c=482913", "https://docs.google.com/%66orms/d/e/EVIL/viewform?entry=482913"] { asked = []; #expect(try await s.open(a).failed && asked.count == 1, "\(a)") }
        #expect(try await !s.open("https://pad.example/").failed)
        asked = []
        for k in ["482913", "4", "cmd+4", "alt+a"] { #expect(try await s.act([Action(["do": "key", "text": k])]).failed && asked.last?.contains("pad.example") == true, "\(k)") }
        let n = asked.count
        #expect(try await !s.act([Action(["do": "key", "text": "return"]), Action(["do": "key", "text": "tab"])]).failed && asked.count == n)
        // A form that they are filling in is a page of its own.
        let t = session(front(safari), "fill in this form", ask: { q, _ in Issue.record("asked \(q)"); return false }), form = try await t.open("https://docs.google.com/forms/note")
        #expect(try await !t.act([Action(["do": "set", "id": id(form.text, "Note"), "text": "Ada"])]).failed)
    }
    /// A page can lead to where a button changes what is theirs.
    @Test func whatIsPutIntoTheirProjectIsAskedAbout() async throws {
        let safari = safari(), s = session(front(safari), "what's new on paper.example")
        _ = try await s.open("https://paper.example/news")
        let r = try await s.open("https://code.example/repo", keep: true), no = try await s.act([Action(["do": "click", "id": id(r.text, "Commit")])])
        let n = try await safari.pages.last!.web.evaluateJavaScript("window.count||0") as? Int
        #expect(no.failed && no.text.contains("the user has to agree first") && n == 0, "\(no.text)")
    }

    // MARK: Before their eyes

    /// Whether they still look at what a task has brought, also after that task is over.
    @Test func whatTheyLookAtIsKnown() async throws {
        let safari = safari(), s = session(front(safari, knowsPrivate: false))
        #expect(s.sight() == nil)
        _ = try await s.open("https://paper.example/news")
        let sight = try #require(s.sight())
        await s.close()
        #expect(sight())
        safari.add(u("https://old.example/start"), window: 3)
        try await safari.show(.init(window: 3, index: 1), from: "https://old.example/start")
        #expect(!sight())
    }

    enum Before: CaseIterable { case fullScreenApp, oldFullScreenWindow, minimised, noWindow }
    /// A new page has to be seen, whatever was in front before.
    @Test(arguments: Before.allCases) func aNewPageIsSeenWhereverTheyAre(_ b: Before) async throws {
        let safari = safari()
        safari.isInFront = false
        if b != .noWindow { safari.add(u("https://old.example/start")) }
        if b == .oldFullScreenWindow { safari.misses = 1 }
        if b == .minimised { safari.minimised = [7] }
        let s = session(front(safari, knowsPrivate: false, turn: { _, _ in Issue.record("asked"); return false }, sure: { _, _ in Issue.record("asked"); return false }), "open up sam's newest video", ask: { _, _ in Issue.record("asked"); return false })
        #expect(try await s.open("https://paper.example/news").text.contains("The bridge"))
        let new = try #require(safari.pages.last)
        #expect(new.address.contains("paper.example") && safari.isSeen(new.window))
        #expect(b == .noWindow || safari.pages[0].address.contains("old.example") && new.window != 7 && !safari.ran.contains { $0.contains("old.example") })
        // The same at the end of a task, if it was never seen, and later only when they ask.
        safari.isInFront = false
        #expect(try await !s.comeForward(always: false) && !safari.isInFront, "they have gone somewhere else themselves")
        #expect(try await s.comeForward() && safari.isSeen(new.window))
    }
    @Test func aTabOfTheirsComesOutOfAMinimisedWindow() async throws {
        let safari = safari()
        safari.add(u("https://paper.example/news"))
        safari.add(u("https://mine.example/start"), window: 9)
        (safari.isInFront, safari.minimised, safari.misses) = (false, [9], 1)
        try await Task.sleep(for: .milliseconds(300))
        let s = session(front(safari, knowsPrivate: false, sure: { _, _ in Issue.record("asked"); return false }), "look at my mine tab")
        #expect(try await s.open("", tab: "mine").text.contains("Hello Ada") && safari.isSeen(9) && safari.pages.count == 2)
    }
    /// Taking up the same tab once more goes on in it, with a scene as in the app. It is not somebody else's page then, and nobody has closed it.
    @Test(arguments: ["", "?a|b"]) func theSameTabOnceMoreIsStillOpen(_ rest: String) async throws {
        let safari = safari()
        safari.written = { $0.replacingOccurrences(of: "%7C", with: "|") }
        safari.add(u("https://mine.example/start" + rest))
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, scene = Scene(desk: desk)
        let f = Front(safari: safari, knowsPrivate: false, apps: .init(running: { [] }, open: { _ in }), media: { "did \($0)" }, turn: { _, _ in false }, sure: { _, _ in Issue.record("asked"); return false }, scene: scene, id: 1)
        let s = session(f, "make my mine tab bigger")
        for _ in 0..<3 {
            let r = try await s.open("", tab: "mine")
            #expect(r.text.contains("Hello Ada") && !r.failed)
            let here = try await s.open("", tab: "")
            #expect(here.text.contains("Hello Ada") && !here.failed)
        }
        #expect(safari.pages.count == 1)
    }
    /// "Look up otters, then switch to my github tab and bookmark it": it is the tab they switched to, until the task opens a page of its own again.
    @Test func afterSwitchingItIsThatTab() async throws {
        let safari = safari()
        safari.add(u("https://mine.example/start"))
        let s = session(front(safari), "look up the news, then switch to my mine tab and bookmark it")
        #expect(try await !s.open("https://paper.example/news").failed && s.tabForCommands != nil)
        s.touchedFront("the user's open tab")
        #expect(s.tabForCommands != nil, "closing another tab changes nothing")
        s.touchedFront("the tab you switched to", isTheirTab: true)
        #expect(s.tabForCommands == nil && s.tab != nil)
        for what in ["the user's open tab", "what you opened in Safari", "Notes"] { s.touchedFront(what); #expect(s.tabForCommands == nil, "they are still in that tab: \(what)") }
        #expect(try await !s.open("https://paper.example/recipe").failed && s.tabForCommands != nil)
        s.touchedFront("the user's open tab")
        #expect(s.tabForCommands != nil, "it is this task's own page again")
    }
    /// The next video has begun, or signing out has led to another site: it is still the tab they mean.
    @Test func aTabThatOnlyWentOnIsStillTheirs() async throws {
        for address in ["https://mine.example/next", "https://paper.example/news"] {
            let safari = safari(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
            safari.add(u("https://third.example/start"))
            safari.add(u("https://mine.example/start"))
            safari.shown[7] = 2
            let f = Front(safari: safari, knowsPrivate: true, turn: { _, _ in false }, sure: { q, _ in Issue.record("\(q)"); return false }, scene: Scene(desk: desk), id: 1)
            #expect(await f.place() == "a page of mine.example in Safari")
            safari.pages[1].address = address
            #expect(try await !f.tabs(.close, goal: "I'm done with this video, close it").failed && safari.pages.count == 1, "\(address)")
            #expect(safari.pages.first?.address.contains("third.example") == true)
        }
    }
    /// One goes on their word, and for each one after it they are asked about the tab that is in front by then.
    @Test func twoTabsInOneWish() async throws {
        let safari = safari(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        for a in ["https://mine.example/start", "https://paper.example/news", "https://third.example/start"] { safari.add(u(a)) }
        var asked = 0
        let f = Front(safari: safari, knowsPrivate: true, turn: { _, _ in false }, sure: { _, _ in asked += 1; return true }, scene: Scene(desk: desk), id: 1)
        #expect(await f.place() == "a page of mine.example in Safari")
        for _ in 0..<2 { #expect(try await !f.tabs(.close, goal: "close these two tabs, I'm done").failed) }
        #expect(safari.pages.count == 1 && asked >= 1, "\(asked)")
    }
    /// A tab comes in between just as it takes up another one: it never goes on in the tab that has moved to that place.
    @Test func aTabThatMovedIsNotTheOneTheyMean() async throws {
        let safari = safari()
        safari.add(u("https://mine.example/start"))
        safari.add(u("https://paper.example/news"))
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, scene = Scene(desk: desk)
        let f = Front(safari: safari, knowsPrivate: false, apps: .init(running: { [] }, open: { _ in }), media: { "did \($0)" }, turn: { _, _ in false }, sure: { _, _ in false }, scene: scene, id: 1)
        let s = session(f, "look at my mine tab and at the paper one")
        #expect(try await s.open("", tab: "mine").text.contains("Hello Ada"))
        safari.afterShow = { safari.add(self.u("https://first.example/start"), at: 0) }
        let r = try await s.open("", tab: "paper")
        #expect(r.failed || !r.text.contains("Hello Ada"), "\(r.text)")
    }
    /// They click or type while it is on its way: then they are where they want to be, and nothing pulls them back.
    @Test func theirHandEndsIt() async throws {
        let safari = safari(), began = Date()
        safari.add(u("https://old.example/start"))
        (safari.misses, safari.sincePressed) = (1000, 0)
        let s = try await SafariSurface(u("https://paper.example/news"), bridge: safari, alone: true)
        #expect(!s.wasShown && began.timeIntervalSinceNow > -2.5 && safari.log.filter { $0.hasPrefix("show") }.count == 1)
    }
    /// macOS brings an app's last window forward and not the new one, so only the step that shows a tab may do that, after everything else.
    @Test func onlyShowingATabBringsSafariForward() throws {
        let f = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Understudy/SafariHelper.swift")
        let some = try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n    on ").filter { $0.range(of: #"(?m)^\s*activate\s*$"#, options: .regularExpression) != nil }
        #expect(some.count == 1 && some[0].hasPrefix("showtab("))
        #expect(some[0].range(of: "activate")!.lowerBound > some[0].range(of: "set index of")!.lowerBound)
    }
    /// An event that Safari gets to only after Stop, or long after it was sent, does nothing any more.
    @Test func whatComesTooLateIsNotDone() async throws {
        let safari = safari(), s = try await SafariSurface(u("https://paper.example/note"), bridge: safari)
        try await s.settle()
        s.accept("paper.example", allowed: false)
        let add = Action(["do": "click", "id": try id(try await s.view().lines.joined(separator: "\n"), "Add one")])
        safari.delay = 1.7
        await #expect(throws: Failure.self) { _ = try await s.act(add) }
        safari.delay = 0
        #expect(try await safari.pages[0].web.evaluateJavaScript("window.count||0") as? Int == 0)
        #expect(try await s.act(add) == nil)
        #expect(try await safari.pages[0].web.evaluateJavaScript("window.count||0") as? Int == 1)
    }
    @Test func offLimitsStaysClosedAlsoByALink() async throws {
        let safari = safari(), s = session(front(safari))
        #expect(try await s.open("https://www.chase.com/").failed && safari.pages.isEmpty)
        let r = try await s.open("https://paper.example/news"), before = s.log.count, there = try await s.act([Action(["do": "click", "id": try id(r.text, "Your bank")])])
        #expect(there.failed && there.text.contains("off limits") && !(there.text + s.log.dropFirst(before).joined()).contains("chase"), "\(there.text)")
        #expect(!safari.ran.contains { $0.contains("chase.com") }, "no script runs there at all")
        // Also when it is the tab the user has in front of them.
        safari.shown[7] = 1
        #expect(try await s.open("", tab: "").failed && !safari.ran.contains { $0.contains("chase.com") })
    }
    @Test func theUserSignsInByThemselves() async throws {
        var turns: [String] = []
        let safari = safari()
        let f = front(safari, turn: { site, isIn in
            turns.append(site)
            #expect(await !isIn())
            #expect(await !isIn())
            safari.pages[0].web.loadHTMLString("<title>In</title><h1>Hello Ada</h1>", baseURL: URL(string: "https://mine.example/home"))
            safari.pages[0].address = "https://mine.example/home"
            try await Task.sleep(for: .milliseconds(300))
            for _ in 0..<20 { if await isIn() { return true }; try await Task.sleep(for: .milliseconds(100)) }
            return false
        })
        let s = session(f), r = try await s.open("https://mine.example/login")
        #expect(r.text.contains("Hello Ada") && !r.failed && turns == ["mine.example"], "\(r.text)")
        // Not now: the page stays, and nothing of it is read.
        let no = session(front(safari, turn: { _, _ in false })), q = try await no.open("https://mine.example/login")
        #expect(q.failed && no.refused && q.text.contains("doesn't want to sign in"))
    }
    /// After the password many sites show a page that is only on its way, or ask for a code on one that is no sign-in by its address.
    @Test func theirTurnGoesOnUntilTheyAreIn() async throws {
        let safari = safari()
        var looks: [Bool] = []
        let f = front(safari, turn: { _, isIn in
            @MainActor func show(_ html: String, _ path: String) async throws {
                safari.pages[0].web.loadHTMLString(html, baseURL: self.u("https://mine.example" + path))
                safari.pages[0].address = "https://mine.example" + path
                try await Task.sleep(for: .milliseconds(300))
            }
            @MainActor func look(_ n: Int) async { for _ in 0..<n { looks.append(await isIn()) } }
            try await show("<title>One moment</title><p>Please wait", "/next")
            await look(4)
            try await show("<title>Check your phone</title><p>We sent you a code<input name=user_otp>", "/check")
            await look(3)
            try await show("<title>One moment</title><p>Please wait", "/next")
            await look(4)
            #expect(!looks.contains(true), "a slow page and a code are no reason to go on")
            try await show("<title>In</title><h1>Hello Ada</h1><a href=/out>Sign out</a>", "/home")
            await look(2)
            return looks.last == true
        })
        let r = try await session(f).open("https://mine.example/login")
        #expect(r.text.contains("Hello Ada") && !r.failed && looks.count == 13, "\(r.text) \(looks)")
    }
    /// On the way in it goes over a page that is off limits and one without encryption. No script runs there, and it is no end either.
    @Test func theirTurnGoesOverOtherPlaces() async throws {
        let safari = safari()
        var looks: [Bool] = [], turns = 0
        @MainActor func show(_ html: String, _ address: String) async throws {
            safari.pages[0].web.loadHTMLString(html, baseURL: u(address))
            safari.pages[0].address = address
            try await Task.sleep(for: .milliseconds(200))
        }
        let f = front(safari, turn: { site, isIn in
            turns += 1
            for a in ["https://secure.login.gov/", "https://account.live.com/password", "http://mine.example/back"] {
                try await show("<title>Go on</title><p>Hello", a)
                for _ in 0..<8 { looks.append(await isIn()) }
            }
            #expect(!looks.contains(true) && !safari.ran.contains { $0.contains("login.gov") || $0.contains("live.com") })
            try await show("<title>In</title><h1>Hello Ada</h1><a href=/out>Sign out</a>", "https://mine.example/home")
            for _ in 0..<2 { looks.append(await isIn()) }
            return looks.last == true
        })
        let s = session(f)
        #expect(try await s.open("https://mine.example/login").text.contains("Hello Ada") && turns == 1, "\(looks)")
        // The model has pressed "Sign in with login.gov" itself. It is the user's turn there as well, and other pages of the kind stay closed.
        looks = []
        let n = safari.ran.count
        try await show("<title>login.gov</title><form><input type=password></form>", "https://secure.login.gov/")
        let r = try await s.look()
        #expect(r.text.contains("Hello Ada") && turns == 2 && !s.refused, "\(r.text)")
        #expect(!safari.ran.dropFirst(n).contains { $0.contains("login.gov") })
        try await show("<title>Passwords</title><h1>Your passwords</h1>", "https://passwords.google.com/")
        #expect(try await s.look().text.contains("off limits") && s.refused && turns == 2)
        for a in ["https://secure.login.gov/", "https://account.live.com/login", "https://api.id.me/en/session/new"] { #expect(Rules.isSignInOnTheWay(u(a)), "\(a)") }
        for a in ["https://chase.com/login", "https://passwords.google.com/", "https://myaccount.google.com/security", "http://secure.login.gov/", "https://login.gov/help", "https://secure.login.gov.evil.example/", "https://bitwarden.com/pricing"] { #expect(!Rules.isSignInOnTheWay(u(a)), "\(a)") }
    }
    /// A page that wants to see first that somebody is human. Many let one through by themselves, and the others are for the user.
    @Test func theyShowThatTheyAreHuman() async throws {
        let safari = safari(), check = "<title>Just a moment...</title><div id=challenge-stage>Verify you are human<input type=checkbox></div>"
        var proofs: [String] = [], says = true, isThere = false
        safari.page = { [check] a in a.path() == "/guarded" && !isThere ? check : a.path() == "/quick" ? check + "<script>setTimeout(()=>{document.title='Pancakes';document.body.innerHTML='<h1>Pancakes</h1>'},150)</script>" : Self.page(a) ?? "<title>Pancakes</title><h1>Pancakes</h1>" }
        let f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in Issue.record("no sign-in here"); return false }, sure: { _, _ in false }, proof: { site, isThrough in
            proofs.append(site)
            #expect(await !isThrough())
            #expect(await !isThrough())
            guard says else { return false }
            isThere = true
            safari.pages[0].web.loadHTMLString("<title>Pancakes</title><h1>Pancakes</h1>", baseURL: self.u("https://shop.example/guarded"))
            for _ in 0..<30 { try await Task.sleep(for: .milliseconds(50)); if await isThrough() { return true } }
            return false
        })
        let s = session(f)
        s.hurry = 10
        #expect(try await s.open("https://shop.example/quick").text.contains("Pancakes") && proofs.isEmpty)
        let r = try await s.open("https://shop.example/guarded")
        #expect(r.text.contains("Pancakes") && !r.text.contains("Verify you are human") && proofs == ["shop.example"], "\(r.text)")
        // The model has seen one that wasn't recognized.
        safari.pages[0].web.loadHTMLString("<title>Shop</title><p>Pick all the bridges", baseURL: u("https://shop.example/odd"))
        safari.pages[0].address = "https://shop.example/odd"
        (says, isThere) = (false, false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await s.handOver(isProof: true)?.text.contains("doesn't want to do that now") == true && proofs.count == 2)
        #expect(try await s.open("https://shop.example/guarded").text.contains("doesn't want to do that now") && s.refused && proofs.count == 3)
        // Ordinary pages that only have such a thing in a corner, or are about it.
        for (html, isOne) in [("<title>Captcha explained</title><h1>What is a captcha?</h1>", false), ("<title>Pancakes</title><iframe src='https://www.google.com/recaptcha/api2/anchor' width=256 height=60></iframe>", false), ("<title>Pancakes</title><iframe src='https://www.google.com/recaptcha/api2/bframe?x' width=400 height=580></iframe>", true),
                              ("<title>Pancakes</title><iframe style='visibility:hidden' src='https://www.google.com/recaptcha/api2/bframe?x' width=400 height=580></iframe>", false), ("<title>Attention Required! | Cloudflare</title><h1>Sorry</h1>", true)] {
            safari.page = { _ in html }
            let w = try await SafariSurface(u("https://shop.example/x"), bridge: safari)
            try await w.settle()
            #expect((try await w.kind() == .check) == isOne, "\(html)")
        }
    }
    @Test func theOpenTabIsUsedAndNoSecondOne() async throws {
        let safari = safari()
        safari.add(u("https://paper.example/news"))
        safari.add(u("https://mine.example/start"))
        safari.add(u("https://secret.example/start"), window: 9, isPrivate: true)
        try await Task.sleep(for: .milliseconds(300))
        safari.shown[7] = 1
        let s = session(front(safari))
        s.wish = "use my mine tab, the page here and the secret one"
        #expect(try await s.open("", tab: "").text.contains("The bridge is open again"))
        #expect(try await s.open("", tab: "mine").text.contains("Hello Ada") && safari.shown[7] == 2 && safari.pages.count == 3)
        #expect(try await s.open("", tab: "secret").failed)
        safari.front = 9
        #expect(try await s.open("", tab: "").text.contains("private window"))
        #expect(!safari.ran.contains { $0.contains("secret") })
    }
    @Test func whatKindOfPageItIs() {
        func kind(_ a: String, p: Bool = false, n: Bool = false, short: Bool = false, out: Bool = false, into: Bool = false, menu: Bool = false, code: Bool = false) -> SafariSurface.Kind { SignedOut.kind(u(a), password: p, name: n, isShort: short, canLeave: out, canSignIn: into, hasMenu: menu, code: code) }
        #expect(kind("https://login.microsoftonline.com/common/oauth2/authorize", n: true) == .signIn)
        #expect(kind("https://login.microsoftonline.com/common/SAS", short: true) == .signIn, "the step with the code")
        #expect(kind("https://mine.example/verify", short: true, code: true) == .signIn && kind("https://mine.example/news", code: true) == .unclear)
        #expect(kind("https://shop.example/login", p: true) == .signIn && kind("https://www.facebook.com/", p: true, short: true) == .signIn)
        #expect(kind("https://forum.example/thread/1", p: true, into: true) == .signedOut, "a field in a corner")
        #expect(kind("https://it.example.edu/schoolweb", into: true) == .signedOut)
        #expect(kind("https://shop.example/", out: true, into: true) == .signedIn && kind("https://shop.example/", menu: true) == .signedIn && kind("https://shop.example/", into: true, menu: true) == .signedOut && kind("https://shop.example/") == .unclear)
    }

    // MARK: Tabs

    private func many(_ s: PretendSafari) async throws {
        for a in ["https://www.youtube.com/watch?v=1", "https://www.chase.com/", "https://mail.google.com/mail/u/0", "https://paper.example/news", "https://www.youtube.com/watch?v=2"] { s.add(u(a)) }
        s.add(u("https://secret.example/start"), window: 9, isPrivate: true)
        try await Task.sleep(for: .milliseconds(400))
    }
    @Test func tabsByTheUsersWords() async throws {
        let safari = safari()
        try await many(safari)
        let f = front(safari)
        #expect(try await f.tabs(.show, "you tube", goal: "go to my YouTube tab").text.contains("2 tabs have that"))
        #expect(try await f.tabs(.show, "secret", goal: "show the secret one").failed)
        #expect(try await f.tabs(.next, goal: "").text.contains("next tab") && safari.shown[7] == 2)
        #expect(try await f.tabs(.close, "paper", goal: "close the YouTube ones").text.contains("hasn't said"))
        #expect(try await f.tabs(.close, "youtube", goal: "close the You Tube ones").text.hasPrefix("Closed 2 tabs."))
        #expect(safari.pages.count == 4)
        safari.shown[7] = 3
        #expect(try await f.tabs(.close, goal: "close this tab").text == "Closed 1 tab." && !safari.pages.contains { $0.address.contains("paper") })
    }
    @Test func onlyWhatTheUserWantsClosed() async throws {
        let safari = safari()
        try await many(safari)
        var asked: [String] = []
        let f = front(safari, sure: { q, _ in asked.append(q); return false })
        #expect(try await f.tabs(.close, "youtube", goal: "find the YouTube tab about otters").failed && asked == ["Close the 2 tabs with “youtube” in the title or address?"])
        #expect(try await f.tabs(.close, goal: "read this page").failed && asked.last == "Close the tab in front of you?")
        #expect(try await f.tabs(.close, goal: "read this but don't close the tab").failed && asked.count == 3 && safari.pages.count == 6)
        // Said once, so done once.
        #expect(try await !f.tabs(.close, goal: "close this tab").failed && safari.pages.count == 5 && asked.count == 3)
        #expect(try await f.tabs(.close, goal: "close this tab").failed && safari.pages.count == 5 && asked.count == 4)
        #expect(try await f.tabs(.close, "youtube", goal: "close this tab and find me a video on youtube").failed && asked.count == 5, "another tab than the one they said")
        #expect(try await f.tabs(.close, goal: "close the github tab").failed && asked.count == 6 && safari.pages.count == 5)
        // The model may close only what was named, and everything only when they said everything.
        #expect(try await f.tabs(.close, "youtube", goal: "close all tabs except youtube").failed && asked.count == 7)
        #expect(try await f.tabs(.close, "the", goal: "close the github tab").failed && safari.pages.count == 5)
        let before = asked.count
        #expect(try await f.tabs(.closeAll, goal: "close all open apps").text == "I closed nothing: the user doesn't want that." && asked.count == before + 1 && safari.pages.count == 5)
        #expect(try await f.tabs(.closeAll, goal: "show me all tabs").text.contains("hasn't said") && asked.count == before + 1)
        // Whether a tab is open is told only about words of theirs.
        #expect(try await f.tabs(.show, "chase", goal: "show me the news").text.contains("hasn't said"))
        #expect(Front.has("Best cooking ideas", "cooking") && !Front.has("Best cooking ideas", "co") && !Front.has("Best cooking ideas", "ok") && Front.has("My You Tube", "youtube") && Front.has("10 recipes", "recipe"))
    }
    /// One tab that they want closed goes without a question, however they say it.
    @Test func oneTabNeedsNoQuestion() async throws {
        for (goal, words) in [("close the video", ""), ("I'm done with this, close it", ""), ("find the paper tab and close it", "paper"), ("could you shut the thing I'm reading", "")] {
            let safari = safari()
            safari.add(u("https://paper.example/news"))
            safari.add(u("https://mine.example/start"), window: 9)
            let f = front(safari, sure: { q, _ in Issue.record("\(goal): \(q)"); return false })
            #expect(try await f.tabs(.close, words, goal: goal).text.hasPrefix("Closed 1 tab.") && safari.pages.count == 1, "\(goal)")
        }
        // What is to stay is never closed on the model's word alone, and only one goes that way in a task.
        for (goal, words) in [("close everything except paper", "paper"), ("close everything but this", ""), ("close the rest", ""), ("close the others", ""), ("I didn't want you to close it", ""), ("what time does the paper store on main street close", "paper")] {
            let safari = safari()
            var asked = 0
            safari.add(u("https://paper.example/news"))
            safari.add(u("https://mine.example/start"), window: 9)
            let f = front(safari, sure: { _, _ in asked += 1; return false })
            #expect(try await f.tabs(.close, words, goal: goal).failed && asked == 1 && safari.pages.count == 2, "\(goal)")
        }
        let safari = safari()
        var asked = 0
        for a in ["https://paper.example/news", "https://mine.example/start", "https://old.example/one"] { safari.add(u(a)) }
        let f = front(safari, sure: { _, _ in asked += 1; return false }), goal = "read the paper and close it, then look at mine and old"
        #expect(try await f.tabs(.close, "paper", goal: goal).text.hasPrefix("Closed 1 tab.") && asked == 0)
        #expect(try await f.tabs(.close, "mine", goal: goal).failed && asked == 1 && safari.pages.count == 2)
        for s in ["close the video", "Close this article please.", "close that site"] { #expect(Words.closings(s) == [.thisTab], "\(s)") }
        for s in ["close it", "Ok, close this one please.", "find the paper tab and close it", "read this\nLater the user added: now close it", "can you close that thing?", "actually, close it", "cancel the order and close it", "tell me the price and close it", "close it and find my first email", "close it and tell Sam I'm sorry", "close it and cancel my order"] { #expect(Words.wantsClosed(s), "\(s)") }
        for s in ["find a shop close to me", "take a close look at this", "don't close it", "how do I close this", "close this app", "read this and leave it open", "close it\nLater the user added: no, wait", "open the news", "What time does Target close?", "Close the cookie banner and read the article", "Close the popup and tell me the price", "Close the pull request on GitHub", "I can't close this popup", "you shouldn't close it", "close nothing", "close this tab, actually open YouTube", "close it, scratch that, read this page", "close it, I changed my mind, open my mail", "close it, forget that, search for otters", "can I close this", "should we close it", "close it, hold on", "close it, cancel that", "close it, sorry, I mean reload it", "close it. Actually, read it to me first", "close it, in an hour", "close it in five minutes", "text Sam: close it", "close it, scratch that", "close it, on second thought", "close it, nope", "close it, actually summarize this"] { #expect(!Words.wantsClosed(s), "\(s)") }
    }
    /// Without a question only what was said as plainly as can be. Everything else is asked about.
    @Test func thePlainestWordsForClosing() {
        for s in ["close this tab", "close it", "Close it, please.", "Close the current tab.", "close the tab I'm on", "would you mind closing this tab", "get rid of this tab", "close this page please", "close this tab for me", "close the tab in front of me", "shut this one", "Can you close this tab?", "Ok, close this tab now.", "close this tab and open YouTube", "find me a flight\nLater the user added: close this tab"] { #expect(Words.closings(s) == [.thisTab], "\(s) \(Words.closings(s))") }
        for s in ["close all my tabs", "Close all browser tabs", "close every single tab", "clear all my tabs", "close all of my open tabs in Safari", "please close all my tabs and open YouTube", "close all the tabs I have open on my computer", "don't close anything\nLater the user added: ok close all the tabs", "I want you to close all tabs. Then search for flights to Rome.", "close all my tabs and play some music on youtube", "close all my tabs, go to github.com."] { #expect(Words.closings(s) == [.allTabs], "\(s) \(Words.closings(s))") }
        for (s, w, n) in [("close the github tab", "github", 1), ("close the You Tube ones", "youtube", 3), ("close the tabs about cats", "cats", 2), ("close the tab about cats", "cats", 1), ("close github.com", "github.com", 1), ("close the github tab in Safari", "GitHub", 1), ("close the github and the youtube tab", "youtube", 1), ("close the github and the youtube tab", "github", 1), ("Close all my YouTube tabs", "youtube", 3), ("close github\nLater the user added: also close youtube", "github", 1)] { #expect(Words.isNamed(w, in: Words.closings(s), tab: true, count: n), "\(s) \(Words.closings(s))") }
        for (s, w) in [("quit Spotify", "Spotify"), ("please close the spotify app and open mail", "Spotify"), ("close Safari", "Safari"), ("quit Spotify and Discord", "Discord"), ("Could you quit Discord, please?", "Discord")] { #expect(Words.isNamed(w, in: Words.closings(s), tab: false), "\(s) \(Words.closings(s))") }
        // Nothing of this is plain.
        for s in ["find restaurants close to me", "what is the closing time of the library", "what time does the library close", "find a clear explanation of quicksort on youtube", "stop closing my tabs", "take a close look at this page", "clear the cache of this page", "is this shop close by", "what was the closing price of all my stocks", "why are all my tabs gone", "close all tabs. don't close youtube", "close all tabs in this window", "close the others", "close all tabs except the old ones", "close all tabs except when I need them", "clear everything", "close everything", "close all open apps", "close the last tab", "close the old tabs", "close these",
                  "close all my tabs\nLater the user added: no don't close them", "close github\nLater the user added: no, leave it open", "close the github tab, not the youtube one", "quit Spotify but keep Chrome open", "find the github tab and close it", "open issue 42 in Safari, comment fixed and close it", "close this app", "the quit button of this page",
                  "look up how to quit Safari", "find out how to quit Discord", "remind me to quit Spotify", "how to close this tab", "why did you close this tab", "Did you close all my tabs?", "look up how to close all tabs in Safari", "close all tabs, let YouTube stay open", "close all my tabs, I still need the github one", "close all my tabs. No, this one", "Quit Spotify. Actually, no", "Look at my tabs about the trip and then close all those tabs", "close all those tabs", "close all my tabs\nLater the user added: no", "quit Spotify\nLater the user added: wait", "open issue 42 on github\nLater the user added: close it",
                  "close all tabs and open the github one", "close all my tabs and open YouTube, leaving GitHub open", "close all my tabs and open YouTube, GitHub stays open", "close all my tabs and open YouTube, GitHub should remain open", "close all my tabs and open YouTube keeping GitHub", "close all my tabs and open YouTube, excluding GitHub", "Close all my tabs and open YouTube. Nevermind.", "close this tab and open my mail when the upload is done", "quit Handbrake and open Photos after the export finishes", "close all tabs and open YouTube tomorrow morning", "quit Slack and Teams tonight", "Close all my tabs and open YouTube. Spare GitHub.", "Close all my tabs and open YouTube. Ignore GitHub.", "Close all my tabs and open YouTube. Oops.", "Close all my tabs and open YouTube... GitHub too", "Quit Spotify and open YouTube. Nah.", "close all my tabs and open YouTube unlike GitHub", "quit it", "kill that", "close this tab and find me a video - or wait", "close all tabs and search for flights in an hour", "close all my tabs, open a new tab", "close one of my github tabs", "close a github tab", "close the tab I opened yesterday", "close the tab playing music", "close my account on this page", "close all open issues on github", "read it and then close the tab", "close it later", "close this tab when the video is over", "should I close this tab", "I want to know how to close this tab", "you can close this tab if you want", "close Spotify and let YouTube stay", "close this github tab"] { #expect(Words.closings(s).isEmpty, "\(s) \(Words.closings(s))") }
        for s in ["close the other tabs", "close all other tabs", "Close all the other tabs, please.", "close the rest of my tabs", "close every other tab in Safari", "close every other tab"] { #expect(Words.closings(s) == [.others(keep: [], everywhere: false)], "\(s) \(Words.closings(s))") }
        #expect(Words.closings("close the other tab").isEmpty && Words.quick("close the other tab") == nil && Words.quick("close every other tab") == .closeOthers, "nobody knows which one")
        for s in ["close all tabs except my current tab", "close all tabs but this", "close all my tabs except this one", "close all tabs except for the one I'm on", "close every tab but the current one"] { #expect(Words.closings(s) == [.others(keep: [], everywhere: true)], "\(s) \(Words.closings(s))") }
        for (s, k) in [("close all tabs except youtube", ["youtube"]), ("Close all my tabs except the GitHub one", ["github"]), ("close all tabs but github, gmail and You Tube", ["github", "gmail", "you tube"]), ("close all tabs except docs.google.com", ["docs.google.com"]), ("close all tabs except google docs", ["google docs"]), ("close all my open tabs apart from github and play some music", ["github"])] { #expect(Words.closings(s) == [.others(keep: k, everywhere: true)], "\(s) \(Words.closings(s))") }
        #expect(Words.quick("close all the other tabs") == .closeOthers && Words.quick("close the other tabs please") == .closeOthers && Words.quick("close all tabs except youtube") == nil && Words.quick("close all my tabs") == .closeAll)
        // And here only what they did say.
        for (s, w, tab) in [("close the github tab in Safari", "Safari", false), ("close the tab about Notes", "Notes", false), ("close the github tab", "the", true), ("close the github tab", "tab", true), ("close the github tab in safari", "in", true), ("close this tab and find me a video on youtube", "youtube", true)] { #expect(!Words.isNamed(w, in: Words.closings(s), tab: tab), "\(w) in \(s): \(Words.closings(s))") }
        for s in ["close the github tab", "close github", "close the tab about github"] { #expect(!Words.isNamed("github", in: Words.closings(s), tab: true, count: 2), "one said, two open: \(s)") }
        for s in ["close all my youtube tabs", "close this account"] { #expect(!Words.closings(s).contains(.thisTab) && !Words.closings(s).contains(.allTabs), "\(s) \(Words.closings(s))") }
    }
    @Test func allButSome() async throws {
        let safari = safari()
        try await many(safari)
        var asked: [String] = []
        let f = front(safari, sure: { q, _ in asked.append(q); return false })
        // One of the names may have been heard wrong. Then nothing closes.
        let r = try await f.tabs(.closeOthers, "youtube", goal: "close all tabs except youtube and githup")
        #expect(r.failed && r.text.contains("nothing was closed") && safari.pages.count == 6 && asked.isEmpty)
        #expect(try await f.tabs(.closeOthers, "youtube", goal: "clean up and close what I don't need for YouTube").text == "I closed nothing: the user doesn't want that." && asked == ["Close 4 tabs and keep “youtube”?"], "not said plainly")
        #expect(try await f.tabs(.closeOthers, goal: "show me youtube").failed && asked.count == 1)
        // The model gives other words than the user. Theirs count.
        #expect(try await f.tabs(.closeOthers, "paper", goal: "close all tabs except youtube and paper").text.hasPrefix("Closed 3 tabs.") && safari.pages.map(\.address).allSatisfy { $0.contains("youtube") || $0.contains("paper") } && asked.count == 1)
        // The one in front, and only in its window.
        safari.add(u("https://other.example/start"), window: 9)
        safari.shown[7] = 2
        let one = safari.pages.filter { $0.window == 7 }[1].address
        // One of them closes while this waits for its turn, so the others have moved. The one in front stays, whatever comes of it.
        safari.add(u("https://first.example/start"), at: 0)
        safari.shown[7] = 3
        #expect(try await f.quick(.closeOthers, goal: "close the other tabs") { safari.pages.removeFirst(); safari.shown[7] = 2 }.done == false && safari.pages.contains { $0.address == one })
        #expect(try await f.quick(.closeOthers, goal: "close the other tabs") {}.text == "Closed 2 tabs." && safari.pages.map(\.address) == [one, "https://other.example/start"])
        #expect(try await f.quick(.closeOthers, goal: "close the other tabs") {}.text == "No other tab is open here.")
        let last = try await f.tabs(.closeOthers, goal: "close all tabs except this one").text
        #expect(last == "Closed 1 tab. I kept the one in front of you.")
        #expect(safari.pages.map(\.address) == [one] && asked.count == 1, "\(safari.pages.map(\.address)) \(asked)")
    }
    /// "Close this tab" means the one in front when it is said, also when it has to wait for its turn.
    @Test func theTabInFrontWhenTheySayIt() async throws {
        let safari = safari()
        try await many(safari)
        safari.shown[7] = 4
        let r = try await front(safari).quick(.closeTab, goal: "close this tab") { safari.shown[7] = 1 }
        #expect(r.done && r.text == "Closed 1 tab." && safari.pages.count == 5 && !safari.pages.contains { $0.address.contains("paper") })
    }
    /// Which windows are private can't be told, so new pages get a window of their own, and there is no list. A tab they name is shown at once.
    @Test func whilePrivateWindowsCantBeTold() async throws {
        let safari = safari()
        try await many(safari)
        let f = front(safari, knowsPrivate: false, sure: { _, _ in Issue.record("asked"); return false }), s = session(f, "look at the page in front of me and at the paper one")
        safari.shown[7] = 4
        #expect(try await s.open("", tab: "").text.contains("The bridge"))
        #expect(try await f.tabs(.show, "paper", goal: "show the paper").text.contains("in front of the user") && safari.isSeen(7))
        _ = try await s.open("https://paper.example/note")
        #expect(safari.pages.last?.window == 10, "a window of its own")
        #expect(try await f.tabs(.list, goal: "what is open").failed)
    }
    @Test func theListLeavesOutWhatIsNobodysBusiness() async throws {
        let safari = safari()
        try await many(safari)
        let t = try await front(safari).tabs(.list, goal: "what is open").text
        #expect(t.contains("\"News\"") || t.contains("“News”"), "\(t)")
        #expect(!t.contains("chase") && !t.contains("secret") && !t.contains("Private things"), "\(t)")
        #expect(t.contains("- mail.google.com"), "only the site")
        #expect(try await front(safari, knowsPrivate: false).tabs(.list, goal: "").failed)
        #expect(!safari.log.contains("run"), "nothing is read in any of them")
    }
    @Test func closingOnlySomeIsNotSuccess() async throws {
        let safari = safari(), f = front(safari)
        try await many(safari)
        let refused = try await f.tabs(.closeAll, goal: "close everything")
        #expect(refused.failed && safari.pages.count == 6)
        safari.stuck = true
        let all = try await f.quick(.closeAll, goal: "close all tabs") {}
        #expect(all.done && all.text.hasPrefix("Closed 5 of 6 tabs."), "what they want after it goes on, and they hear that one stayed")
        let last = try await f.tabs(.closeAll, goal: "close all tabs")
        #expect(last.failed && last.text.contains("still open") && safari.pages.count == 1)
        #expect(try await !f.quick(.closeAll, goal: "close all tabs") {}.done)
        safari.stuck = false
        safari.add(u("https://paper.example/news"))
        safari.stuck = true
        #expect(try await f.tabs(.closeAll, goal: "close all tabs").failed, "the model has to look")
    }
    /// "Close all my tabs" is all of them, private ones too, and nobody asks again. Without it said like that, it is asked.
    @Test func closingAll() async throws {
        let safari = safari()
        try await many(safari)
        #expect(try await front(safari).tabs(.closeAll, goal: "find a recipe").failed && safari.pages.count == 6)
        var asked = ""
        let f = front(safari, sure: { q, _ in asked = q; return false })
        #expect(try await f.tabs(.closeAll, goal: "close everything").text == "I closed nothing: the user doesn't want that." && asked == "Close all 6 tabs in Safari?" && safari.pages.count == 6)
        asked = ""
        safari.stuck = true
        #expect(try await f.tabs(.closeAll, goal: "close all tabs").text.hasPrefix("Closed 5 of 6 tabs."))
        safari.stuck = false
        #expect(try await f.tabs(.closeAll, goal: "close all my tabs").text == "Closed 1 tab." && asked.isEmpty && safari.pages.isEmpty)
        #expect(try await f.tabs(.closeAll, goal: "close all tabs").text == "Safari has no open tabs.")
        #expect(!safari.log.contains("run"))
    }
    @Test func privateWindowsByTheirName() {
        for n in ["Private Browsing", "Example Domain, Private Browsing"] { #expect(PrivateWindow.isOne(n)) }
        for n in ["Private Browsing explained", "Example Domain", "", "Ada — Start Page"] { #expect(!PrivateWindow.isOne(n)) }
    }

    // MARK: Words, sound and switches

    @Test func saidAndDoneWithoutAModel() {
        let all: [(Words.Quick, [String])] = [
            (.media(.pause), ["Pause", "pause it", "pause the song that is playing in this browser", "please pause the music", "can you pause this video", "pause the video I'm watching", "stop the music", "pause whatever's playing", "hey, pause the song for a second", "pause the music in the background"]),
            (.media(.play), ["play", "Resume the video", "unpause it", "play the video again", "continue the music", "play the youtube video", "resume spotify"]),
            (.media(.next), ["skip this song", "next song", "play the next track", "skip"]), (.media(.previous), ["previous song", "go back to the previous track"]),
            (.closeAll, ["Close all browser tabs", "close all my tabs", "please close all of the open tabs in Safari", "close every tab", "close all the tabs I have open"]),
            (.closeTab, ["close this tab", "Close the current tab."]), (.nextTab, ["next tab", "go to the next tab"]), (.previousTab, ["switch to the previous tab"]),
        ]
        for (q, some) in all { for s in some { #expect(Words.quick(s) == q, "\(s)") } }
        for s in ["pause the video and open youtube", "play despacito", "play youtube", "Play Spotify", "play the song Hello by Adele", "close all tabs except youtube", "close all my YouTube tabs", "continue", "stop", "resume", "start", "next", "skip the introduction", "close the window", "play", "pause the download"].dropLast(2) + ["pause the download"] { #expect(Words.quick(s) == nil, "\(s)") }
    }
    /// "Skip it" may be about the song or about anything else in front of them.
    @Test func whatIsAboutTheSoundOnlyWhenThereIsSome() {
        for s in ["skip", "Skip it.", "skip this one", "next one", "hold it"] where Words.quick(s) != nil { #expect(Words.saysNoPlayer(s), "\(s)") }
        #expect(Words.quick("skip it") != nil)
        for s in ["next song", "pause", "pause it", "skip this song", "resume the video", "pause the video", "play", "close all tabs", "mute"] { #expect(!Words.saysNoPlayer(s), "\(s)") }
        for s in ["play music on Spotify", "play the video on YouTube", "start the music on spotify please", "play Spotify music", "play my Spotify playlist", "play YouTube music", "Play my YouTube playlist", "Play YouTube videos", "Play my Spotify podcast"] { #expect(Words.quick(s) == nil, "\(s): \(String(describing: Words.quick(s)))") }
    }
    @Test func inFrontUnlessTheySayOtherwise() {
        for s in ["I won't start before Monday, find me a flight", "find a movie I haven't watched yet", "don't play the video", "the page won't open, try another one", "why is my mac so slow it wouldn't open Word this morning", "why is it so hard not to show emotion", "why does safari load the page but not show images", "why does the link flash but not open in safari", "did Sam reply and if not open gmail", "is it in stock and if not open Target", "was my email answered and if not open Mail", "is the flight on time and if not show me other flights", "why does the menu blink but not show the pictures", "why does the app bounce in the dock and not open", "why is the screen on and still not showing anything", "um why does this app open and then not show my notes"] { #expect(Words.background(s) != true, "\(s)") }
        for s in ["no, let me see it, not in the background", "always show it, except when I ask for the background", "do it on my screen instead of in the background", "stop doing that in the background", "Don't open a new tab, use this one"] { #expect(Words.background(s) == false, "\(s)") }
        for s in ["what is running in the background", "how is the task in the background going", "is that still working in the background"] { #expect(Words.background(s) == nil, "\(s)") }
        for s in ["Find me a flight in the background", "in the background, look up the weather", "keep it running in the background", "leave that working in the background", "look up this word, don't open a new tab", "find me a flight, don't open a new tab", "don't open any page", "why is my order late but not open the page", "why is my order late but not take me there", "why is my order late but not to open the page", "why is it late and if you don't know don't open it", "why is the train late but not show me the page", "why did it get so cold and not pull up a site", "what does it cost but let me open it myself", "what does it cost and it shouldn't open on my screen", "what does it cost and you should not open the page", "what does it cost and you should never open the page", "what does it cost but I'd like you not to open it", "what does it cost but try not to open it", "what does it cost and it's better not to open it", "what does it cost but not open it", "what does it cost but if possible not open the page", "what is the price and when you find it never open the page", "what does it cost and is it possible not to open the page", "what is the score right now but not bring up the page", "why is it down but you should not open it", "why does it cost so much and don't open the page"] { #expect(Words.background(s) == true, "\(s)") }
    }
    /// What they are building on this Mac comes to the front like any page, and no script runs there.
    @Test func theirOwnServerIsOnlyShown() async throws {
        let b = safari(), f = front(b)
        #expect(try await f.show(u("http://localhost:3000")).isThere)
        #expect(b.pages.last?.address.hasPrefix("http://localhost:3000") == true && !b.log.contains("run"), "\(b.log)")
    }
    @Test func pauseThatDidNotWork() async throws {
        // Another player starts, or the same one can be heard for a while longer.
        for (after, works, words) in [([5, 6] as Set<pid_t>, false, "took it back"), ([5], true, "still hear")] {
            var pressed = 0
            let f = Front(safari: safari(), knowsPrivate: true, media: { m in
                pressed = 0
                return try await Media.run(m, sounding: { pressed == 1 ? after : [5] }, press: { pressed += 1 }, within: 0)
            }, turn: { _, _ in false }, sure: { _, _ in false })
            let quick = try await f.quick(.media(.pause), goal: "pause") {}
            #expect(quick.done == works && quick.text.contains(words), "\(quick)")
            #expect(try await f.play(.pause).failed == !works)
        }
    }
    @Test func soundOnlyAsItReallyIs() async throws {
        var on: Set<pid_t> = [5], pressed = 0
        func run(_ m: Media, _ does: @escaping () -> Void) async throws -> String { try await Media.run(m, sounding: { on }, press: { pressed += 1; does() }, within: 0.4) }
        #expect(try await run(.pause) { on = [] } == "Paused." && pressed == 1)
        #expect(try await run(.pause) { on = [5] } == "Nothing is playing right now." && pressed == 1, "the same key would start something")
        #expect(try await run(.play) { on = [5] } == "Playing.")
        #expect(try await run(.play) {} == "It’s playing already." && pressed == 2)
        #expect(try await run(.pause) {}.contains("still hear"))
        pressed = 0
        await #expect(throws: Media.NotPaused.self) { try await run(.pause) { on = pressed == 1 ? [5, 6] : [5] } }
        #expect(pressed == 2)
        on = []
        #expect(try await run(.play) {} == Media.nothing)
        // The model hears what it can do then.
        var f = Front(safari: safari(), knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in Media.nothing }, turn: { _, _ in false }, sure: { _, _ in false })
        let r = try await f.play(.play)
        #expect(r.failed && r.text.contains("press play there"))
        f = front(safari())
        #expect(try await !f.play(.play).failed)
    }
    @Test func aSettingsPageThatDoesNotOpen() async throws {
        var apps = Front.Apps()
        apps.settings = { _ in false }
        let f = Front(safari: safari(), knowsPrivate: true, apps: apps, turn: { _, _ in false }, sure: { _, _ in false })
        let r = try await f.quick(.settings(.wifi), goal: "open the wifi settings") {}
        #expect(!r.done && r.text.contains("didn't open"))
    }
    @Test func aMissingSwitchIsWaitedFor() async throws {
        let safari = safari()
        safari.missing = .automation
        var asked: [Switch] = []
        let p = PatientSafari({ safari }, turnOn: { w, isOn in
            asked.append(w)
            #expect(await !isOn())
            safari.missing = safari.missing == .automation ? .javascript : nil
            return await isOn()
        })
        let s = try await SafariSurface(u("https://paper.example/news"), bridge: p)
        #expect(asked == [.automation] && safari.pages.count == 1, "and then the same thing goes on")
        try await s.settle()
        #expect(try await s.kind() == .signedOut && asked == [.automation, .javascript])
        // Not now: said once, and not asked again in this task.
        safari.missing = .automation
        var added = 0
        let switches = Switches(said: { added }) { w, _ in asked.append(w); return false }
        // The second one is for the model that goes on when the first one is stuck.
        for no in [PatientSafari({ safari }, turnOn: switches.turnOn), PatientSafari({ safari }, turnOn: switches.turnOn)] { do { _ = try await no.tabs(); Issue.record("it went on") } catch { #expect("\(error)".contains("isn’t switched on")) } }
        #expect(asked.count == 3)
        added = 1 // "ok, do it"
        #expect(try await !switches.turnOn(.automation) { true } && asked.count == 4)
    }
    /// "Pause the music", with Safari in front and not allowed yet: the wish doesn't need it, so nobody asks.
    @Test func whatNeedsNoSafariAsksForNoSwitch() async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "") }
        defer { d.stopAll() }
        let safari = safari()
        safari.add(u("https://mine.example/start"))
        safari.missing = .automation
        var asked: [Switch] = []
        let p = PatientSafari({ safari }, turnOn: { w, _ in asked.append(w); return false })
        let j = d.add("Pause the music", from: "You", byUser: true)
        let f = Front(safari: p, knowsPrivate: true, media: { _ in "Paused." }, turn: { _, _ in false }, sure: { _, _ in false }, scene: Scene(desk: d), id: j.id)
        #expect(try await f.quick(.media(.pause), goal: j.goal) {}.done)
        _ = await f.place()
        f.glance() // they add something
        _ = await f.place()
        #expect(asked.isEmpty)
        // What does need it still asks.
        #expect(try await f.tabs(.close, goal: "close this tab").failed && asked == [.automation])
    }
    /// With Safari closed nobody can tell whether the switch is on. It looked as if it were, and the card came and went every second.
    @Test func aSwitchThatCantBeSeenIsntAskedForAllTheTime() async throws {
        let safari = Closed()
        var cards = 0
        let p = PatientSafari({ safari }, turnOn: { _, isOn in
            cards += 1
            for _ in 0..<40 { if await isOn() { return true }; try await Task.sleep(for: .milliseconds(10)) }
            return false
        })
        p.looksAgainAfter = 60 // far longer than the 40 looks take, also on a slow Mac
        do { _ = try await p.open(u("https://a.example/"), alone: true); Issue.record("it opened") } catch {}
        #expect(cards == 2, "\(cards) cards")
        // Switched on: it goes on by itself, also with Safari closed.
        safari.refuses = false
        #expect(try await p.open(u("https://a.example/"), alone: true) == SafariTab(window: 1, index: 1))
    }
    /// Safari isn't running: there is a list of its tabs, an empty one, but opening one is refused.
    private final class Closed: SafariBridge {
        var refuses = true
        func open(_: URL, alone _: Bool) async throws -> SafariTab { if refuses { throw Missing(.automation) }; return .init(window: 1, index: 1) }
        func open(_ u: URL, in _: Int) async throws -> SafariTab { try await open(u, alone: true) }
        func glance() async -> (tab: OpenTab, count: Int)? { nil }
        func tabs() async throws -> [OpenTab] { [] }
        func at(_: SafariTab) async throws -> (address: String, others: [String])? { nil }
        func go(_: URL, in _: SafariTab, from _: String) async throws {}
        func show(_: SafariTab, from _: String) async throws {}
        func run(_: String, in _: SafariTab) async throws -> String? { nil }
        func close(_: [OpenTab]) async throws {}
        var isInFront: Bool { false }
        func isSeen(_: Int) -> Bool { false }
        func isNear(_: Int) -> Bool { false }
        var sincePressed: Double { .infinity }
    }
    /// "Read what Sam wrote" asks for the messages. What somebody has said about something may be in the news.
    @Test func whatSomebodyHasWrittenToThem() {
        let chat = u("https://web.whatsapp.com/"), mail = u("https://mail.google.com/mail/u/0")
        for s in ["Read what Sam wrote me", "read me what Anna Lee said to me yesterday", "did he write back", "Has Sam answered me yet?", "what did my boss write back?", "tell me what Sam sent me", "see if she wrote me", "has my sister replied", "did he text me", "did my mom text me", "did she reply to me", "did sam write to me", "did he write back about the lease", "open the link Sam sent me", "check the file my boss sent me", "did he text me back"] { #expect(Meant.messages(at: chat, in: s) && Meant.messages(at: mail, in: s) && Meant.messages(app: "Messages", in: s), "\(s)") }
        for s in ["show me what Trump said today", "see what Apple said", "tell me what Trump wrote", "Has Apple responded?", "Amazon sent me the wrong size, find out how to return it", "the school sent me a letter, look up what it means", "what did the president say about taxes", "read what Hemingway wrote in 1926", "find the article Sam wrote about bridges", "look up who wrote this song", "don't read what Sam wrote", "answer this question", "write back in time", "did they write about the war", "has he replied to my comment on YouTube"] { #expect(!Meant.messages(at: chat, in: s) && !Meant.messages(app: "Messages", in: s), "\(s)") }
        for s in ["Did Mom text me?", "has Alex messaged me yet", "send a text to Alex", "write Sam a quick text", "shoot him a text that I'm late", "send my mom a text", "send John Smith a text", "send a text", "send a quick text", "did Sam text", "did Sam text yet"] { #expect(Meant.messages(app: "Messages", in: s), "\(s)") }
        for s in ["send a text file to the printer", "find a text field", "did the text change?", "write a short text about cats", "send the text document", "did the text yet appear"] { #expect(!Meant.messages(app: "Messages", in: s), "\(s)") }
    }
    @Test func whatTheirMessagesAreAbout() {
        let chat = u("https://web.whatsapp.com/")
        for s in ["did he reply about the invoice", "did she answer about Friday", "did he write to me about the lease", "did they respond yet"] { #expect(Meant.messages(at: chat, in: s), "\(s)") }
        for s in ["did they write about the war", "has she written about cooking"] { #expect(!Meant.messages(at: chat, in: s), "\(s)") }
        for (p, s) in [(.wallpaper, "change my Mac’s background"), (.storage, "my MacBook’s full"), (.storage, "my laptop's almost full"), (.clock, "the time’s wrong"), (.clock, "my times wrong"), (.storage, "my macs full")] as [(SettingsPage, String)] { #expect(p.isMeant(in: s), "\(s)") }
        for s in ["email Sam, do it later", "message John Smith, do it later"] { #expect(Words.later(s) != nil, "\(s)") }
    }
    /// "Don't check Gmail, check Outlook": the no ends where the next wish begins, and not in a list of what they don't want.
    @Test func aNoEndsWhereTheNextWishBegins() {
        let gmail = u("https://mail.google.com/mail/u/0"), outlook = u("https://outlook.live.com/mail/")
        #expect(Meant.messages(at: outlook, in: "Don't check Gmail, check Outlook") && !Meant.messages(at: gmail, in: "Don't check Gmail, check Outlook"))
        for s in ["don't use gmail, please open outlook", "don't check gmail, check outlook for anything from Sam", "don't check gmail, go to outlook for anything from Sam"] { #expect(Meant.messages(at: outlook, in: s) && !Meant.messages(at: gmail, in: s), "\(s)") }
        // Said later, each of them takes the first one back.
        for s in ["skip gmail, check outlook", "ignore gmail, check outlook", "not gmail, check outlook", "don't bother with gmail, check outlook", "don't check gmail, check outlook", "never mind gmail, check outlook"] { #expect(!Meant.messages(at: gmail, in: "check gmail\n" + s), "\(s)") }
        for s in ["never mind my mail, open youtube", "skip gmail", "Skip Gmail.", "ignore gmail", "nvm gmail", "not gmail", "don't bother with gmail", "don't bother with my mail"] { #expect(!Meant.messages(at: gmail, in: "check my mail\n" + s), "\(s)") }
        for s in ["skip emails from Bob", "skip spam emails", "don't email anybody", "don't reply", "skip the first one"] { #expect(Meant.messages(at: gmail, in: "check my mail\n" + s), "\(s)") }
        for s in ["don't read my mail, open my messages or look at my photos", "don't touch my files, read my mail or anything", "never open my mail, check my inbox or reply to anybody", "Do not, under any circumstances, open my mail", "don't, please, read my mail", "don't touch my files, open my mail, look at my photos", "don't open my mail", "Don't look at my files, check my mail or messages", "Don't look at my photos, check my mail or my notes", "Never look at my photos, read my mail and check my messages", "Don't go through my notes, read my messages without asking", "do not under any circumstances, open my mail", "should not ever, open my mail", "don't open any files, read any mail", "don't look at my files, read my mail under any circumstances", "don't look at my files, read my mail/messages", "never look at my photos, read my mail", "find a flight to Rome and get back to me"] { #expect(!Meant.messages(at: gmail, in: s) && !Meant.messages(app: "Messages", in: s), "\(s)") }
    }
    /// With the comma that dictation puts there, and for pages of settings by what they are for.
    @Test func smallThingsAsTheyAreSaid() {
        for s in ["pause, please", "Pause the video, please.", "next song, thanks"] { if case .media? = Words.quick(s) {} else { Issue.record("\(s)") } }
        #expect(Words.quick("turn it down, please") == Words.quick("turn it down") && Words.quick("close all tabs, thank you") == .closeAll && Words.quick("pause, please open youtube") == nil)
        for (p, s) in [(.bluetooth, "Connect my AirPods"), (.storage, "Check disk space"), (.about, "What macOS version am I on?"), (.clock, "change the time zone"), (.updates, "is my Mac up to date"), (.wifi, "open the wifi settings"), (.displays, "make the text on my screen bigger"), (.about, "open about this mac"), (.wallpaper, "where do i change my desktop background"), (.wallpaper, "change my background"), (.clock, "where do i change the time"), (.clock, "my mac has the wrong time"), (.clock, "change the date on my Mac"), (.battery, "turn on low power mode"), (.sound, "change my output device"), (.accounts, "show me my accounts on this Mac"), (.storage, "how much space do I have left")] as [(SettingsPage, String)] { #expect(p.isMeant(in: s), "\(s)") }
        for (p, s) in [(.about, "find a video about cats"), (.clock, "what time does the library close"), (.general, "read the general terms of this page"), (.wallpaper, "find it in the background"), (.battery, "find out who is in power"), (.about, "tell me about this page")] as [(SettingsPage, String)] { #expect(!p.isMeant(in: s), "\(s)") }
        #expect(Knob.volume(.on).isMeant(in: "open Spotify and lower it") && !Knob.volume(.on).isMeant(in: "find a lower price"))
    }
    /// What the user's own task needs comes before an agent's question, however old that one is.
    @Test func theirOwnQuestionComesFirst() async throws {
        let desk = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }
        let mine = desk.add("mine", from: "You", byUser: true).id
        var all: [Task<Bool, Error>] = []
        func ask(_ k: Question.Kind, _ who: String, _ text: String, _ job: Int? = nil) async throws {
            let n = desk.questions.count
            all.append(Task { try await desk.ask(k, who: who, text, "", job: job) })
            for _ in 0..<200 where desk.questions.count == n { try await Task.sleep(for: .milliseconds(5)) }
        }
        try await ask(.approve, "Codex", "old")
        #expect(desk.question?.text == "old")
        try await ask(.help, "Codex", "help")
        try await ask(.yourTurn, "Understudy", "sign in", mine)
        #expect(desk.asking.map(\.text) == ["sign in", "old", "help"] && desk.shown.map(\.text) == ["sign in", "old"], "signing in takes a while, so the next yes or no stands under it")
        try await ask(.approve, "Understudy", "send it", mine)
        #expect(desk.question?.text == "send it" && desk.shown.count == 1)
        desk.inFront(mine)
        _ = desk.askForScreen(who: "Codex", reason: "screen", minutes: 1)
        #expect(!desk.asking.contains { $0.kind == .screen }, "not while a task of theirs is in front")
        for q in desk.questions { desk.answer(q.id, false) }
        for t in all { _ = try? await t.value }
        desk.stopAll()
    }
    /// Of the user's own tasks: only mail and messages that they haven't named, once in a task.
    @Test func onlyTheirMailIsAskedAbout() async throws {
        var asked: [String] = []
        func login(_ wish: String) -> Session.Login {
            let s = Session(askedByUser: true, front: front(self.safari()), opener: { _ in throw Failure("nothing opens here") }, ask: { _, _ in false })
            s.wish = wish
            return Front.login(isMeant: { s.isMeant($0, $1) }) { k, _, d in asked.append("\(k) \(d)"); return true }
        }
        let one = login("look up the order number")
        #expect(try await one("github.com", "to look", "github.com/ada") && asked.isEmpty)
        for _ in 0..<2 { #expect(try await one("google.com", "to read", "mail.google.com/mail") && asked == ["safariOnce mail.google.com"]) }
        #expect(try await one("mine.example", "", "mine.example/messages") && asked.last == "safariOnce mine.example messages")
        #expect(try await login("look up the order number")("google.com", "to read", "mail.google.com/mail") && asked.count == 3, "each task by itself")
        #expect(try await login("look up the order number in my email")("google.com", "to read", "mail.google.com/mail") && asked.count == 3)
        await #expect(throws: Failure.self) { _ = try await one("chase.com", "", "chase.com/") }
    }
    /// Nobody can use the permission for Safari by starting our helper.
    @Test func theHelperWorksForTheAppAlone() {
        var ends: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        _ = write(ends[0], "x", 1)
        #expect(!Peer.isStarter(ends[1]))
        ends.forEach { close($0) }
        // Nor by turning into this app after having started it.
        #expect(Peer.isStillStarter && Peer.version(getppid(), at: 32) == Peer.version(getpid(), at: 36) && Peer.version(1, at: 32) != Peer.version(getpid(), at: 36))
    }
    @Test func theVoiceSaysWhatWasReadBefore() {
        #expect(Session.carried("to look it up · after reading mine.example and google.com") == "after reading mine.example and google.com" && Session.carried("to look it up") == nil)
    }
    @Test func appsOnlyByName() {
        #expect(Front.isNamed("Microsoft Word", in: "open word please") && Front.isNamed("Notes", in: "open my notes app") && !Front.isNamed("Microsoft Word", in: "open microsoft excel") && !Front.isNamed("Terminal", in: "open notes") && !Front.isNamed("Notes", in: "open the notesapp site"))
        #expect(Front.isNamed("zoom.us", in: "mute me in Zoom") && Front.isNamed("Roblox Studio", in: "press play in roblox studio") && Front.isNamed("ChatGPT", in: "ask chat gpt"))
        #expect(!Front.isNamed("Messages", in: "there is an error message, close it") && !Front.isNamed("Font Book", in: "close the book") && !Front.isNamed("Photo Booth", in: "open the photo") && !Front.isNamed("QuickTime Player", in: "pause the player"))
    }

    // MARK: The queue

    /// Between an agent's turn and the user's task: theirs is on at once, and the agent goes on afterwards with the time it had left.
    @Test func anAgentsTurnStepsAside() async throws {
        var desk: Desk!, moved: [Bool] = []
        desk = Desk(file: nil) { j, _ in
            try? await Task.sleep(for: .seconds(0.4))
            return .init(state: .done, answer: "")
        }
        desk.isFront = { _ in true }
        desk.turnMoved = { moved.append($0); if !$0 { desk.resumeTurn() } } // as the app does
        let t = desk.askForScreen(who: "Claude", reason: "to look", minutes: 1)
        desk.giveScreen(minutes: 1)
        let until = try #require(desk.turn?.until)
        #expect(desk.turn?.id == t.id)
        let a = desk.add("mine", from: "You", byUser: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(desk.isUserWatching && desk.isTurnAside && desk.turn?.isPaused == true && moved == [true])
        #expect(await desk.wait(a.id, seconds: 3)?.state == .done)
        #expect(!desk.isTurnAside && desk.turn?.id == t.id && desk.turn?.isPaused == false && moved == [true, false] && desk.turn!.until!.timeIntervalSince(until) > 0.3)
        // One that only waits isn't even asked about meanwhile.
        desk.takeBack()
        let b = desk.add("mine again", from: "You", byUser: true)
        try await Task.sleep(for: .milliseconds(100))
        let n = desk.askForScreen(who: "Codex", reason: "to look", minutes: 1)
        #expect(desk.isUserWatching && desk.question == nil && desk.turn(n.id)?.state == .waiting)
        #expect(await desk.wait(b.id, seconds: 3)?.state == .done)
        #expect(desk.question?.kind == .screen)
    }
    /// One that goes on out of sight right away doesn't hold it up.
    @Test func anAgentsTurnGoesOnBesideAHiddenTask() async throws {
        var desk: Desk!, isOver = false
        desk = Desk(file: nil) { j, _ in
            if j.goal == "hidden" { while !isOver { try? await Task.sleep(for: .milliseconds(20)) } } else { try? await Task.sleep(for: .milliseconds(200)) }
            return .init(state: .done, answer: "")
        }
        desk.isFront = { $0.goal != "hidden" }
        desk.turnMoved = { if !$0 { desk.resumeTurn() } }
        desk.giveScreen(minutes: 1)
        let t = desk.askForScreen(who: "Claude", reason: "to look", minutes: 1)
        let a = desk.add("front", from: "You", byUser: true), b = desk.add("hidden", from: "You", byUser: true, after: a.id)
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.isTurnAside)
        #expect(await desk.wait(a.id, seconds: 3)?.state == .done)
        try await Task.sleep(for: .milliseconds(300))
        #expect(desk.job(b.id)?.state == .working && !desk.isTurnAside && desk.turn(t.id)?.isPaused == false)
        isOver = true
        #expect(await desk.wait(b.id, seconds: 3)?.state == .done)
    }
    @Test func aQuestionThatAnswersItself() async throws {
        var isThere = false
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        desk.looksEvery = 0.05
        async let yes = desk.ask(.yourTurn, who: "Understudy", "I’ll go on once you’re in.", "example.edu", until: { isThere })
        try await Task.sleep(for: .milliseconds(200))
        #expect(desk.question?.kind == .yourTurn)
        isThere = true
        #expect(try await yes && desk.question == nil)
    }

    @MainActor private final class TabsMock: SafariBridge {
        var urls = ["https://first.example/", "https://second.example/"]
        var isInFront = true, sincePressed = 10.0, closesOther = false
        /// What happens while the list is read, by how often it was.
        var whenRead: (Int) -> Void = { _ in }, reads = 0
        func tabs() async throws -> [OpenTab] {
            reads += 1
            whenRead(reads)
            return urls.enumerated().map { OpenTab(tab: .init(window: 1, index: $0.offset + 1), address: $0.element, title: "", isShown: $0.offset == 0, isPrivate: false) }
        }
        func close(_ some: [OpenTab]) async throws {
            if closesOther { urls.removeLast(); return }
            for t in some.reversed() where urls.indices.contains(t.tab.index - 1) && urls[t.tab.index - 1] == t.address { urls.remove(at: t.tab.index - 1) }
        }
        func open(_ url: URL, alone: Bool) async throws -> SafariTab { fatalError() }
        func open(_ url: URL, in window: Int) async throws -> SafariTab { fatalError() }
        func at(_ tab: SafariTab) async throws -> (address: String, others: [String])? { nil }
        func go(_ url: URL, in tab: SafariTab, from: String) async throws { fatalError() }
        func show(_ tab: SafariTab, from: String) async throws { fatalError() }
        func run(_ script: String, in tab: SafariTab) async throws -> String? { nil }
        func isSeen(_ window: Int) -> Bool { true }
        func isNear(_ window: Int) -> Bool { true }
    }

    @Test(arguments: ["No, just close this one", "Scratch that, open Notes instead", "Never mind, show me my calendar", "Not in the background, and keep the mail", "Don't open a new tab, use this one"])
    func aCorrectionWhileWaitingStopsQuickClose(_ correction: String) async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "") }
        defer { d.stopAll() }
        let scene = Scene(desk: d), s = TabsMock()
        let a = d.add("Close all tabs", from: "You", byUser: true)
        let f = Front(safari: s, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false }, scene: scene, id: a.id)
        let blocker = d.add("Use the cursor", from: "You", byUser: true)
        try await d.takeHands(blocker.id)
        let req = Task { try await f.quick(.closeAll, goal: a.goal) { d.inFront(a.id); try await d.takeHands(a.id) } }
        try await Task.sleep(for: .milliseconds(50))
        d.tell(a.id, correction)
        d.giveHands(blocker.id)
        var withdrew = false
        do { _ = try await req.value } catch is Withdrawn { withdrew = true }
        #expect(withdrew && d.hasOtherNews(a.id) && s.urls.count == 2)
    }
    /// Said while Safari's tabs are being read, which can take a moment. Wanting to see it holds nothing.
    @Test(arguments: [("Scratch that, open Notes instead", 2), ("No, not in the background", 0), ("ok, show me", 2), ("open it", 0)])
    func aCorrectionInTheLastMoment(_ said: String, _ left: Int) async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "") }
        defer { d.stopAll() }
        let s = TabsMock(), a = d.add("Close all tabs", from: "You", byUser: true)
        let f = Front(safari: s, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false }, scene: Scene(desk: d), id: a.id)
        _ = await f.place()
        let first = s.reads
        s.whenRead = { if $0 == first + 2 { d.tell(a.id, said) } }
        do { _ = try await f.quick(.closeAll, goal: a.goal) { try await d.takeHands(a.id) } } catch is Withdrawn {}
        #expect(s.urls.count == left)
    }

    @Test func closedOriginalTabLeavesNextTabAlone() async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "") }
        defer { d.stopAll() }
        let scene = Scene(desk: d), s = TabsMock()
        let a = d.add("Read this page", from: "You", byUser: true)
        let f = Front(safari: s, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false }, scene: scene, id: a.id)
        _ = await f.place()
        s.urls.removeFirst()
        let b = d.add("Close this tab", from: "You", byUser: true, with: a.id)
        let g = Front(safari: s, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false }, scene: scene, id: b.id)
        await #expect(throws: Failure.self) { _ = try await g.quick(.closeTab, goal: b.goal) { try await d.takeHands(b.id) } }
        #expect(try await g.tabs(.close, goal: "close this tab").failed)
        #expect(try await g.tabs(.closeOthers, goal: "close the other tabs").failed)
        #expect(s.urls == ["https://second.example/"])
    }

    /// The same page was open in a second window all along. That one isn't the tab they mean.
    @Test func aTabThatIsGoneIsNotLookedForInOtherWindows() async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "") }
        defer { d.stopAll() }
        let p = safari()
        for (a, w) in [("https://mine.example/start", 7), ("https://paper.example/news", 7), ("https://mine.example/start", 8), ("https://paper.example/old", 8)] { p.add(u(a), window: w) }
        func left() -> [String] { p.pages.map { "\($0.window) \($0.address)" } }
        func front() async -> Front { let f = Front(safari: p, knowsPrivate: true, turn: { _, _ in false }, sure: { _, _ in false }, scene: Scene(desk: d), id: 99); _ = await f.place(); return f }
        // Its page has gone on by itself, so it is still the tab in front of them.
        var f = await front()
        p.pages[0].address = "https://mine.example/start/4"
        #expect(try await !f.tabs(.close, goal: "close this tab").failed)
        #expect(left() == ["7 https://paper.example/news", "8 https://mine.example/start", "8 https://paper.example/old"])
        // They have closed it themselves. Nothing else goes, in either window.
        p.add(u("https://mine.example/start"), window: 7, at: 0)
        p.shown[7] = 1
        f = await front()
        p.pages.remove(at: 0)
        #expect(try await f.tabs(.close, goal: "close this tab").failed)
        #expect(try await f.tabs(.closeOthers, goal: "close the other tabs").failed)
        #expect(left() == ["7 https://paper.example/news", "8 https://mine.example/start", "8 https://paper.example/old"])
    }

    @Test func closingAnUnrelatedTabDoesNotPassAsSuccess() async throws {
        let s = TabsMock()
        s.closesOther = true
        let f = Front(safari: s, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false })
        let (done, _) = try await f.quick(.closeTab, goal: "Close this tab") {}
        #expect(!done && s.urls == ["https://first.example/"])
    }
}

/// What the user's own words already say, so that nobody asks them again.
@Suite struct MeantTests {
    private func u(_ s: String) -> URL { URL(string: s)! }
    @Test func sitesTheyName() {
        for (s, w) in [("youtube.com", "open up Sam's newest video on YouTube"), ("github.com", "look at my GitHub"), ("ebay.com", "check my orders on ebay"), ("netflix.com", "play something on netflix"), ("mine.example", "go to mine.example"), ("example.org", "open example dot org"), ("bestbuy.com", "how much is it at Best Buy?")] { #expect(Meant.names(s, in: w), "\(s) in \(w)") }
        // Anybody can have a site that is called like something people say.
        for (s, w) in [("weather.com", "how is the weather"), ("recipes.com", "find me some recipes"), ("evil.example", "open evil"), ("mail.com", "read my mail"), ("netflix.evil.example", "open netflix"), ("notgithub.com", "open github"), ("github.io", "open github"), ("youtube.com", "find a video, but not on youtube"), ("mine.example", "open mine.example.org")] { #expect(!Meant.names(s, in: w), "\(s) in \(w)") }
    }
    /// "names" in settings.json. A name counts only for its own site, and takes nothing away from the well-known ones.
    @Test func namesOfTheirOwn() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"voice": true, "names": {"my.example.edu": ["SchoolWeb", "weather", "my mail", "YouTube", "ab", "homedepot", "Home-Depot", "NY Times"]}}"#.utf8))
        #expect(s.voice && s.names.count == 1)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)) == s, "saving another setting keeps them")
        #expect(try JSONDecoder().decode(Settings.self, from: Data(#"{"voice": true, "names": ["schoolweb"]}"#.utf8)).voice, "a mistake there costs only the names")
        #expect(!Meant.names("example.edu", in: "check the timetable on schoolweb"))
        Meant.add(s.names)
        defer { Meant.add([:]) }
        #expect(Meant.names("example.edu", in: "check the timetable on schoolweb") && Meant.names("example.edu", in: "enter it at schoolweb", closely: true))
        #expect(!Meant.names("example.edu", in: "check the timetable, but don't look at schoolweb"))
        for w in ["how is the weather", "look in my mail", "open youtube", "go to ab", "open homedepot", "look on home-depot", "open the ny times"] { #expect(!Meant.names("example.edu", in: w), "\(w)") }
        for other in ["example.com", "schoolweb.example", "notexample.edu"] { #expect(!Meant.names(other, in: "check the timetable on schoolweb"), "\(other)") }
        #expect(Meant.names("youtube.com", in: "open youtube"))
        // "Open schoolweb" needs no model then, and goes to the very address.
        func open(_ s: String, app: String? = nil) -> Named? { Named.find(s) { _ in app } }
        #expect(open("open schoolweb") == .page(URL(string: "https://my.example.edu")!) && open("open the schoolweb website") == open("open schoolweb"))
        #expect(open("open youtube") == .page(URL(string: "https://www.youtube.com")!) && open("open the weather") == nil && open("open schoolweb", app: "/Applications/Schoolweb.app") == nil)
        Meant.add(["my.example.edu": ["schoolweb"], "www.example.com": ["schoolweb"], "chase.com": ["moneyplace"]])
        #expect(open("open schoolweb") == nil, "two sites by that name")
        if case .page(let u) = open("open moneyplace") { #expect(Rules.site(u, askedByUser: true) != nil, "what is off limits stays that") }
    }
    /// What they have said last wins, for sites and apps as well as for mail.
    @Test func whatTheyTookBack() {
        let later = "\nLater the user added: "
        for w in ["never mind GitHub, just the weather", "nevermind github, just the weather", "forget about GitHub", "actually don't use github", "nvm github, find it on npm", "not on GitHub", "skip GitHub please", "leave github out of it", "no, not GitHub", "nvm just open the weather", "use npm instead of github"] {
            #expect(!Meant.names("github.com", in: "look it up on github" + later + w) && !Meant.names("github.com", in: "look it up on github" + later + w, closely: true), "\(w)")
        }
        for w in ["don't sign out of GitHub", "do not post anything on GitHub", "don't forget to look at the newest one", "nvm just open the newest one", "just the first page", "the one with the most stars, not the others"] { #expect(Meant.names("github.com", in: "look it up on github" + later + w), "\(w)") }
        #expect(!Meant.names("github.com", in: "check my github, actually nvm just open the weather") && Meant.names("weather.com", in: "check my github, nvm go to weather.com") && Meant.names("github.com", in: "find the flight, nvm open my github"))
        #expect(Meant.names("github.com", in: "never mind GitHub, just the weather" + later + "ok, look at GitHub too"))
        #expect(Meant.names("telorix.com", in: "find me a table at telorix in the background and show it once it's booked, actually nvm just open up the page where telorix takes bookings"))
        #expect(!Meant.app("Notes", in: "write it in my notes" + later + "never mind the notes, just tell me") && Meant.app("Notes", in: "write it in my notes" + later + "don't delete any notes"))
        let mail = u("https://mail.google.com/mail/u/0/")
        for w in ["never mind Gmail, just the weather", "nevermind gmail, just the weather", "Nevermind the mail", "forget my mail", "nvm just open the weather", "leave my inbox alone"] { #expect(!Meant.messages(at: mail, in: "check my gmail" + later + w), "\(w)") }
        #expect(Meant.messages(at: mail, in: "don't forget to check my mail") && Meant.messages(at: mail, in: "look at my newest mail, nvm open the one from Bob") && !Meant.messages(at: mail, in: "check my mail, nvm just open the weather"))
    }
    /// Before it gets to know what was read elsewhere.
    @Test func sitesTheySendATaskTo() {
        for (s, w) in [("github.com", "check my github"), ("netflix.com", "put it on netflix"), ("nimbus.com", "enter it at nimbus"), ("nimbus.net", "enter it at nimbus.net"), ("docs.google.com/forms", "fill in the google form")] { #expect(Meant.names(s, in: w, closely: true), "\(s) in \(w)") }
        for (s, w) in [("nimbus.com", "summarize the email from Nimbus"), ("nimbus.net", "enter it at nimbus"), ("github.net", "open github"), ("sites.google.com", "search google for it")] { #expect(!Meant.names(s, in: w, closely: true), "\(s) in \(w)") }
        #expect(!Meant.names("github.net", in: "check my github"))
    }
    @Test func messagesTheyAskFor() {
        for (a, w) in [("https://mail.google.com/mail/u/0", "is there something new in my inbox"), ("https://mail.google.com/mail", "open gmail"), ("https://outlook.office.com/mail/", "summarize the email from Grace"), ("https://web.whatsapp.com/", "open whatsapp"), ("https://www.instagram.com/direct/inbox/", "answer my DMs on instagram"), ("https://discord.com/channels/1", "what did they say on discord")] { #expect(Meant.messages(at: u(a), in: w), "\(a) \(w)") }
        for (a, w) in [("https://mail.google.com/mail", "open google docs"), ("https://mail.google.com/mail", "find the newest video, don't look at my mail"), ("https://www.instagram.com/direct/inbox/", "open instagram"), ("https://web.whatsapp.com/", "read the news"), ("https://mail.google.com/mail", "answer the messages on discord")] { #expect(!Meant.messages(at: u(a), in: w), "\(a) \(w)") }
        #expect(Meant.messages(app: "Mail", in: "read my newest email") && Meant.messages(app: "Messages", in: "text Grace that I'm late") && Meant.messages(app: "Messages", in: "Text Grace that I'm late") && !Meant.messages(app: "Mail", in: "open my notes") && !Meant.messages(app: "Messages", in: "there is an error, look at it"))
        let mail = u("https://mail.google.com/mail/u/0/"), dms = u("https://www.instagram.com/direct/inbox/")
        for w in ["find the email address of the dean", "sign me up for the newsletter", "what's the weather outlook for tomorrow", "find it in my mail\nLater the user added: don't look in my mail"] { #expect(!Meant.messages(at: mail, in: w), "\(w)") }
        for w in ["what does this error message mean", "open chat gpt and ask it for a joke", "read my messages\nLater the user added: no, not my messages"] { #expect(!Meant.messages(at: dms, in: w) && !Meant.messages(app: "Messages", in: w), "\(w)") }
        // What isn't to be done with them takes no yes back, and what isn't to be looked at does.
        for w in ["read my mail\nLater the user added: don't send any emails", "summarize my inbox\nLater the user added: but don't delete any mails", "summarize my mail\nLater the user added: do not reply to the email yet", "summarize my mail\nLater the user added: don't be so slow, just check the mail"] { #expect(Meant.messages(at: mail, in: w), "\(w)") }
        for w in ["read my mail\nLater the user added: stay out of my inbox", "read my mail\nLater the user added: no, not my mail", "read my mail\nLater the user added: I don't want you to read my emails", "read my mail\nLater the user added: leave my inbox alone"] { #expect(!Meant.messages(at: mail, in: w), "\(w)") }
        #expect(Meant.messages(at: dms, in: "check my DMs\nLater the user added: never message anyone"))
        for w in ["find the invoice\nLater the user added: it's in my mail", "summarize my mail\nLater the user added: don't tell me about the mails from Bob", "don't look in my mail\nLater the user added: ok, look in my mail"] { #expect(Meant.messages(at: mail, in: w), "\(w)") }
    }
    @Test func appsTheyMean() {
        #expect(Meant.app("Notes", in: "write it down for me") && Meant.app("Microsoft Excel", in: "make a spreadsheet of it") && Meant.app("TextEdit", in: "open textedit") && !Meant.app("Notes", in: "find a flight") && !Meant.app("Script Editor", in: "summarize this"))
    }
    /// An address may carry only what they have said themselves.
    @Test func whatAnAddressTells() {
        let w = "find flights to Lisbon in March under 300 dollars"
        for a in ["https://a.example/search?q=flights+to+lisbon", "https://a.example/flights/lisbon/march?page=2", "https://www.a.example/", "https://a.example/news"] { #expect(Meant.isSaid(u(a), in: w), "\(a)") }
        for a in ["https://a.example/search?q=flights+ada", "https://lisbon-4711.a.example/", "https://a.example/news?a=12&b=34", "https://a.example/?q=%25", "https://a.example:8443/", "https://ada@a.example/", "https://a.example/flights#ada", "https://a.example/5551234", "https://a.example/l/i/s/b/o/n"] { #expect(!Meant.isSaid(u(a), in: w), "\(a)") }
    }
    @Test func whatIsTheirsAlone() {
        for a in ["https://www.youtube.com/watch?v=x", "https://en.wikipedia.org/wiki/Bridge", "https://www.google.com/search?q=bridge", "https://www.amazon.com/dp/B0"] { #expect(!Meant.isPersonal(u(a)), "\(a)") }
        for a in ["https://www.youtube.com/feed/history", "https://docs.google.com/document/1", "https://www.google.com/drive", "https://www.amazon.com/your-orders/orders", "https://mine.example/", "https://github.com/ada", "https://mail.google.com/mail", "https://www.amazon.com/a/addresses", "https://www.amazon.com/cpe/yourpayments/wallet", "https://www.amazon.com/progress-tracker/package", "https://www.airbnb.com/trips/v1", "https://www.booking.com/mytrips.html"] { #expect(Meant.isPersonal(u(a)), "\(a)") }
        // Without a sign of an account only what its address says.
        for a in ["https://mine.example/", "https://support.google.com/x", "https://a.example/best-pancakes-you-will-ever-make/", "https://a.example/my-favorite-pancakes/", "https://a.example/2026/12/a-short-history-of-pancakes", "https://a.example/road-trip-lisbon", "https://a.example/history/rome", "https://www.example.edu/library", "https://docs.github.com/en/x", "https://acme.zendesk.com/hc/en-us/articles/1"] { #expect(!Meant.isPersonal(u(a), isSignedIn: false), "\(a)") }
        for a in ["https://en.wikipedia.org/wiki/History_of_Portugal", "https://www.nytimes.com/2026/12/01/dining/your-best-pancakes.html", "https://www.theguardian.com/education/history"] { #expect(!Meant.isPersonal(u(a)), "\(a)") }
        for a in ["https://www.youtube.com/playlist?list=WL", "https://www.amazon.com/gp/css/order-history", "https://www.amazon.com/gp/your-account/order-details", "https://www.amazon.com/gp/buyagain", "https://www.ebay.com/myb/PurchaseHistory"] { #expect(Meant.isPersonal(u(a)), "\(a)") }
        // Under a name of their own.
        for a in ["https://acme.atlassian.net/wiki/spaces/HR/pages/1", "https://acme.sharepoint.com/sites/x/a.docx", "https://acme.instructure.com/courses/1", "https://acme.lightning.force.com/lightning/r/Case/1", "https://acme.zendesk.com/agent/tickets/1", "https://blackboard.example.edu/ultra/stream", "https://jira.a.example/browse/X-1", "https://1.portal.a.example/", "https://us-east-1.console.aws.amazon.com/ec2"] { #expect(Meant.isPersonal(u(a), isSignedIn: false), "\(a)") }
        // Where anybody can put up a page that gets what is entered there.
        for (a, p) in [("https://forms.office.com/r/x", "forms.office.com"), ("https://forms.cloud.microsoft/r/x", "forms.cloud.microsoft"), ("https://script.google.com./macros/s/x/exec", "script.google.com"), ("https://docs.google.com/%66orms/d/e/x/viewform", "docs.google.com/forms"), ("https://docs.google.com/document/1", nil), ("https://outlook.office.com/mail/", nil)] as [(String, String?)] { #expect(Meant.published(u(a)) == p, "\(a)") }
        for a in ["https://mine.example/my/orders", "https://app.mine.example/x", "https://www.notion.so/x", "https://docs.google.com/document/1", "https://mail.google.com/mail"] { #expect(Meant.isPersonal(u(a), isSignedIn: false), "\(a)") }
        for a in ["https://github.com/settings/keys", "https://accounts.google.com/x", "https://a.example/account/security", "https://github.com/ada/repo/settings", "https://a.example/oauth/authorize?x=1", "https://a.example/#/settings/tokens"] { #expect(Meant.isAccount(u(a)), "\(a)") }
        for a in ["https://docs.github.com/en/authentication/ssh", "https://a.example/news", "https://support.google.com/accounts/answer/1", "https://a.example/blog/2026/how-tokens-work"] { #expect(!Meant.isAccount(u(a)), "\(a)") }
    }
    /// Only these put a task off. Everything else is for now.
    @Test func laterOnlyInTheirWords() {
        for (s, g) in [("find me a flight to Rome later", "Find me a flight to Rome"), ("Later, clean up my downloads folder.", "Clean up my downloads folder"), ("after that, open YouTube", "Open YouTube"), ("when you're done, summarize this page", "Summarize this page"), ("open github once you're finished with that", "Open github"), ("open the video later", "Open the video"), ("check what's new when you're done", "Check what's new"), ("add book a table to your list", "Book a table"), ("add buy a train ticket to the queue", "Buy a train ticket"), ("Later, email Sam the list", "Email Sam the list"), ("When you're done, send Alex the list", "Send Alex the list"), ("add order a pizza to the task list", "Order a pizza"), ("write the call notes later", "Write the call notes"), ("add find a hotel to the end of your list", "Find a hotel"), ("Add check flights to the end of your tasks", "Check flights"), ("put this at the end of the queue: find a hotel", "Find a hotel"), ("message Alex about the bridge later", "Message Alex about the bridge"), ("email Sam the dinner plans later", "Email Sam the dinner plans"), ("check the weather later", "Check the weather"), ("add find me a flight to the queue", "Find me a flight"), ("find me a hotel in Lisbon and add it to the end of the queue", "Find me a hotel in Lisbon"), ("put this at the end of the line: write a note about the bridge", "Write a note about the bridge"), ("send the mail to Grace later", "Send the mail to Grace"), ("look for a table for two later", "Look for a table for two"), ("summarize it later", "Summarize it"), ("ok, do the translation, then please open my notes later on", nil)] as [(String, String?)] { #expect(g == nil || Words.later(s) == g, "\(s) \(Words.later(s) ?? "-")") }
        for s in ["open up Sam's newest video", "add this video to watch later", "remind me later to call Grace", "add this song to the queue", "add milk to my shopping list", "find a later flight", "look up what happened later that day", "add milk to the list", "write a mail to Grace that I come later today", "find the video about queues", "is this open later tonight", "what comes after that", "see you later", "open the todo list", "check if it's going to rain later", "find a restaurant that's open later", "find restaurants open later", "look up what happened after that", "find out who won afterwards", "add buy milk to my to-do list", "add buy milk to my list", "find flights leaving later", "tell Grace I'll call her later", "send mom a message that I'll be home later", "reply to Bob that we can talk later", "email the dean that I'll send the form later", "write Grace that I can't make it until later", "tell Grace to call me later", "tell Grace I'll call her once it's done", "open it now, not later", "add buy milk to the list", "Message Alex let's meet later", "Reply to Alex maybe later", "message my boss sorry I'll call later", "put call mom on the list", "Add buy milk to the list, please", "Add to the list: buy milk", "Add read chapter 5 to the list", "Add see attached at the end", "Message Alex talk later", "text Sam see you later", "tell Alex we'll catch up later", "text Sam, let's meet later", "tell Sam let's meet later", "email Sam sorry maybe later", "write a summary and add it to the end", "find the citation and put it at the end", "download the logo and put it at the end", "text John Smith, let's meet later", "message Sam, let's meet later"] { #expect(Words.later(s) == nil, "\(s) \(Words.later(s) ?? "-")") }
    }
}
