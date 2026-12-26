@testable import AgentCore
import Foundation
import Testing

/// Steps that used to be answered with "do it another way", although it was clear what was meant.
@MainActor @Suite(.serialized) struct LostStepTests {
    private static let words = String(repeating: "Otters live in rivers. ", count: 30)
    private static func page(_ u: URL) -> String? {
        switch (u.host(), u.path()) {
        case ("mine.example", _): "<title>Mine</title><meta name=user-login content=ada><a href=/logout>Sign out</a><h1>Hello Ada</h1><p>\(words)</p>"
        case ("one.example", _): "<title>One</title><h1>The first site</h1><button onclick=\"window.count=1\">Press me</button><p>\(words)</p>"
        case ("two.example", _): "<title>Two</title><h1>The second site</h1><button onclick=\"window.count=1\">Press me too</button><p>\(words)</p><p>The needle is here.</p>"
        case ("duckduckgo.com", "/pictures"): "<title>Pictures</title><p>\(words)</p>"
        case ("duckduckgo.com", _): "<title>Search</title><a data-testid=\"result-title-a\" href=\"https://links.duckduckgo.com/y.js?to=shop\">An advert</a><p>\(words)</p><div id=m></div><script>setTimeout(()=>{m.innerHTML='<h2><a data-testid=\"result-title-a\" href=\"https://one.example/\">The first result</a></h2>'},500)</script>"
        default: nil
        }
    }
    private func session(_ wish: String = "", asked: @escaping (String) -> Void = { _ in }) -> (Session, PretendSafari) {
        let safari = PretendSafari(page: Self.page), f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
        let s = Session(askedByUser: true, front: f, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only Safari here") }; return w }, ask: { q, _ in asked(q); return false }, login: { _, _, _ in true })
        s.wish = wish
        return (s, safari)
    }
    private func go(_ a: String) -> Action { Action(["do": "goto", "text": a]) }

    @Test func aGotoToAnotherSiteOpensIt() async throws {
        let (s, safari) = session()
        _ = try await s.open("https://one.example/")
        let r = try await s.act([go("https://two.example/"), Action(["do": "find", "text": "needle"])])
        #expect(!r.failed && r.text.contains("The needle is here"), "\(r.text)")
        #expect(r.text.contains("The second site") && r.text.contains("Press me too") && !r.text.contains("Nothing changed"), "the whole new page: \(r.text)")
        #expect(safari.pages.count == 1 && s.seenLink == "https://two.example/")
        // An id was for the page before, where the same number is something else.
        let back = try await s.act([go("https://one.example/"), Action(["do": "click", "id": 1, "harmless": true])])
        #expect(!back.failed && back.text.contains("The first site") && back.text.contains("was not done"), "\(back.text)")
        #expect(try await safari.pages[0].web.evaluateJavaScript("window.count||0") as? Int == 0)
        await s.close()
    }
    /// With everything that is checked when a page is opened.
    @Test func butNotPastTheRules() async throws {
        var asked: [String] = []
        let (s, safari) = session { asked.append($0) }
        _ = try await s.open("https://mine.example/start")
        let no = try await s.act([go("https://two.example/news?note=Ada")])
        #expect(no.failed && asked == ["May I go on to two.example, after reading mine.example?"], "\(asked)")
        #expect(try await s.act([go("https://www.paypal.com/")]).failed && s.refused)
        #expect(!safari.log.contains { $0.contains("two.example") || $0.contains("paypal") } && safari.pages[0].address.contains("mine.example"))
        await s.close()
    }
    /// A tab of theirs stays on its page.
    @Test func theirOwnTabStays() async throws {
        let (s, safari) = session("what does this page say")
        safari.add(URL(string: "https://one.example/")!)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await s.open("", tab: "").text.contains("The first site"))
        let r = try await s.act([go("https://two.example/")])
        #expect(!r.failed && r.text.contains("The second site"), "\(r.text)")
        #expect(safari.pages.count == 2 && safari.pages.contains { $0.address == "https://one.example/" })
        await s.close()
    }
    @Test func anIdOfNothing() async throws {
        #expect(Action(["do": "scroll", "id": 0, "text": "down"]).id == nil && Action(["do": "scroll", "id": 4]).id == 4 && Action(["do": "click", "id": 0]).id == 0 && Action(["do": "set", "id": 0]).id == 0)
        let (s, _) = session()
        _ = try await s.open("https://one.example/")
        #expect(try await !s.act([Action(["do": "scroll", "id": 0, "text": "down"])]).failed)
        #expect(try await s.act([Action(["do": "click", "id": 0])]).failed)
        await s.close()
    }
    /// The frame of a search is there at once, and the results come a moment later.
    @Test func aSearchIsReadWithItsResults() async throws {
        let (s, _) = session()
        #expect(try await s.open("https://duckduckgo.com/?q=otters").text.contains("The first result"))
        #expect(SafariSurface.isSearch("https://www.youtube.com/results?search_query=x") && !SafariSurface.isSearch("https://duckduckgo.com/") && !SafariSurface.isSearch("https://duckduckgo.com/?q=") && !SafariSurface.isSearch("https://a.example/?q=x"))
        #expect(await (s.surfaceForTests as? SafariSurface)?.results().to.map(\.absoluteString) == ["https://one.example/"], "no adverts")
        // One without results of the usual kind is waited for once, and not at every look.
        _ = try await s.open("https://duckduckgo.com/pictures?q=otters")
        let start = Date()
        _ = try await s.look(isBrief: true)
        #expect(-start.timeIntervalSinceNow < 1)
        // Opened once more, the same search loads anew, and its results come late again.
        for _ in 0..<2 { #expect(try await s.open("https://duckduckgo.com/?q=otters").text.contains("The first result")) }
        await s.close()
    }
}
