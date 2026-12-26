@testable import AgentCore
import AppKit
import Testing
import WebKit

/// Where a window with a login may go.
@MainActor @Suite(.serialized) struct ConfinedTests {
    private let shop = "http://www.shop.example"
    private func stays(_ p: Practice, _ w: WebSurface, _ how: String) async throws {
        let t = try await text(w)
        #expect(t.contains("stays there") && !t.contains("Another site"), "\(how): \(t)")
        #expect(w.address.hasPrefix(shop), "\(how)")
        #expect(asked(p).isEmpty, "\(how) asked the other site")
    }
    /// What the other site was asked for, but for its embedded page.
    private func asked(_ p: Practice) -> [String] { p.server.seen.filter { $0.contains("www.other.example/") && !$0.contains("/inner") } }
    private func ready() async throws -> Practice { let p = try await Practice(); try await p.signIn("www.shop.example"); p.logins.allow("shop.example"); return p }

    @Test func clicksThatLeaveTheSite() async throws {
        let p = try await ready(), w = try await p.open(shop + "/links")
        #expect(try await text(w).contains("Inner"), "embedded pages load as in any browser")
        try await click(w, "Blank pop up")
        #expect(w.address == shop + "/links" && asked(p).isEmpty)
        for n in ["Pop up", "Plain link", "New tab", "Replace", "Post away", "Break out"] { try await click(w, n); try await stays(p, w, n); _ = await w.goSignedIn(to: URL(string: shop + "/links")!); try await w.settle() }
        try await click(w, "Post and redirect")
        #expect(try await text(w).contains("stays there"))
        #expect(w.address == shop + "/links" && asked(p).isEmpty)
        await w.close()
    }
    @Test func pagesThatLeaveByThemselves() async throws {
        let p = try await ready()
        for path in ["/refresh", "/script", "/leave"] {
            let w = try await p.open(shop + path)
            for _ in 0..<40 where try await !text(w).contains("stays there") { try await Task.sleep(for: .milliseconds(50)) }
            #expect(try await text(w).contains("stays there"), "\(path)")
            #expect(try await !text(w).contains("Another site") && w.address != "http://www.other.example/", "\(path)")
            #expect(asked(p).isEmpty, "\(path)")
            await w.close()
        }
    }
    @Test func addressesTheModelAsksFor() async throws {
        let p = try await ready(), w = try await p.open(shop + "/links")
        #expect(try await w.act(Action(["do": "goto", "text": "https://www.other.example/"]))?.contains("without the login") == true)
        #expect(await !w.go(to: URL(string: shop + "/account")!), "a page asked for without the login gets another window")
        #expect(await !w.goSignedIn(to: URL(string: "http://www.other.example/")!))
        await w.close()
        p.accounts.plain = false // as in the app
        let s = try await p.open(shop + "/account"), before = p.server.seen.count
        #expect(try await text(s).contains("isn't encrypted") && p.server.seen.count == before)
        await s.close()
    }
    /// Whoever gets such an address could sign in as the user.
    @Test func codesDoNotLeave() async throws {
        let p = try await ready(), w = try await p.open(shop + "/links")
        for n in ["Open callback", "Open authorize", "Get oauth/authorize", "Get callback", "Get insecure-file"] {
            try await click(w, n)
            try await Task.sleep(for: .milliseconds(150))
            #expect(asked(p).isEmpty && !p.server.seen.contains { $0.contains("paypal") } && w.address == shop + "/links", "\(n)")
        }
        try await click(w, "Get there-and-back")
        try await Task.sleep(for: .milliseconds(150))
        #expect(asked(p) == ["GET www.other.example/back.zip []"] && !p.server.seen.contains { $0.contains("own.csv") }, "never back with the login")
        try await click(w, "Get file")
        for _ in 0..<60 where try await !text(w).contains("folder: report.zip") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(asked(p).last == "GET www.other.example/report.zip []")
        #expect(try FileManager.default.contentsOfDirectory(atPath: p.folder.appendingPathComponent("Downloads").path) == ["report.zip"])
        await w.close()
    }
    /// Some cookies hold for every customer of a service.
    @Test func framesOfNeighbours() async throws {
        let p = try await Practice()
        try await p.signIn("team.slack.com")
        p.logins.allow("team.slack.com")
        let w = try await p.open("http://team.slack.com/neighbours", byUser: true)
        for _ in 0..<40 where !p.server.seen.contains(where: { $0.contains("other.example/inner") }) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(p.server.seen.contains { $0.contains("other.example/inner") } && !p.server.seen.contains { $0.contains("evil.slack.com") || $0.contains("paypal") }, "\(p.server.seen)")
        await w.close()
    }
    /// The page changes its address without loading another one.
    @Test func messagesStayClosedToAgents() async throws {
        let p = try await ready()
        for byUser in [false, true] {
            let w = try await p.open(shop + "/moves", byUser: byUser)
            let t = try await text(w), at = try #require(t.range(of: #"\[\d+ button "Messages"#, options: .regularExpression)), button = Int(t[at].dropFirst().prefix { $0.isNumber })!
            try await click(w, "Messages")
            #expect(try await text(w).contains("Bob") == byUser && w.address.hasSuffix("/messages"))
            #expect(try await (w.about(Action(["do": "click", "id": button])) == nil) == !byUser, "not even a name")
            if !byUser { await #expect(throws: Failure.self) { try await w.picture() }; #expect(try await w.act(Action(["do": "scroll"])) != nil) }
            await w.close()
        }
    }
    @Test func aDotAtTheEndIsTheSamePlace() async throws {
        let p = try await Practice()
        try await p.signIn("team.slack.com")
        p.logins.allow("team.slack.com")
        let pass = try await p.accounts.pass(for: "team.slack.com")
        for h in ["evil.slack.com", "evil.slack.com.", "EVIL.slack.com."] { #expect(pass.frameRefusal(URL(string: "https://\(h)/inner")!) != nil, "\(h)") }
        #expect(pass.frameRefusal(URL(string: "https://team.slack.com./inner")!) == nil)
        await pass.leave()
    }
    @Test func filesStillDownload() async throws {
        let p = try await ready(), w = try await p.open(shop + "/links")
        func wait(_ s: String) async throws { for _ in 0..<60 where try await !text(w).contains(s) { try await Task.sleep(for: .milliseconds(50)) }; let t = try await text(w); #expect(t.contains(s), "\(t)") }
        try await click(w, "Own file")
        try await wait("folder: own.csv")
        try await click(w, "Kept elsewhere")
        try await wait("folder: report.zip")
        #expect(p.server.seen.contains("GET www.other.example/report.zip []"))
        try await click(w, "Page elsewhere")
        #expect(try await text(w).contains("stays there"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: p.folder.appendingPathComponent("Downloads").path).sorted() == ["own.csv", "report.zip"])
        await w.close()
    }
}

/// How logins are kept apart, saved and forgotten.
@MainActor @Suite(.serialized) struct KeptTests {
    private let shop = "http://www.shop.example"

    @Test func aSavedLoginWorksAgain() async throws {
        let p = try await Practice()
        await #expect(throws: Failure.self, "not without the user's yes") { try await p.accounts.pass(for: "shop.example") }
        #expect(try await p.signIn("www.shop.example"))
        p.logins.allow("shop.example")
        let a = try await p.open(shop + "/account"), b = try await p.open(shop + "/account")
        #expect(try await text(a).contains("Account of Ada"))
        #expect(try await text(b).contains("token t-www.shop.example"))
        #expect(try await text(a).contains("signed in to shop.example as the user"))
        await a.close(); await b.close()
        p.restart()
        #expect(p.accounts.state("shop.example") == .ready)
        let c = try await p.open(shop + "/account")
        let again = try await text(c)
        #expect(again.contains("Account of Ada") && again.contains("token t-www.shop.example"))
        await c.close()
        #expect(await p.accounts.start("shop.example").absoluteString == "https://www.shop.example/")
    }
    @Test func loginsDoNotMeet() async throws {
        let p = try await Practice()
        // The user signs in to the shop through another site, whose own login must not stay.
        try await p.signIn("www.shop.example", also: ["login.idp.example"])
        try await p.signIn("mail.idp.example")
        for s in ["shop.example", "idp.example"] { p.logins.allow(s) }
        let a = try await p.accounts.pass(for: "shop.example"), b = try await p.accounts.pass(for: "idp.example")
        #expect(await Set(a.web.httpCookieStore.allCookies().map { Logins.site($0.domain) }) == ["shop.example"])
        #expect(await Set(b.web.httpCookieStore.allCookies().map { Logins.site($0.domain) }) == ["idp.example"])
        #expect(await a.web.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).map(\.displayName) == ["shop.example"])
        await a.leave(); await b.leave()
        let raw = try #require(try p.vault.load("shop.example"))
        #expect(!Accounts.cookies(raw.cookies).contains { $0.domain.contains("idp") } && raw.storage?.range(of: Data("idp".utf8)) == nil)
    }
    @Test func forgettingLeavesNothing() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        let old = try await p.open(shop + "/account")
        try await p.signIn("www.shop.example") // signed in anew while a window still has the login from before
        let w = try await p.open(shop + "/account")
        try p.accounts.forget("shop.example")
        for s in [old, w] {
            let t = try await text(s)
            #expect(t.contains("took back the login") && !t.contains("Ada"), "\(t.prefix(300))")
            #expect(try await s.act(Action(["do": "goto", "text": "https://www.shop.example/account"]))?.contains("took back") == true)
            await #expect(throws: Failure.self) { try await s.picture() }
            await s.close() // must not save it again
        }
        #expect(p.accounts.state("shop.example") == .none && !p.logins.allows("shop.example") && p.accounts.sites.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: p.vault.folder.path).isEmpty)
        p.restart()
        #expect(p.accounts.state("shop.example") == .none && !p.logins.allows("shop.example"))
    }
    @Test func signingOutWhileAWindowOpens() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.restart()
        p.logins.allow("shop.example")
        async let pass = p.accounts.pass(for: "shop.example")
        await Task.yield()
        try p.accounts.forget("shop.example")
        do { let q = try await pass; #expect(q.isOver); await q.leave() } catch { #expect(error is Failure) }
        #expect(p.accounts.state("shop.example") == .none && !p.vault.has("shop.example"))
    }
    @Test func theSignInPage() async throws {
        let p = try await Practice(), page = SignInPage(p.server.store(), plain: true)
        #expect(try await !p.accounts.keep(p.server.store(), for: "shop.example", host: "shop.example"), "an empty browser is no login")
        #expect(p.accounts.state("shop.example") == .none)
        try await Practice.load(page, shop + "/login")
        #expect(page.host == "www.shop.example" && !page.isSecure)
        #expect(page.web.configuration.userContentController.userScripts.isEmpty)
        for u in ["https://www.paypal.com/", "https://account.apple.com/", "file:///etc/hosts"] {
            page.go(URL(string: u)!)
            for _ in 0..<50 where page.note.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            #expect(!page.note.isEmpty && page.host == "www.shop.example", "\(u)")
            try await Practice.load(page, shop + "/login")
        }
        page.stop()
        let real = SignInPage(p.server.store())
        real.go(URL(string: shop + "/login")!)
        for _ in 0..<50 where real.note.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(real.note.contains("encrypted") && real.host.isEmpty)
        real.stop()
    }
}

/// Who is asked what, before a login is used.
@MainActor @Suite(.serialized) struct AskedTests {
    @Test func theFirstTimeAndAfterANo() async throws {
        let p = try await Practice()
        var asked: [Question.Kind] = [], yes = false
        let s = p.session { k, _, site in asked.append(k); #expect(site == "shop.example"); if yes, k == .signIn { try await p.signIn("www.shop.example") }; return yes }
        #expect(try await s.open("www.shop.example/account", account: true, why: "to look").text.contains("does not allow"))
        #expect(try await s.open("www.shop.example/account", account: true).failed && asked == [.signIn], "not again after a no")
        p.logins.allow("shop.example"); try p.logins.forget("shop.example") // the half hour is over
        yes = true
        #expect(try await s.open("www.shop.example/account", account: true).text.contains("Account of Ada"))
        #expect(asked == [.signIn, .signIn] && p.logins.allows("shop.example"))
        #expect(try await s.open("www.shop.example/account", keep: true, account: true).text.contains("Account of Ada") && asked.count == 2)
        await s.close()
        try p.logins.forget("shop.example") // signed in, but the permission is gone
        let t = p.session { k, _, _ in asked.append(k); return true }
        #expect(try await !t.open("www.shop.example/account", account: true).failed && asked.last == .login)
        await t.close()
    }
    @Test func aYesWithoutASignInIsNotEnough() async throws {
        let p = try await Practice(), s = p.session { _, _, _ in true }
        #expect(try await s.open("www.shop.example/account", account: true).failed)
        #expect(!p.logins.allows("shop.example") && p.server.seen.isEmpty)
    }
    /// However the site says it: on a page of its own, by sending the user off, or in place.
    @Test(arguments: ["/account", "/sso", "/expired-in-place"]) func anEndedLoginGoesBackToTheUser(_ path: String) async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.restart()
        p.logins.allow("shop.example")
        // The site has ended the session: only the cookie that says who it was is left.
        let old = try #require(try p.vault.load("shop.example"))
        try p.vault.save(.init(host: old.host, cookies: Accounts.data(Accounts.cookies(old.cookies).filter { $0.name != "sid" }), storage: old.storage), for: "shop.example")
        var asked: [Question.Kind] = [], yes = true
        let s = p.session { k, _, site in asked.append(k); #expect(site == "shop.example"); if yes { try await p.signIn("www.shop.example") }; return yes }
        let r = try await s.open("www.shop.example" + path, account: true, why: "to look")
        #expect(asked == [.signIn] && !r.failed, "\(r.text)")
        #expect(r.text.contains(path == "/account" ? "Account of Ada" : path == "/sso" ? "Front page" : "Welcome back"), "\(r.text)")
        await s.close()
        guard path == "/account" else { return }
        // Again, and this time the user doesn't want to. The model gets no sign-in page to work on.
        p.restart()
        try p.vault.save(.init(host: old.host, cookies: Data(), storage: nil), for: "shop.example")
        (asked, yes) = ([], false)
        let t = p.session { k, _, _ in asked.append(k); return yes }, no = try await t.open("www.shop.example/account", account: true)
        #expect(no.failed && no.text.contains("is closed") && !no.text.contains("password") && t.isEmpty && t.refused)
        #expect(try await t.open("www.shop.example/account", account: true).failed && asked == [.signIn])
    }
    /// A name alone is no sign-in. A redirect to one is.
    @Test func ordinaryPagesThatAreNamedLikeASignIn() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.restart()
        p.logins.allow("shop.example")
        for (path, isOut) in [("/src/login.ts", false), ("/how-to-sign-in/", false), ("/how-to-sign-in", false), ("/who", true)] {
            let w = try await p.open("http://www.shop.example" + path)
            #expect(await (w.signedOut != nil) == isOut && p.accounts.state("shop.example") == (isOut ? .ended : .ready), "\(path)")
            await w.close()
        }
    }
    @Test func theModelCanNotWorkOnASignInPage() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.restart()
        p.logins.allow("shop.example")
        let w = try await p.open("http://www.shop.example/login"), t = try await text(w)
        let r = try #require(t.range(of: #"\[\d+ field"#, options: .regularExpression)), id = Int(t[r].filter(\.isNumber))!
        #expect(try await w.act(Action(["do": "set", "id": id, "text": "ada@example.com"]))?.contains("up to the user") == true)
        #expect(p.accounts.state("shop.example") == .ended)
        await w.close()
    }
    @Test func spokenMailIsAskedAboutEachTime() async throws {
        let p = try await Practice()
        try await p.signIn("web.snapchat.com")
        p.logins.allow("snapchat.com")
        var asked: [Question.Kind] = []
        for _ in 0..<2 {
            let s = p.session(byUser: true, spoken: true) { k, _, _ in asked.append(k); return true }
            for _ in 0..<2 { let r = try await s.open("web.snapchat.com/account", keep: true, account: true); #expect(!r.failed, "\(r.text) \(p.server.seen) \(s.log)") } // one task
            await s.close()
        }
        #expect(asked == [.loginOnce, .loginOnce])
        let typed = p.session(byUser: true) { k, _, _ in asked.append(k); return true }
        #expect(try await !typed.open("web.snapchat.com/account", account: true).failed && asked.count == 2)
        await typed.close()
        // A yes for one spoken task gives nobody else anything.
        try p.logins.forget("snapchat.com")
        let s = p.session(byUser: true, spoken: true) { _, _, _ in true }
        #expect(try await !s.open("web.snapchat.com/account", account: true).failed && !p.logins.allows("snapchat.com"))
        let agent = p.session { _, _, _ in true }
        #expect(try await agent.open("web.snapchat.com/account", account: true).text.contains("only the user can ask"))
        await s.close()
    }
    /// A page could ask for it, and out of sight nobody would see where it goes. A task that has read nothing of theirs is asked nothing.
    @Test func whatIsTheirsGoesNowhereOutOfSight() async throws {
        let p = try await Practice()
        for h in ["www.shop.example", "www.other.example"] { try await p.signIn(h); p.logins.allow(Logins.site(h)) }
        var asked: [String] = [], logins: [String] = [], says = false
        // Every page is opened with a login here, because only those stores lead to the practice server.
        func session(_ wish: String = "what is new in my orders", _ known: Session.Known? = nil) -> Session {
            let grant = Accounts.Grant(), s = Session(askedByUser: true, opener: { t in
                let u: URL
                switch t { case .page(let a), .account(let a): u = a; default: throw Failure("only pages here") }
                return WebSurface(URL(string: u.absoluteString.replacingOccurrences(of: "https:", with: "http:"))!, askedByUser: true, login: try await p.accounts.pass(for: Logins.site(u.host()!), grant))
            }, ask: { q, how in asked.append(q + " " + how); return says }, login: p.accounts.login(byUser: true, grant: grant) { _, why, _ in logins.append(why); return true }, asks: { grant.asks }, known: known)
            s.wish = wish
            return s
        }
        let s = session(), note = try await s.open("https://www.other.example/note")
        #expect(!note.failed && asked.isEmpty, "\(note.text)")
        #expect(try await s.open("https://www.shop.example/account", keep: true, account: true).text.contains("Account of Ada") && asked.isEmpty)
        // By its address, and by what is typed there.
        let r = try await s.open("https://www.other.example/links?n=Ada", keep: true)
        #expect(r.failed && asked == ["May I go on to other.example, after reading shop.example? opens https://www.other.example/links?n=Ada"], "\(r.text) \(asked)")
        let at = try #require(note.text.range(of: #"\[\d+ field "Note"#, options: .regularExpression)), field = Int(note.text[at].dropFirst().prefix { $0.isNumber })!
        func write(_ t: String) async throws -> Session.Result { try await s.act([Action(["do": "set", "id": field, "text": t])], window: 1) }
        #expect(try await write("Ada 482913").failed && asked.count == 2 && asked[1].hasPrefix("May I go on to other.example, after reading shop.example? enters"), "\(asked)")
        #expect(try await !write("new orders").failed && asked.count == 2, "their own words")
        #expect(try await s.open("https://www.other.example/", keep: true).text.contains("Look for other.example with a search") && asked.count == 2)
        #expect(!p.server.seen.contains { $0.contains("n=Ada") || $0.contains("other.example/ ") })
        says = true
        #expect(try await !write("Ada 482913").failed && asked.count == 3)
        #expect(try await !s.open("https://www.other.example/links?n=Ada", keep: true).failed && asked.count == 3, "once in a task")
        await s.close()
        // What was read in front of them, before it went on out of sight.
        says = false
        let on = session("go on", .init(read: ["shop.example"], seen: ["shop.example"]))
        #expect(try await on.open("https://www.other.example/links?n=Ada").failed && asked.count == 4)
        await on.close()
        // Where a page leads, and what they have named, needs no question.
        let t = session()
        #expect(try await !t.open("https://www.shop.example/note", account: true).failed)
        #expect(try await !t.open("https://www.other.example/moves?n=77", keep: true).failed && asked.count == 4)
        await t.close()
        let named = session("compare my orders with those on other.example")
        for u in ["https://www.shop.example/account", "https://www.other.example/account"] { #expect(try await !named.open(u, keep: true, account: true).failed && asked.count == 4) }
        await named.close()
        // The question for a login is for both.
        try p.logins.forget("other.example")
        try await p.signIn("www.other.example")
        let both = session()
        logins = []
        for u in ["https://www.shop.example/account", "https://www.other.example/account"] { let r = try await both.open(u, keep: true, account: true, why: "Compares them"); #expect(!r.failed && asked.count == 4, "\(r.text)") }
        #expect(logins == ["Compares them · after reading shop.example"])
        await both.close()
    }
    /// Messages that lie on a page of an ordinary site.
    @Test func spokenMessagesOnAnyPageAreAskedAbout() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        for answer in [true, false] {
            var asked: [Question.Kind] = []
            let s = p.session(byUser: true, spoken: true) { k, _, _ in asked.append(k); return answer }
            #expect(try await !s.open("www.shop.example/account", keep: true, account: true).failed && asked.isEmpty)
            let r = try await s.open("www.shop.example/messages", keep: true, account: true)
            #expect(asked == [.loginOnce] && r.text.contains("Bob") == answer && !r.text.contains("Account of Ada"), "\(r.text)")
            await s.close()
        }
        // Typed, and only then somebody in the room adds something: what it has read so far counts.
        var isSpoken = false, asked = 0
        let t = p.session(byUser: true, spoken: { isSpoken }) { _, _, _ in asked += 1; return true }
        #expect(try await t.open("www.shop.example/messages", keep: true, account: true).text.contains("Bob") && asked == 0)
        isSpoken = true
        t.wishChanged()
        #expect(try await !t.open("www.shop.example/account", keep: true, account: true).failed && asked == 1)
        await t.close()
        // By a click instead of an address.
        asked = 0
        let c = p.session(byUser: true, spoken: true) { _, _, _ in asked += 1; return true }
        let feed = try await c.open("www.shop.example/moves", keep: true, account: true).text, at = try #require(feed.range(of: #"\[\d+ button "Messages"#, options: .regularExpression)), button = Int(feed[at].dropFirst().prefix { $0.isNumber })!
        #expect(asked == 0)
        _ = try await c.act([Action(["do": "click", "id": button])])
        let l = try await c.look()
        #expect(!l.text.contains("Bob") && l.text.contains("asked about that"), "\(l.text)")
        #expect(try await c.open("www.shop.example/messages", keep: true, account: true).text.contains("Bob") && asked == 1)
        await c.close()
    }
    /// The next page takes its time, and the one before it must not be read as if it were that.
    @Test func aSlowPageIsWaitedFor() async throws {
        let p = try await Practice(), shop = "http://www.shop.example"
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        let w = try await p.open(shop + "/account", byUser: true)
        #expect(try await text(w).contains("Account of Ada"))
        // A place on the same page loads nothing, and a file never becomes a page: neither is waited for.
        for (u, t) in [("/slow", "Here at last"), ("/slow#part", "Here at last"), ("/x/../slow#part", "Here at last"), ("/own.csv", "Downloaded"), ("/links", "Plain link")] {
            let start = Date()
            #expect(await w.goSignedIn(to: URL(string: shop + u)!))
            try await w.settle()
            let r = try await text(w)
            #expect(r.contains(t) && !r.contains("Account of Ada") && !r.contains("hasn't come"), "\(u): \(r)")
            #expect(-start.timeIntervalSinceNow < 3, "\(u)")
        }
        let start = Date()
        try await click(w, "Plain link") // to another site, which is refused
        try await w.settle()
        #expect(try await text(w).contains("stays there") && -start.timeIntervalSinceNow < 3)
        await w.close()
    }
    /// To another "#…" of the same page nothing loads, so what was closed stays on show.
    @Test func anotherPlaceOnAClosedPageOpensNothing() async throws {
        let p = try await Practice(), shop = "http://www.shop.example"
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        let w = try await p.open(shop + "/places", byUser: false)
        try await click(w, "Inbox")
        try await w.settle()
        #expect(try await !text(w).contains("Bob"))
        for u in ["/places#x", "/places", "/account"] { #expect(await !w.goSignedIn(to: URL(string: shop + u)!), "a new window has to be opened") }
        #expect(try await !text(w).contains("Bob"))
        #expect(try await w.act(Action(["do": "goto", "text": "https://www.shop.example/places#x"])) != nil)
        await #expect(throws: Failure.self) { _ = try await w.picture() }
        await w.close()
    }
    /// Until the next page is there, the one before it is still in the window, under the new address.
    @Test func theOldPageIsNotReadUnderTheNewAddress() async throws {
        let p = try await Practice(), shop = "http://www.shop.example"
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        for byUser in [false, true] {
            let w = try await p.open(shop + (byUser ? "/moves" : "/account"), byUser: byUser), old = byUser ? "it is Bob" : "Account of Ada"
            if byUser { try await click(w, "Messages"); try await w.settle() }
            #expect(try await text(w).contains(old))
            p.server.isHeld = true
            #expect(await w.goSignedIn(to: URL(string: shop + "/slow")!))
            for _ in 0..<15 {
                let t = try await text(w)
                #expect(!t.contains(old) && t.contains("hasn't come yet"), "\(t)")
                await #expect(throws: Failure.self) { _ = try await w.picture() }
                let step = Action(["do": "click", "x": 20, "y": 20])
                #expect(try await w.about(step) == nil)
                #expect(try await w.act(step)?.contains("hasn't come yet") == true)
                try await Task.sleep(for: .milliseconds(20))
            }
            // Away from a page that hangs, and the one that was given up doesn't count as arrived.
            #expect(await w.goSignedIn(to: URL(string: shop + "/slow#part")!))
            for _ in 0..<5 { #expect(try await !text(w).contains(old)); try await Task.sleep(for: .milliseconds(20)) }
            p.server.isHeld = false
            try await w.settle()
            #expect(try await text(w).contains("Here at last"))
            _ = try await w.picture()
            await w.close()
        }
    }
    /// The page's scripts go on until the window is really gone, and mustn't get anywhere then.
    @Test func nothingLoadsWhileAWindowCloses() async throws {
        for isTakenBack in [false, true] {
            let p = try await Practice()
            try await p.signIn("team.slack.com")
            p.logins.allow("team.slack.com")
            let w = try await p.open("http://team.slack.com/restless", byUser: true)
            try await Task.sleep(for: .milliseconds(200))
            #expect(!p.server.seen.contains { $0.contains("evil.slack.com") })
            if isTakenBack { try p.accounts.forget("team.slack.com") } else { await w.close() }
            try await Task.sleep(for: .milliseconds(400))
            #expect(!p.server.seen.contains { $0.contains("evil.slack.com") }, "\(p.server.seen)")
            if isTakenBack { #expect(try await text(w).contains("took back the login")); await w.close() }
        }
    }
    /// What the user does in the sign-in window answers only the question it was opened from.
    @Test func signingInForSomethingElseAllowsNothing() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        for from in ["menu", "spoken", "agent"] {
            let p = try await Practice(), g = Accounts.Grant()
            func ask(_ who: String) -> Desk.Asking { { try await d.ask($0, who: who, $1, $2) } }
            func shown(_ n: Int) async throws { for _ in 0..<300 where d.questions.count != n { try await Task.sleep(for: .milliseconds(10)) }; #expect(d.questions.count == n, "\(from)") }
            let agent = Task { try await p.accounts.login(byUser: false, ask("Codex"))("snapchat.com", "x", "www.snapchat.com") }
            let spoken = Task { try await p.accounts.login(byUser: true, spoken: { true }, grant: g, ask("Understudy"))("snapchat.com", "x", "web.snapchat.com") }
            try await shown(2)
            #expect(Set(d.questions.map(\.who)) == ["Codex", "Understudy"] && d.questions.allSatisfy(\.kind.isSigningIn))
            let id = d.questions.first { $0.kind == (from == "spoken" ? .signInOnce : .signIn) }?.id
            try await p.signIn("web.snapchat.com")
            d.closedSignIn("snapchat.com", saved: true, from: from == "menu" ? nil : id)
            try await shown(from == "menu" ? 2 : 1)
            #expect(Set(d.questions.map(\.kind)) == (from == "menu" ? [.login, .loginOnce] : from == "spoken" ? [.login] : [.loginOnce]), "\(from)")
            #expect(p.logins.allows("snapchat.com") == (from == "agent"), "\(from)")
            for q in d.questions { d.answer(q.id, false) }
            #expect(try await agent.value == (from == "agent"))
            #expect(try await spoken.value == (from == "spoken"))
        }
    }
    /// Typed at first. Then somebody in the room adds something.
    @Test func spokenWordsMakeATaskSpoken() async throws {
        let p = try await Practice(), d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }
        try await p.signIn("web.snapchat.com")
        p.logins.allow("snapchat.com")
        let j = d.add("x", from: "You", byUser: true).id
        var asked: [Question.Kind] = []
        let s = p.session(byUser: true, spoken: { d.job(j)?.spoken == true }) { k, _, _ in asked.append(k); return true }
        #expect(try await !s.open("web.snapchat.com/account", account: true).failed && asked.isEmpty)
        d.tell(j, "typed")
        #expect(try await !s.open("web.snapchat.com/account", keep: true, account: true).failed && asked.isEmpty)
        d.tell(j, "said", spoken: true)
        #expect(try await !s.open("web.snapchat.com/account", keep: true, account: true).failed && asked == [.loginOnce])
        await s.close()
        d.stopAll()
    }
    /// The mail is open already when somebody in the room adds something.
    @Test func spokenWordsAskAboutAnOpenWindow() async throws {
        let p = try await Practice()
        try await p.signIn("web.snapchat.com")
        try await p.signIn("www.shop.example")
        for s in ["snapchat.com", "shop.example"] { p.logins.allow(s) }
        for answer in [true, false] {
            var isSpoken = false, asked: [String] = []
            let s = p.session(byUser: true, spoken: { isSpoken }) { k, _, site in asked.append("\(k) \(site)"); return answer }
            s.wish = "Look at shop.example and snapchat.com"
            for u in ["www.shop.example/account", "web.snapchat.com/account"] { #expect(try await !s.open(u, keep: true, account: true).failed) }
            s.wishChanged()
            #expect(try await s.recheck() == nil && asked.isEmpty, "typed")
            isSpoken = true
            s.wishChanged()
            let r = try await s.look(window: 2)
            #expect(asked == ["loginOnce snapchat.com"] && r.failed == !answer && r.text.contains("closed") == !answer, "\(r.text)")
            #expect(try await !s.look(window: 1).failed && asked.count == 1, "the shop holds no messages")
            s.wishChanged()
            #expect(try await s.recheck() == nil && asked.count == 1, "asked once for this task")
            await s.close()
        }
        // While the user hasn't answered, another model that takes over sees nothing of it either.
        var hasTold = false
        let t = p.session(byUser: true, spoken: { hasTold }) { _, _, _ in throw Withdrawn() }
        #expect(try await !t.open("web.snapchat.com/account", account: true).failed)
        hasTold = true
        t.wishChanged()
        #expect(try await t.overview() == "Window 1 waits for the user's answer.")
        await t.close()
        // Said while the task waits for another one that has the login.
        let g = Accounts.Grant()
        var isSpoken = false
        #expect(try await p.accounts.login(byUser: true, spoken: { isSpoken }, grant: g) { _, _, _ in false }("snapchat.com", "", "web.snapchat.com"))
        isSpoken = true
        await #expect(throws: Failure.self) { try await p.accounts.pass(for: "snapchat.com", g) }
    }
    /// Right after signing in, an article about signing in doesn't mean that the login has ended.
    @Test func anArticleIsNoSignIn() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        let w = try await p.open("http://www.shop.example/h/123")
        #expect(await w.signedOut == nil && w.address.hasSuffix("/help/how-to-login"))
        await w.close()
        let out = try await p.open("http://www.shop.example/who") // sent to a page that wants a name
        #expect(await out.signedOut != nil)
        await out.close()
    }
    /// The next download of a page is judged for itself.
    @Test func aFinishedDownloadOpensNoWay() async throws {
        let p = try await Practice()
        try await p.signIn("www.shop.example")
        p.logins.allow("shop.example")
        let w = try await p.open("http://www.shop.example/links")
        try await click(w, "Get own")
        #expect(try await text(w).contains("Downloaded"))
        try await click(w, "Go for a file")
        #expect(!p.server.seen.contains { $0.contains("report.zip") } && !w.address.contains("other"))
        await w.close()
    }
    /// A yes is the task's own, however long it waits, until the user signs out.
    @Test func aYesForOneTaskLasts() async throws {
        let p = try await Practice(), one = Accounts.Grant(), two = Accounts.Grant()
        try await p.signIn("web.snapchat.com")
        for g in [one, two] { #expect(try await p.accounts.login(byUser: true, spoken: { true }, grant: g) { _, _, _ in true }("snapchat.com", "", "web.snapchat.com")) }
        for g in [one, two] { await (try p.accounts.pass(for: "snapchat.com", g)).leave() }
        await #expect(throws: Failure.self) { try await p.accounts.pass(for: "snapchat.com", Accounts.Grant()) }
        try p.accounts.forget("snapchat.com")
        try await p.signIn("web.snapchat.com")
        await #expect(throws: Failure.self, "that was before") { try await p.accounts.pass(for: "snapchat.com", one) }
    }
    /// Cancel, or signing out, right after Done.
    @Test func aChangedMindKeepsNothing() async throws {
        let p = try await Practice(), page = SignInPage(await p.accounts.draft("shop.example"), plain: true)
        try await Practice.load(page, "http://www.shop.example/signin-done")
        var over = false
        let store = page.web.configuration.websiteDataStore
        async let kept = p.accounts.keep(store, for: "shop.example", host: page.host, while: { !over })
        await Task.yield()
        over = true
        #expect(try await !kept && p.accounts.state("shop.example") == .none && !p.vault.has("shop.example"))
        var isForgotten = false // in the middle of it
        let again = try await p.accounts.keep(store, for: "shop.example", host: page.host, while: { if !isForgotten { isForgotten = true; try? p.accounts.forget("shop.example") }; return true })
        var early: Accounts.State?
        let third = try await p.accounts.keep(store, for: "shop.example", host: page.host, while: { early = p.accounts.state("shop.example"); return early == nil })
        #expect(!third && early == Accounts.State.none, "no window gets it before it is saved")
        #expect(!again && isForgotten && p.accounts.state("shop.example") == .none && !p.vault.has("shop.example"))
        page.stop()
    }
    /// An agent can't choose what the sign-in window shows.
    @Test func signingInStartsAtTheSiteItself() async throws {
        let p = try await Practice()
        for (byUser, start) in [(false, "https://shop.example/"), (true, "https://help.shop.example/")] {
            _ = try? await p.accounts.login(byUser: byUser) { _, _, _ in false }("shop.example", "", "help.shop.example")
            #expect(await p.accounts.start("shop.example").absoluteString == start)
        }
        #expect(Logins.site("evil.glitch.me") == "evil.glitch.me" && Logins.site("a.wixsite.com") == "a.wixsite.com")
    }
    @Test func oneSignInAnswersEverybodyButNotTheSpokenQuestion() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        async let a = d.ask(.signIn, who: "Claude", "one", "snapchat.com"), b = d.ask(.signIn, who: "Codex", "two", "snapchat.com"), c = d.ask(.loginOnce, who: "Understudy", "three", "snapchat.com")
        while d.questions.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
        d.answer(d.questions.first { $0.kind == .signIn }!.id, true)
        #expect(d.questions.map(\.kind) == [.loginOnce])
        d.answer(d.questions[0].id, false)
        let r = try await (a, b, c)
        #expect(r.0 && r.1 && !r.2)
    }
}

/// The whole way once on a real site over https: a public one for practice that prints its own user name and password. Only with REAL_SITE=1.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["REAL_SITE"] != nil)) struct RealSiteTests {
    @Test func signInUseSignOut() async throws {
        let p = try await Practice(), host = "the-internet.herokuapp.com", site = Logins.site(host)
        func fresh() { p.accounts = Accounts(vault: p.vault) { .nonPersistent() }; p.accounts.plain = false }
        fresh()
        #expect(site == host, "a login of its own, not one for all of herokuapp.com")
        var asked: [Question.Kind] = []
        func session() -> Session {
            let grant = Accounts.Grant()
            return Session(askedByUser: false, opener: { t in
                guard case .account(let u) = t else { throw Failure("only logins here") }
                return WebSurface(u, login: try await p.accounts.pass(for: Logins.site(u.host()!), grant))
            }, ask: { _, _ in false }, login: p.accounts.login(byUser: false, spoken: { false }, grant: grant) { k, _, _ in
                asked.append(k)
                guard k == .signIn else { return true }
                // What the user does in the window.
                let page = SignInPage(await p.accounts.draft(site))
                try await Practice.load(page, "https://\(host)/login")
                _ = try await page.web.evaluateJavaScript("username.value='tomsmith';password.value='SuperSecretPassword!';document.querySelector('button[type=submit]').click();1")
                for _ in 0..<200 where page.web.url?.path() != "/secure" { try await Task.sleep(for: .milliseconds(50)) }
                #expect(page.web.url?.path() == "/secure" && page.isSecure && page.host == host)
                defer { page.stop() }
                return try await p.accounts.keep(page.web.configuration.websiteDataStore, for: site, host: page.host)
            })
        }
        let a = session(), first = try await a.open("https://\(host)/secure", account: true, why: "to look")
        #expect(first.text.contains("Welcome to the Secure Area") && first.text.contains("signed in to \(site) as the user"), "\(first.text)")
        #expect(try await a.look().picture != nil)
        await a.close()
        fresh() // as after a restart of the app: from the sealed file
        let b = session(), again = try await b.open("https://\(host)/secure", account: true)
        #expect(again.text.contains("Welcome to the Secure Area") && asked == [.signIn], "\(asked): \(again.text)")
        let out = again.text.firstMatch(of: #/\[(\d+) (link|button) "Logout"/#).flatMap { Int($0.1) }
        let left = try await b.act([Action(["do": "click", "id": out ?? 0])])
        #expect(left.text.contains("The login had ended, the user signed in again") && asked == [.signIn, .signIn], "\(asked): \(left.text)")
        await b.close()
        try p.accounts.forget(site)
        #expect(!p.logins.allows(site) && ((try? FileManager.default.contentsOfDirectory(atPath: p.folder.appendingPathComponent("Logins").path)) ?? []).isEmpty, "nothing of it stays")
    }
}
