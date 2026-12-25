@testable import AgentCore
import AppKit
import Testing

/// Pages in front of the user are read as soon as there is something to read, and not before. A stand-in takes the place of their Safari.
@MainActor @Suite(.serialized) struct PageSpeedTests {
    private static let more = String(repeating: "<script></script>", count: 5)
    private static let words = String(repeating: "Otters live in rivers. ", count: 40)
    private static func page(_ u: URL) -> String? {
        switch u.path() {
        case "/built": more + "<title>Built</title><h1>Loading</h1><div id=m></div><script>setTimeout(()=>{m.textContent='\(words) The end.'},600)</script>"
        case "/small": "<title>Small</title><h1>Only this</h1>"
        case "/steps": "<title>Steps</title><p>\(words)</p><button onclick=\"setTimeout(()=>{m.textContent='It came late'},150)\">Show more</button><div id=m></div>"
        case "/" where u.host() == "duckduckgo.com":
            """
            <title>Search</title><p>\(words)</p><div id=r></div>
            <a href="https://duckduckgo.com/article">Article</a>
            <script>setTimeout(()=>{r.innerHTML='<a data-testid="result-title-a" href="https://two.example.net/">Late result</a>'},300)</script>
            """
        case "/article" where u.host() == "duckduckgo.com":
            "<title>Article</title><p>\(words)</p><a href=\"https://duckduckgo.com/?q=otters\">Back to search</a>"
        default: nil
        }
    }
    private func session() -> Session {
        let f = Front(safari: PretendSafari(page: Self.page), knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
        return Session(askedByUser: true, front: f, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only Safari here") }; return w }, ask: { _, _ in false }, login: { _, _, _ in true })
    }
    private func id(_ text: String, _ name: String) throws -> Int { Int(try #require(Words.matches(#"\[(\d+) [a-z]+ ""# + name, text).first)[1])! }

    @Test func aPageThatBuildsItselfIsReadWhole() async throws {
        let s = session(), r = try await s.open("https://a.example/built")
        #expect(r.text.contains("The end."), "\(r.text)")
        await s.close()
    }
    @Test func aSmallOneAtOnce() async throws {
        let s = session(), start = Date(), r = try await s.open("https://a.example/small")
        #expect(r.text.contains("Only this") && start.timeIntervalSinceNow > -1.2)
        await s.close()
    }
    @Test func whatAStepBringsIsSeen() async throws {
        let s = session(), r = try await s.open("https://a.example/steps")
        let late = try await s.act([Action(["do": "click", "id": id(r.text, "Show more"), "harmless": true])])
        #expect(late.text.contains("It came late"), "\(late.text)")
        // Nothing is told twice.
        let again = try await s.look(isBrief: true)
        #expect(again.text.contains("Nothing changed") && !again.text.contains("Otters"))
        await s.close()
    }
    @Test func goingBackToAnEarlierSearchWaitsForItsResults() async throws {
        let s = session()
        let first = try await s.open("https://duckduckgo.com/?q=otters")
        #expect(first.text.contains("Late result"), "\(first.text)")
        let article = try await s.act([Action(["do": "click", "id": id(first.text, "Article"), "harmless": true])])
        #expect(article.text.contains("Back to search"), "\(article.text)")
        let back = try await s.act([Action(["do": "click", "id": id(article.text, "Back to search"), "harmless": true])])
        #expect(back.text.contains("Late result"), "\(back.text)")
        await s.close()
    }
}
