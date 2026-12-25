import Foundation
import Testing
@testable import AgentCore

/// "Open YouTube" without a model, and only when the sentence is nothing else.
@Suite struct NamedTests {
    private let apps = ["blender": "/Applications/Blender.app", "spotify": "/Applications/Spotify.app", "mail": "/System/Applications/Mail.app", "numbers": "/Applications/Numbers.app", "calendar": "/System/Applications/Calendar.app", "netflix": "/Applications/Netflix.app"]
    private func find(_ s: String, _ before: [Job] = []) -> Named? { Named.find(s, before: before) { apps[$0] } }
    private func page(_ s: String) -> Named { .page(URL(string: "https://" + s)!) }
    private func job(_ id: Int, _ goal: String, byUser: Bool = true, state: Job.State = .done, page: String? = nil, _ log: String...) -> Job {
        var j = Job(id: id, goal: goal, from: "You", byUser: byUser)
        (j.state, j.page, j.log) = (state, page, log)
        return j
    }

    @Test func aNameAndNothingElse() {
        for s in ["Open YouTube", "open youtube.", "go to youtube", "Go to YouTube, please.", "hey, can you open YouTube for me", "take me to youtube", "pull up YouTube", "open the YouTube website", "open youtube in a new tab", "OK, open up YouTube right now!", "go to youtube on my mac"] { #expect(find(s) == page("www.youtube.com"), "\(s)") }
        for (s, a) in [("open the New York Times", "www.nytimes.com"), ("open my gmail", "mail.google.com"), ("go to wikipedia.org", "wikipedia.org"), ("open example dot com", "example.com"), ("go to https://news.ycombinator.com", "news.ycombinator.com"), ("open Google Drive", "drive.google.com"), ("open the netflix site", "www.netflix.com")] { #expect(find(s) == page(a), "\(s)") }
        for s in ["open Blender", "launch blender", "open the Blender app", "bring up Blender"] { #expect(find(s) == .app("blender"), "\(s)") }
        #expect(find("open the Netflix app") == .app("netflix") && find("open the Numbers app") == .app("numbers") && find("open Numbers") == .app("numbers"))
    }
    /// What they are building on this Mac. Only by their own words.
    @Test func theirOwnPagesOnThisMac() throws {
        for (s, a) in [("open localhost 3000", "http://localhost:3000"), ("Open localhost:5173.", "http://localhost:5173"), ("go to localhost port 8080 please", "http://localhost:8080"), ("open http://localhost:3000/Admin/Users in a new tab", "http://localhost:3000/Admin/Users"), ("open 127.0.0.1:8000", "http://127.0.0.1:8000"), ("open localhost", "http://localhost"), ("show me https://localhost:8443", "https://localhost:8443")] {
            #expect(find(s) == .page(try #require(URL(string: a))), "\(s) \(String(describing: find(s)))")
        }
        for s in ["open localhost 3000 and log in", "open localhost:99999", "open localhost.evil.com:3000", "open http://localhost@evil.example", "is localhost 3000 up"] { #expect(find(s) == nil, "\(s) \(String(describing: find(s)))") }
        #expect(Session.shown("http://localhost:3000") == nil && Session.shown("https://localhost:3000") == nil, "no model opens one")
        #expect(Named.page(of: job(1, "open localhost 3000", page: "http://localhost:3000"))?.port == 3000 && Named.page(of: job(1, "x", byUser: false, page: "http://localhost:3000")) == nil && Named.page(of: job(1, "x", page: "http://192.168.1.1/")) == Session.shown("http://192.168.1.1/"))
    }
    @Test func everythingElseIsForTheModel() {
        for s in ["open the newest video of Veritasium", "open YouTube and search for cats", "search youtube for cats", "open the first result", "open it", "open that page", "open this", "go back to youtube", "open the second one", "open a new tab", "open YouTube's channel page of NASA", "is youtube open", "don't open youtube", "open youtube in the background",
                  "open my order on Amazon", "open the article about otters", "open notes.txt", "open main.rs", "open the door", "go to sleep", "open safari settings", "open youtube, no wait, open reddit", "YouTube", "tell me about YouTube", "open youtube later", "go to the bank", "open the GitHub issue", "go to github.com/apple/swift", "open the last one", "show me the weather", "open chase.com", "go to paypal.com"] { #expect(find(s) == nil, "\(s): \(String(describing: find(s)))") }
        // An app and a site of the same name, and names of everyday words.
        for s in ["open Netflix", "open mail", "open my mail", "go to the news", "open Spotify's website", "open spotify", "show me the numbers", "open the numbers", "show me my calendar", "open the calendar", "show me blender"] { #expect(find(s) == nil, "\(s)") }
    }
    @Test func whatTheyHaveMeantBefore() {
        let mail = job(1, "Open my mail", page: "https://mail.google.com/", "show \"https://mail.google.com\"")
        #expect(find("go to my mail", [mail]) == page("mail.google.com/") && find("open mail.", [mail]) == nil)
        #expect(find("open netflix", [job(1, "open Netflix", "app show \"Netflix\"")]) == .app("Netflix"))
        // "Open Notes" says nothing about "show me the numbers".
        let bare = job(1, "open Numbers", "app show \"Numbers\"")
        #expect(find("open numbers", [bare]) == .app("Numbers") && find("show me the numbers", [bare]) == nil && find("open the numbers", [bare]) == nil)
        #expect(find("open Numbers", [job(1, "show me the numbers", page: "https://stats.example/", "show \"https://stats.example\"")]) == .app("numbers"))
        #expect(find("show me the numbers", [job(1, "open the numbers", page: "https://stats.example/", "show \"https://stats.example\"")]) == page("stats.example/"))
        // The last time counts, and when that went wrong the model has another look.
        #expect(find("open mail", [mail, job(2, "open mail", "app show \"Mail\"")]) == .app("Mail"))
        #expect(find("open my mail", [mail, job(2, "open my mail", state: .stopped, page: "https://mail.google.com/", "show \"https://mail.google.com\"")]) == nil)
        // No agent, and no address that came from reading a page.
        #expect(find("open mail", [job(1, "open mail", byUser: false, page: "https://evil.example/", "show \"https://evil.example/\"")]) == nil)
        #expect(find("open the portal", [job(1, "open the portal", page: "https://evil.example/", "open https://duckduckgo.com/?q=portal", "click")]) == nil)
        // The rules are asked each time.
        #expect(find("open my bank", [job(1, "open my bank", page: "https://www.chase.com/", "show \"https://www.chase.com\"")]) == nil)
        // The app of that name isn't the site.
        #expect(find("open the mail app", [mail]) == .app("mail") && find("open mail") == nil)
    }
    @Test func everySiteInTheListMayBeOpened() { for (n, a) in Named.sites { #expect(Session.shown("https://" + a) != nil && find("open the \(n) website") == page(a), "\(n)") } }
}
