@testable import AgentCore
import AppKit
import Testing
import WebKit

@MainActor @Suite(.serialized) struct LoginTests {
    @Test func whatOneLoginCovers() {
        for (h, s) in [("github.com", "github.com"), ("gist.github.com", "github.com"), ("a.b.example.co.uk", "example.co.uk"), ("ada.github.io", "ada.github.io"), ("x.ada.github.io", "ada.github.io"), ("team.slack.com", "team.slack.com"), ("localhost", "localhost"), ("10.0.0.1", "10.0.0.1"), ("WWW.Shop.DK", "shop.dk")] { #expect(Logins.site(h) == s, "\(h)") }
    }
    @Test func aYesIsKeptAndCanBeTakenBack() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("logins-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        let l = Logins(file: f)
        l.refuse("a.com"); l.allow("b.com")
        #expect(l.wasRefused("a.com") && !l.allows("a.com"))
        let again = Logins(file: f)
        #expect(again.allows("b.com") && !again.allows("a.com"))
        try again.forget("b.com")
        #expect(!Logins(file: f).allows("b.com"))
    }
    @Test func aLoginIsOnlyUsedAfterAYes() async throws {
        var yes = false, asked: [String] = [], opened: [String] = []
        let s = Session(askedByUser: false, opener: { t in if case .account(let u) = t { opened.append(u.absoluteString) }; throw Failure("enough") }, ask: { _, _ in true }, login: { site, why, _ in asked.append("\(site): \(why)"); return yes })
        #expect(try await s.open("https://gist.github.com/x", account: true, why: "to look").text.contains("does not allow"))
        #expect(asked == ["github.com: to look"] && opened.isEmpty && s.refused)
        #expect(try await s.open("https://chase.com", account: true).failed && asked.count == 1, "banks are not even asked about")
        yes = true
        _ = try await s.open("https://gist.github.com/x", account: true)
        #expect(opened == ["https://gist.github.com/x"])
    }
    @Test func oneYesAnswersEverybodyWhoWaitsForThatLogin() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        async let a = d.ask(.login, who: "Claude", "one", "github.com"), b = d.ask(.login, who: "Codex", "two", "github.com"), c = d.ask(.login, who: "Codex", "three", "example.com")
        while d.questions.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
        d.answer(d.questions.first { $0.detail == "github.com" }!.id, true)
        #expect(d.questions.map(\.detail) == ["example.com"])
        d.answer(d.questions[0].id, false)
        let r = try await (a, b, c)
        #expect(r.0 && r.1 && !r.2)
    }
}
