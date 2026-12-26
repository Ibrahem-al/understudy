@testable import AgentCore
import CoreGraphics
import Foundation
import Testing

/// A window made of named buttons, which writes down what was pressed.
@MainActor private final class Fake: Surface {
    var controls: [Int: Control]
    var pressed: [Int] = [], place = "shop.example", text: [String] = [], waits = false, isAsked = false, rows: [Int: String] = [:]
    /// `churns`: another page each time one looks.
    var churns = false, told: (String) -> Void = { _ in }
    var loads: Int { get { if churns { count += 1 }; return count } set { count = newValue } }
    private var count = 0
    func row(_ a: Action) async throws -> String { rows[a.id ?? 0] ?? "" }
    func halt() { told("halt") }
    var link: String? { "https://shop.example/" }
    init(_ c: [Int: Control]) { controls = c }
    func view() async throws -> View { View(lines: ["pressed \(pressed)"] + text, items: controls.keys.map { Item(id: $0, rect: .zero, named: true) }) }
    func settle() async throws { while waits { isAsked = true; try? await Task.sleep(for: .milliseconds(5)) } }
    var anywhere: Control?
    func about(_ a: Action) async throws -> Control? { a.id.flatMap { controls[$0] } ?? anywhere }
    var wrong: String?
    func act(_ a: Action) async throws -> String? { if let wrong { return wrong }; pressed.append(a.id ?? 0); return nil }
    /// A picture that can't be hurried.
    var takes = 0.0
    func spot(_: Action) async throws -> CGRect? { takes > 0 ? CGRect(x: 10, y: 10, width: 50, height: 20) : nil }
    func picture() async throws -> CGImage { let t = takes; await withCheckedContinuation { c in DispatchQueue.main.asyncAfter(deadline: .now() + t) { c.resume() } }; throw Failure("none") }
    func close() async { told("close") }
}

@MainActor private func eventually(_ what: Comment, _ f: () -> Bool) async {
    for _ in 0..<200 { if f() { return }; try? await Task.sleep(for: .milliseconds(10)) }
    Issue.record("never happened: \(what)")
}

/// What opens in the user's own browser.
@MainActor @Suite struct ShowingTests {
    /// A question never waits for its picture for long, also when that can't be stopped.
    @Test func theQuestionDoesntWaitForItsPicture() async throws {
        let page = Fake([1: Control(role: "button", name: "Pay")]), start = Date()
        page.takes = 5
        var after = 0.0
        let s = Session(askedByUser: true, opener: { _ in page }, ask: { _, _ in after = -start.timeIntervalSinceNow; return false })
        s.pictured = { #expect($0 == nil) }
        _ = try await s.open("shop.example")
        _ = try await s.askUser("Pay?", id: 1)
        #expect(after > 1.4 && after < 3, "\(after)")
    }
    @Test func whatTheUserSaysAboutIt() {
        for s in ["Find me a video about cats in the background", "do that in background please", "Go to Gmail but don't open it", "don’t open it", "dont show me the page", "look it up without opening it", "no need to open it", "Do not open the page", "run it on the background", "you don't have to open it", "I don't want you to open it", "you shouldn't open it", "don't just open it", "I'd rather you didn't open it", "I'll open it myself", "no, not open it, just tell me", "dont you open that", "can you not open it", "don't actually open it", "find me the video about cats, I don't need to see it", "find me the video but I don't want to watch it now", "don't open it, not in the background either", "never mind, don't open it, just give me the link", "don't take me there"] { #expect(Words.background(s) == true, "\(s)") }
        for s in ["open it", "actually open it for me", "ok show me that", "bring it up", "not in the background", "no not in the background open it", "no, open it", "take me there"] { #expect(Words.background(s) == false, "\(s)") }
        for s in ["find me the last video by ada the cook", "Go to my Gmail", "open youtube.com", "Open one more tab in Safari", "show me that in euros", "is it open that day", "I can't find it, open youtube", "I don't know the address. Open the library's page", "in pounds please", "click the second link and open it to check the weight", "what year did the metro open in Lisbon?", "just tell me the title instead", "just give me the name of the song", "find out why the file doesn't open", "why does this page not open", "Why won't the door open?", "it did not show the price, look again", "how come it never opens", "turn down the music in the background", "blur the person in the background", "What is the song in the background?", "remove the people in the background", "who is the man in the background", "is the video in the background still loading", "find a restaurant that's not open on Mondays", "is the library not open today", "are they not open on Sundays", "did the page not show it", "why don't you open it", "why didn't it open", "who's the guy in the background", "find a flight and tell me why does the first page not open", "it doesn't open", "Open the email I never opened", "Find restaurants not open on Mondays", "What did it not show?", "Check why this link never opens", "Play some jazz in the background", "can you put on some rain sounds in the background", "Um, turn down the music in the background", "Would you blur the person in the background?", "Remove the car in the background", "play some jazz and blues in the background", "turn down the music in the background and open youtube", "if it doesn't open tell me why", "Find restaurants not open today", "which pharmacies are not open right now", "Play this jazz playlist in the background", "Turn down the volume in the background", "Mute the tab in the background", "Why did it just not open?", "Why is this page stuck and not opening?", "I didn't mean to open Settings, close it", "Is there a person in the background?"] { #expect(Words.background(s) == nil, "\(s)") }
        for s in ["open it", "Okay, open it.", "bring it up", "now show me the page please", "Could you open it?"] { #expect(Words.isOpenIt(s), "\(s)") }
        for s in ["find me a song in the background", "find a video about cats in the background", "play the video in the background", "play it in the background", "do not open it now", "make a list of flights in the background", "I'd rather you did not open it", "not open it, please", "is it possible to do that without opening it", "Is the library open today? Don't open the page.", "Why is my internet slow, look it up without opening anything", "I didn't want you to open it", "Let's not open it", "Make a list of the best songs in the background", "delete the duplicate photos in the background", "what is the newest song in the background", "turn down the music in the background and find me a flight in the background", "is it raining tomorrow but don't open anything", "why is it so slow without opening it", "you didn't have to open it", "I did not ask you to open that", "find the name of the song in the background, don't open it", "I don't want anything opened", "look it up without anything being opened", "I don't want the page shown", "Find it but don't open until I say so", "is the library open today i don't want to see the page", "is the library open today i'll open it myself", "why is my internet slow i didn't ask you to open anything", "play some music and find me a flight in the background", "put on some jazz and look up recipes in the background", "Make sure it doesn't open", "I'd prefer if you didn't open it", "it's not necessary to open it", "Is the store open I don't need to see it", "play this in the background", "play that video in the background", "is it raining tomorrow and don't open anything", "why is it slow and look it up without opening a page"] { #expect(Words.background(s) == true, "\(s)") }
        for s in ["open it", "no, open it", "actually open it for me", "not in the background", "no not in the background open it", "No, not in the background please."] { #expect(Words.onlyShows(s), "\(s)") }
        for s in ["no", "scratch that, open Notes instead", "never mind, open it", "not in the background, and keep the mail", "open it in Notes", "don't open it", "stop"] { #expect(!Words.onlyShows(s), "\(s)") }
        for s in ["play it", "play the video", "open item 5", "open it in Notes and add a line", "open youtube.com", "show me cats"] { #expect(!Words.isOpenIt(s), "\(s)") }
    }
    @Test func outOfSightInOtherWords() {
        for s in ["I'd prefer you didn't open it", "I'd prefer if you didn't open it", "I'd rather it doesn't open", "I didn't tell you to open it", "I didn't want it to pop up", "it doesn't need to be opened", "find a flight, just don't open until I say so", "Can you get this done in the background", "I want this done in the background", "do all tasks in the background", "this should be done in the background", "I want you working in the background", "Play some music and can you find me a flight in the background", "play some music and add milk to my list in the background", "play some music while you look up flights in the background", "Is the library open today i'd rather you didn't open it", "is the library open today make sure it doesn't open", "Make sure it doesn't open on my screen", "I don't want it to open yet", "no need to open right now", "make sure it doesn't open when I'm working", "check if the library is open today and never open the page", "is the store open right now but let's not open the page", "check what the price is and just open it myself", "is the library open today and can you not open the page"] { #expect(Words.background(s) == true, "\(s)") }
        for s in ["What is on this page and whether or not it's open source", "Make sure Spotify doesn't open at startup", "make sure it doesn't open on login", "make sure Spotify doesn't open when I start my Mac", "I don't know if it's open right now", "find out why it never opens now", "close the tabs in the background", "if you didn't open the mail yet, open it", "what is being done in the background", "is that running in the background", "play some music and dim the lights", "what does it get done in the background", "I'd prefer the blue one", "Why shouldn't I open spam mails", "Find out why you shouldn't open spam", "Is it hard to open a restaurant myself", "Is a passport not needed to open an account", "make sure Slack doesn't open when my MacBook starts up", "make sure Slack doesn't open when my laptop starts up"] { #expect(Words.background(s) != true, "\(s)") }
    }
    /// A request that is taken back halfway.
    static let telorix = "find me a table at telorix in the background and show it once it's booked, actually nvm just open up the page where telorix takes bookings"
    @Test func whatIsSaidLastWins() {
        #expect(Words.instead(Self.telorix)?.now == "open up the page where telorix takes bookings" && Words.background(Self.telorix) == false && Words.later(Self.telorix) == nil)
        for s in ["find me a flight in the background, actually just open google flights", "look it up in the background. No wait, show me", "in the background, find a recipe, nvm open youtube", "check my mail in the background actually never mind open it"] { #expect(Words.background(s) == false, "\(s)") }
        for s in ["open youtube, actually no wait do it in the background", "open github, never mind, find the repo in the background", "find me a flight in the background, actually make it two people", "in the background, look up the weather, no wait make it for Rome", "find it in the background, never mind the cookie notice", "don't actually open it", "I don't want you to actually open it"] { #expect(Words.background(s) == true, "\(s)") }
        for s in ["find me a flight later, actually do it now", "later, find a hotel in Lisbon, nvm just open youtube", "add it to the queue, no wait, open it now"] { #expect(Words.later(s) == nil, "\(s) \(Words.later(s) ?? "-")") }
        for (s, g) in [("open youtube, no wait, do it later", "Open youtube"), ("open youtube, never mind, open github later", "Open github")] { #expect(Words.later(s) == g, "\(s) \(Words.later(s) ?? "-")") }
        for s in ["open what it actually costs", "find out who actually won", "never mind", "open github"] { #expect(Words.instead(s) == nil, "\(s)") }
    }
    /// Only then a task may end with the page and nobody looks at it.
    @Test func nothingMoreThanOpening() {
        for s in ["go to youtube", "open up my calendar", "Go to GitHub (github.com) in the web browser", "open youtube.com", "search youtube for otters", "please open my github notifications", "take me to amazon", "open youtube, actually nvm just go to github"] { #expect(Words.isOnlyOpening(s), "\(s)") }
        for s in [Self.telorix, "go to telorix and sign in for me", "go to Delorix support and ask somebody there about a refund", "go to schoolweb and log in", "open schoolweb and sign me in", "go to github, sign in", "go to youtube then play lofi", "open the telorix chat", "go to amazon and add batteries to my cart", "open Sam's newest video", "go to netflix so I can log in", "search youtube for otters and play the first one", "open youtube and github", "what is on schoolweb", "log me in to schoolweb", "open the library page where I can see my loans"] { #expect(!Words.isOnlyOpening(s), "\(s)") }
    }
    @Test func whatPlainlyAsksToSee() {
        for s in ["find me the last video by ada the cook", "On books.toscrape.com, show me the book \"A Light in the Attic\"", "play despacito", "open my github notifications", "Go to GitHub (github.com) in the web browser", "Open YouTube and play a song by Adele", "find a video about cats"] { #expect(Words.wantsToSee(s), "\(s)") }
        for s in ["Look up on Wikipedia in which year the metro opened in Lisbon", "Go to books.toscrape.com and tell me the first price", "find me a video about cats, in the background", "is the library open today?", "How much is the first book on books.toscrape.com", "find ada's latest youtube video but don't open it", "Go to example.com and check the price", "Find out if I need a visa to go to Japan", "find the cheapest train to go to Malmö", "Go to example.com and download the PDF", "go to amazon and add batteries to my cart", "Find me a video about otters, just the link", "Open an issue in my repo saying the build is broken"] { #expect(!Words.wantsToSee(s), "\(s)") }
    }
    @Test func aListIsNotTheVideo() {
        let last = "find me sam's last video", all = "show me sam's videos"
        for s in ["https://www.youtube.com/@sam/videos", "https://www.youtube.com/results?search_query=sam", "https://youtube.com/"] { #expect(Words.isOnlyAList(URL(string: s)!, for: last) && !Words.isOnlyAList(URL(string: s)!, for: all), "\(s)") }
        for s in ["https://www.youtube.com/watch?v=x", "https://www.youtube.com/shorts/x", "https://vimeo.com/x", "https://notyoutube.com/"] { #expect(!Words.isOnlyAList(URL(string: s)!, for: last), "\(s)") }
    }
    @Test func onlyOrdinarySecureAddresses() {
        for s in ["https://mail.google.com", "HTTPS://example.com", "youtube.com", "http://example.com/x"] { #expect(Session.shown(s)?.scheme == "https", "\(s)") }
        for s in ["https://google.com@evil.example/", "https://a:b@evil.example/", "javascript:alert(1)", "file:///etc/hosts", "mailto:a@b.c", "x-apple.systempreferences:", "https://localhost/", "https://ch%61se.com/", "https://chase.com/", "Notes", "/Applications/Notes.app", ""] { #expect(Session.shown(s) == nil, "\(s)") }
    }
    /// Said later, it counts for this task only, and the last word counts.
    @Test func theLastWordCounts() async {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }
        let a = d.add("find a video", from: "You", byUser: true).id, b = d.add("find another", from: "You", byUser: true).id
        #expect(d.job(a)?.background == nil)
        d.tell(a, "do that in the background")
        #expect(d.job(a)?.background == true && d.job(b)?.background == nil)
        d.tell(a, "the one with the dog")
        #expect(d.job(a)?.background == true)
        _ = d.readNews(a)
        d.tell(a, "no, open it")
        #expect(d.job(a)?.background == false && d.hasNews(a) && !d.hasOtherNews(a))
        d.tell(a, "stop, not that one")
        #expect(d.job(a)?.background == false && d.hasOtherNews(a), "it hasn't read that yet")
        d.stopAll()
    }
    /// What a task has begun on the side may still ask something when the task is over.
    @Test func aQuestionGoesWithItsTask() async {
        let d = Desk(file: nil) { _, ask in
            Task { _ = try? await ask(.approve, "Go on?", "") }
            try? await Task.sleep(for: .milliseconds(100))
            return .init(state: .done, answer: "Done.")
        }
        let a = d.add("pause the music", from: "You", byUser: true).id
        #expect(await d.wait(a, seconds: 5)?.state == .done && d.questions.isEmpty)
    }
    /// A model may open the same page twice, side by side.
    @Test func theSamePageIsNotOpenedTwice() async throws {
        var opened = 0
        let s = Session(askedByUser: true, opener: { _ in opened += 1; return Fake([1: Control(role: "button", name: "Next")]) }, ask: { _, _ in false })
        _ = try await s.open("https://mail.google.com")
        #expect(try await s.open("https://mail.google.com", keep: true).text.contains("already") && opened == 1)
        _ = try await s.open("https://example.com", keep: true)
        #expect(opened == 2)
        _ = try await s.act([Action(["do": "click", "id": 1])], window: 1)
        _ = try await s.open("https://mail.google.com", keep: true)
        #expect(opened == 3, "the first one has gone on")
    }
}

@MainActor @Suite struct ApprovalTests {
    @Test func refusedEntryDoesNotCountButAPossibleWriteDoes() async throws {
        let page = Fake([1: Control(role: "field", name: "Card number", card: true), 2: Control(role: "button", name: "Comment"), 3: Control(role: "field", name: "Your thoughts")])
        let s = Session(askedByUser: true, opener: { _ in page }, ask: { _, _ in false })
        _ = try await s.open("shop.example")
        let comment = Action(["do": "click", "id": 2, "harmless": true])
        let refused = Action(["do": "set", "id": 1, "text": "123"])
        #expect(try await s.act([refused]).failed && page.pressed.isEmpty)
        #expect(try await !s.act([comment]).failed)
        page.wrong = "the connection broke after typing"
        let partial = try await s.act([Action(["do": "type", "id": 3, "text": "Lovely"])])
        #expect(partial.failed && partial.text.contains("connection broke"))
        page.wrong = nil
        #expect(try await s.act([refused]).failed)
        #expect(try await s.act([comment]).text.contains("the user has to agree first"))
        #expect(page.pressed == [2])
    }

    private let shop = Fake([1: Control(role: "button", name: "Send"), 2: Control(role: "button", name: "Pay"), 3: Control(role: "button", name: "Remove"), 4: Control(role: "button", name: "Next"), 5: Control(role: "field", name: "Password", secret: true), 6: Control(role: "button", name: "Send copy"), 7: Control(role: "button", name: "Reply"), 8: Control(role: "field", name: "Comment"), 9: Control(role: "field", name: "Search messages")])
    private func click(_ i: Int, harmless: Bool = false) -> [Action] { [Action(["do": "click", "id": i, "harmless": harmless])] }
    private func session(_ yes: Bool, _ heard: @escaping (String, String) -> Void = { _, _ in }) -> Session {
        let s = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { heard($0, $1); return yes })
        s.add(shop)
        return s
    }

    @Test func nothingRiskyWithoutAYes() async throws {
        let s = session(true)
        for i in [1, 2, 3, 5] { let r = try await s.act(i == 5 ? [Action(["do": "set", "id": 5, "text": "x"])] : click(i)); #expect(r.failed && r.text.contains("NOT DONE"), "\(i)") }
        #expect(try await s.act(click(1, harmless: true)).failed, "calling it harmless is not enough to send")
        #expect(shop.pressed.isEmpty)
        #expect(try await !s.act(click(4)).failed)
        #expect(try await !s.act(click(3, harmless: true)).failed)
        #expect(shop.pressed == [4, 3])
    }
    /// "Reply" opens a form first and sends it later, under the same name.
    @Test func afterSomethingWasEnteredTheModelCantWaveASendThrough() async throws {
        let s = session(true)
        func set(_ i: Int) -> [Action] { [Action(["do": "set", "id": i, "text": "Hello"])] }
        #expect(try await !s.act(click(7, harmless: true)).failed, "opens the form")
        #expect(try await !s.act(set(9)).failed)
        #expect(try await !s.act(click(7, harmless: true)).failed, "a search is nothing to send")
        #expect(try await !s.act(set(8)).failed)
        let r = try await s.act(click(7, harmless: true))
        #expect(r.failed && r.text.contains("NOT DONE") && shop.pressed == [7, 9, 7, 8])
        #expect(try await !s.act(click(3, harmless: true)).failed, "the others as before")
        _ = try await s.askUser("Send the reply?", id: 7)
        #expect(try await !s.act(click(7)).failed)
        #expect(try await !s.act(click(7, harmless: true)).failed, "it is sent, and a new form can open")
    }
    @Test func aYesCoversOnlyWhatWasAsked() async throws {
        var heard = ""
        let s = session(true) { heard = $1 }
        #expect(try await s.askUser("Send it?", id: nil).failed)
        _ = try await s.askUser("Send it to Ada?", id: 1)
        #expect(heard == "presses “Send” on shop.example")
        #expect(try await s.act(click(2)).failed, "a yes to sending is not a yes to paying")
        #expect(try await !s.act(click(1)).failed)
        #expect(try await s.act(click(1)).failed && shop.pressed == [1], "once")
        _ = try await s.askUser("Send it to Ada?", id: 1)
        shop.place = "other.example"
        #expect(try await s.act(click(1)).failed, "not on another site")
        shop.place = "shop.example"
        _ = try await s.askUser("Send it to Ada?", id: 1)
        #expect(try await !s.act(click(4)).failed)
        #expect(try await s.act(click(1)).failed, "and not after something else was done first")
        let two = Fake([1: Control(role: "button", name: "Send")])
        _ = try await s.askUser("Send it to Ada?", id: 1)
        s.add(two)
        #expect(try await s.act(click(1)).failed, "not in another window")
        #expect(shop.pressed == [1, 4] && two.pressed.isEmpty)
        let page = session(true)
        _ = try await page.askUser("Send it to Ada?", id: 1)
        shop.loads += 1
        #expect(try await page.act(click(1)).failed, "a page that was loaded anew gives the same number to something else")
        let spot = Action(["do": "click", "x": 5, "y": 5]), there = Fake([:])
        there.anywhere = Control(role: "button", name: "Delete")
        let s2 = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s2.add(there)
        _ = try await s2.askUser("Delete it?", id: nil, action: spot)
        #expect(try await s2.act([Action(["do": "scroll", "text": "down"]), spot]).failed && there.pressed == [0], "after scrolling, something else is there")
        _ = try await s2.askUser("Delete it?", id: nil, action: spot)
        #expect(try await !s2.act([spot]).failed)
    }
    /// The step may bring up its own "Really?", and only that belongs to it.
    @Test func aYesReachesTheConfirmationOfItsStep() async throws {
        let page = Fake([1: Control(role: "button", name: "Delete"), 2: Control(role: "button", name: "Pay")]), s = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s.add(page)
        for confirm in [7: Control(role: "button", name: "Delete", around: "Delete the report? This can't be undone."), 8: Control(role: "button", name: "Delete", around: "All reports")] {
            page.controls = page.controls.filter { $0.key < 7 }
            _ = try await s.look()
            _ = try await s.askUser("Delete the report?", id: 1)
            #expect(try await !s.act(click(1)).failed)
            page.controls[confirm.key] = confirm.value
            #expect(try await s.act(click(confirm.key)).failed == (confirm.key == 8), "\(confirm.key)")
            #expect(try await s.act(click(confirm.key)).failed, "once")
        }
    }
    /// A list that is drawn anew, with another "Delete" in it, is not the confirmation of the first.
    @Test func aYesEndsWithItsStep() async throws {
        let page = Fake([1: Control(role: "button", name: "Delete", around: "Ada: Can you delete this?")]), s = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s.add(page)
        func after(_ c: Control, _ between: [Action] = []) async throws -> Bool {
            page.controls = [1: Control(role: "button", name: "Delete", around: "Ada: Can you delete this?")]
            page.text = ["# Comments", "Ada: Can you delete this? [1 button \"Delete\"]", "Bob: Are you sure? [2 button \"Reply\"] [3 button \"Delete\"]"]
            _ = try await s.look()
            _ = try await s.askUser("Delete Ada’s comment?", id: 1)
            #expect(try await !s.act(click(1)).failed)
            page.controls[9] = c
            if !between.isEmpty { _ = try await s.act(between) }
            return try await !s.act(click(9)).failed
        }
        #expect(try await !after(Control(role: "button", name: "Delete", around: "Bob: Are you sure? Reply Delete")), "that question was there before")
        #expect(try await !after(Control(role: "button", name: "Delete", around: "Bob: Are you sure? Reply Delete", isInDialog: true)), "also in a dialog")
        #expect(try await !after(Control(role: "button", name: "Delete", around: "Cem: What time is it? Reply Delete")), "a question about something else")
        #expect(try await !after(Control(role: "button", name: "Delete", around: "Delete this comment? This can’t be undone."), [Action(["do": "scroll", "text": "down"])]), "not after looking further")
        #expect(try await after(Control(role: "button", name: "Delete", around: "Delete this comment? This can’t be undone. Cancel Delete")))
        #expect(try await after(Control(role: "button", name: "Delete", around: "Remove it for everyone? Cancel Delete", isInDialog: true)))
        page.controls[10] = Control(role: "field", name: "Comment")
        #expect(try await !after(Control(role: "button", name: "Delete", around: "Delete this comment? This can’t be undone."), [Action(["do": "set", "id": 10, "text": "x"])]), "filling in something else ends it")
    }
    /// A list that is drawn anew can use the same button, with the same number, for another row.
    @Test func aYesIsForItsRow() async throws {
        let page = Fake([1: Control(role: "button", name: "Delete")]), s = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s.add(page)
        page.rows[1] = "a.txt 3 KB Delete"
        _ = try await s.askUser("Delete a.txt?", id: 1)
        page.rows[1] = "b.txt 4 KB Delete"
        #expect(try await s.act(click(1)).failed && page.pressed.isEmpty)
        _ = try await s.askUser("Delete b.txt?", id: 1)
        #expect(try await s.act([Action(["do": "double_click", "id": 1])]).failed && page.pressed.isEmpty, "a yes to one click is none to two")
        #expect(try await !s.act(click(1)).failed)
        _ = try await s.askUser("Press Return?", id: nil, action: Action(["do": "key", "text": "return"]))
        page.anywhere = Control(role: "button", name: "Send to everyone")
        #expect(try await s.act([Action(["do": "key", "text": "return"])]).failed && page.pressed == [1], "something else has the keyboard by now")
    }
    /// Two dialogs in a row, or a page that was loaded anew: the second question is another one.
    @Test func aYesCoversOneDialog() async throws {
        func dialog(_ t: String) -> Control { Control(role: "dialog", name: t) }
        let page = Fake([:]), s = Session(askedByUser: false, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s.add(page)
        func start(_ c: Control = Control(role: "button", name: "Delete")) async throws {
            (page.controls, page.pressed) = ([1: c], [])
            _ = try await s.askUser("Delete a.txt?", id: 1)
            #expect(try await !s.act(click(1)).failed)
        }
        try await start()
        page.controls = [90: dialog("Delete a.txt?")]
        #expect(try await !s.act(click(90)).failed)
        page.controls = [90: dialog("Delete b.txt?")]
        #expect(try await s.act(click(90)).failed, "the next one")
        try await start(dialog("Delete a.txt?"))
        page.controls = [90: dialog("Delete b.txt?")]
        #expect(try await s.act(click(90)).failed, "the yes was to the dialog itself")
        let sure = Control(role: "button", name: "Delete", around: "Delete this file? This can’t be undone.")
        for (what, change) in [("it was only out of view", { $0[9]!.isOld = true }), ("a notice asks nothing", { $0[9]!.around = "a.txt will be permanently deleted in 30 days. Delete" }),
                               ("a question mark alone", { $0[9] = Control(role: "button", name: "Delete", around: "Files ? Delete", isInDialog: true) }), ("another page", { _ in page.loads += 1 })] as [(Comment, (inout [Int: Control]) -> Void)] {
            try await start()
            page.controls[9] = sure
            change(&page.controls)
            #expect(try await s.act(click(9)).failed, what)
        }
        try await start()
        page.controls[9] = sure
        #expect(try await !s.act(click(9)).failed)
    }
    /// An app can take seconds to quit, and meanwhile nothing may be pressed in the others.
    @Test func stopReachesEveryWindowFirst() async throws {
        let s = session(true)
        var heard: [String] = []
        for _ in 0..<2 { let f = Fake([:]); f.told = { heard.append($0) }; s.add(f) }
        await s.close()
        #expect(heard == ["halt", "halt", "close", "close"])
    }
    /// An app can take a minute to open. Whoever opens it has to hear at once that it was stopped.
    @Test func stopReachesAnAppThatIsOpening() async throws {
        var hasBegun = false, heard = false
        let late = Fake([:]), s = Session(askedByUser: false, opener: { _ in
            hasBegun = true
            for _ in 0..<500 { if Task.isCancelled { heard = true; break }; try? await Task.sleep(for: .milliseconds(10)) }
            return late
        }, ask: { _, _ in true })
        var last: [String] = []
        late.told = { last.append($0) }
        let t = Task { try await s.open("shop.example") }
        await eventually("it opens") { hasBegun }
        await s.close()
        await #expect(throws: CancellationError.self) { try await t.value }
        #expect(heard && last.contains("close"), "and what still came is closed")
    }
    /// The user pauses between the check and the click, and the page goes on by itself.
    @Test func aStepIsJudgedAgainAfterAPause() async throws {
        let page = Fake([1: Control(role: "button", name: "Next")])
        var passes = 0
        let s = Session(askedByUser: false, check: { passes += 1; if passes == 2 { page.controls[1] = Control(role: "button", name: "Pay now"); try? await Task.sleep(for: .milliseconds(80)) } }, opener: { _ in throw Failure("no") }, ask: { _, _ in true })
        s.add(page)
        #expect(try await s.act(click(1)).failed && page.pressed.isEmpty)
        (page.controls[1], page.churns) = (Control(role: "button", name: "Next"), true)
        #expect(try await s.act(click(1)).text.contains("keeps loading") && page.pressed.isEmpty)
    }
    /// An agent that didn't wait for the answer has to hear a no, and must not simply ask again.
    @Test func aNoReachesTheAgent() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, page = Fake([1: Control(role: "button", name: "Send"), 4: Control(role: "button", name: "Next")])
        let c = Commands(desk: d, allowed: { true }) { _ in { _ in page } }
        func run(_ command: String, _ a: [String: Any] = [:]) async throws -> [String: Any] { try await c.run(command, a.merging(["session": "a", "wait": 0.1]) { $1 }, "Codex") }
        func ask() async throws -> [String: Any] { try await run("ask_user", ["question": "Send it?", "id": 1]) }
        let next = ["actions": [["do": "click", "id": 4]]]
        _ = try await run("open", ["address": "shop.example"])
        for command in ["act", "look", "other"] {
            #expect(try await ask()["waiting"] as? Bool == true)
            await eventually("the question is there") { d.question != nil }
            d.answer(try #require(d.question).id, false)
            try await Task.sleep(for: .milliseconds(300))
            if command == "look" { _ = try? await run("look") }
            let r = try await command == "act" ? run("act", next) : command == "look" ? ask() : run("ask_user", ["question": "Something else?", "id": 1])
            #expect(r["state"] as? String == "no" && (r["text"] as? String ?? "").contains("said no") && d.question == nil && page.pressed.isEmpty, "\(command): \(r)")
        }
        #expect(try await run("act", next)["failed"] == nil && page.pressed == [4])
        c.stopAll()
    }
    /// It is stopped while the Keychain still thinks.
    @Test func nobodyIsAskedForAnAgentThatIsGone() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        var isThere = false, goesOn = false
        let c = Commands(desk: d, allowed: { true }, login: { _, asking in { site, why, _ in
            isThere = true
            while !goesOn { try? await Task.sleep(for: .milliseconds(5)) }
            return try await asking(.login, why, site)
        } }) { _ in { _ in Fake([:]) } }
        let t = Task { try await c.run("open", ["session": "a", "address": "shop.example", "account": true], "Codex") }
        await eventually("it looks for the login") { isThere }
        c.stop(session: "a")
        goesOn = true
        _ = try? await t.value
        #expect(d.questions.isEmpty)
    }
    /// The user stops an agent, or it closes the window, while its page is still loading.
    @Test func closingWhileAPageLoads() async throws {
        for how in 0..<3 {
            let page = Fake([1: Control(role: "button", name: "Next")]), s = Session(askedByUser: false, opener: { _ in page }, ask: { _, _ in true })
            if how > 0 { _ = try await s.open("example.com") }
            page.waits = true
            let t = Task { try await how == 1 ? s.act(click(1)) : s.open("example.com", keep: true) }
            await eventually("it loads") { page.isAsked }
            if how == 2 { for n in 1...2 { _ = try await s.close(n) } } else { await s.close() }
            page.waits = false
            #expect((try? await t.value)?.failed ?? true, "\(how)")
        }
    }
    /// One question for one message, with the text in it: it isn't asked while the message is still empty, and never held up twice.
    @Test func theMessageIsTypedBeforeTheQuestion() async throws {
        let chat = Fake([1: Control(role: "button", name: "Send"), 2: Control(role: "field", name: "Message", message: true), 3: Control(role: "field", name: "To"), 4: Control(role: "field", name: "Search messages", message: true), 5: Control(role: "textbox", name: "Reply", message: true), 6: Control(role: "field", name: "A message for the seller (optional)", message: true)])
        func fresh() -> (Session, () -> Int) {
            var n = 0
            let s = Session(askedByUser: true, opener: { _ in throw Failure("no") }, ask: { _, _ in n += 1; return true })
            s.add(chat)
            return (s, { n })
        }
        func set(_ i: Int, _ t: String = "Hello") -> [Action] { [Action(["do": "set", "id": i, "text": t])] }
        let send = [Action(["do": "click", "id": 1])], empty = "[2 field \"Message\" = \"\"]"
        for lines in [[empty], ["[3 field \"To\" = \"Ada\"] \(empty)"], ["[4 field \"Search messages\" = \"Ada\"]", empty], ["[2 field = \" \"]"], ["[5 textbox \"Reply\" = \"\" (disabled)]"],
                      // What may be left out is another one.
                      ["[3 field \"Phone (optional)\" = \"\"] \(empty)"], ["Phone (optional) [3 field = \"\"] Message [2 field = \"\"]"], ["\(empty) Phone (optional) [3 field = \"555\"]"]] {
            chat.text = lines
            let (s, asked) = fresh()
            _ = try await s.look()
            let r = try await s.askUser("Send it to Ada?", id: 1)
            #expect(r.failed && r.yes == nil && r.text.contains("still empty") && asked() == 0, "\(lines)")
            #expect(try await s.act(send).failed, "nothing was agreed to")
            #expect(try await s.askUser("Send it to Ada?", id: 1).yes == true && asked() == 1, "told once: \(lines)")
        }
        // Typed after that, it is asked once, and the next message is a new one.
        chat.text = [empty]
        let (s, asked) = fresh()
        _ = try await s.look()
        for n in 1...2 {
            #expect(try await s.act(set(3, "Ada")).failed == false, "whom it is for is no message")
            #expect(try await s.askUser("Send it to Ada?", id: 1).failed && asked() == n - 1)
            chat.text = ["[2 field \"Message\" = \"Hello\"]"]
            #expect(try await !s.act(set(2)).failed)
            #expect(try await s.askUser("Send “Hello” to Ada?", id: 1).yes == true && asked() == n)
            chat.text = [empty]
            #expect(try await !s.act(send).failed)
            #expect(try await s.act(send).failed, "one yes, one message")
        }
        // As strict as before: another text after the yes ends it.
        chat.text = ["[2 field \"Message\" = \"Hello\"]"]
        #expect(try await !s.act(set(2)).failed)
        #expect(try await s.askUser("Send “Hello” to Ada?", id: 1).yes == true)
        #expect(try await !s.act(set(2, "Bye")).failed)
        #expect(try await s.act(send).failed)
        // Asked at once: a field that says nothing about itself, none at all, one with a text besides an empty one, and one that looks empty after typing.
        for (lines, types) in [(["[2 field \"Message\"]"], false), (["Chat with Ada"], false), ([empty, "[5 textbox \"Reply\" = \"Hello\"]"], false), (["[4 field \"Search messages\" = \"\"]"], false), (["[6 field \"A message for the sel…\" = \"\"]"], false), (["Message (Optional) \(empty)"], false), (["\(empty) (optional) [1 button \"Send\"]"], false), ([empty], true)] {
            chat.text = lines
            let (s, asked) = fresh()
            _ = try await s.look()
            if types { _ = try await s.act(set(2)) }
            #expect(try await s.askUser("Send it to Ada?", id: 1).yes == true && asked() == 1, "\(lines)")
        }
        // What was refused or went wrong is not in the field.
        chat.text = [empty]
        for how in ["refused", "failed"] {
            let (s, asked) = fresh()
            _ = try await s.look()
            chat.wrong = how == "failed" ? "[2] can't be typed into" : nil
            #expect(try await s.act([Action(["do": "type", "id": 2, "text": how == "failed" ? "Hello" : "Hello\n"])]).failed)
            chat.wrong = nil
            #expect(try await s.askUser("Send it to Ada?", id: 1).text.contains("still empty") && asked() == 0, "\(how)")
        }
        // The text is in the step itself.
        let (t, heard) = fresh()
        _ = try await t.look()
        #expect(try await t.askUser("Send “Hello” to Ada?", id: nil, action: Action(["do": "type", "id": 2, "text": "Hello\n"])).yes == true && heard() == 1)
    }
    /// "Not yet" ends with the answer to what the task has asked, and "in the background" doesn't.
    @Test func notYetIsUntilTheyHaveAnswered() async throws {
        for (goal, text, isBehind) in [("find two hotels in Oslo, do not open anything yet", "the second one", nil), ("find two hotels in Oslo but don’t open them yet", "the second one", nil), ("find two hotels in Oslo, don't open anything yet", "the second one, in the background", true),
                                       ("find two hotels in the background and don't open anything yet", "the second one", true), ("find two hotels in Oslo, don't open them", "the second one", true), ("find two hotels in the background, nothing is booked yet", "the second one", true)] as [(String, String, Bool?)] {
            let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "Which one?") }
            let a = d.add(goal, from: "You", byUser: true)
            #expect(a.background == true, "\(goal)")
            _ = await d.wait(a.id, seconds: 5)
            #expect(try #require(d.answer(a.id, text)).background == isBehind, "\(goal): \(text)")
        }
    }
    @Test func aNoIsFinal() async throws {
        let s = session(false)
        #expect(try await s.askUser("Send?", id: 1).text.contains("said no"))
        #expect(s.refused)
        #expect(try await s.act(click(1)).failed && shop.pressed.isEmpty)
    }
    @Test func closedSitesAreNotOpened() async throws {
        var opened = 0
        let s = Session(askedByUser: false, opener: { _ in opened += 1; return Fake([:]) }, ask: { _, _ in true })
        for a in ["chase.com", "https://mail.google.com", "Terminal", "ftp://x"] { #expect(try await s.open(a).failed, "\(a)") }
        #expect(opened == 0)
        #expect(try await !s.open("example.com").failed && opened == 1)
        _ = try await s.open("example.org", keep: true)
        #expect(opened == 2)
    }
}

@MainActor @Suite struct DeskTests {
    /// Tasks end when the test says so.
    private final class Work { var go: [Int: CheckedContinuation<Void, Never>] = [:]; func end(_ i: Int) { go.removeValue(forKey: i)?.resume() } }
    private func desk(_ w: Work, file: URL? = nil, away: @escaping () -> Double = { 0 }, locked: @escaping () -> Bool = { false }) -> Desk {
        Desk(file: file, away: away, locked: locked) { j, ask in
            if j.goal == "ask" { do { return .init(state: try await ask(.approve, "OK?", "x") ? .done : .failed, answer: "answered") } catch { return .init(state: .stopped, answer: "") } }
            await withTaskCancellationHandler { await withCheckedContinuation { w.go[j.id] = $0 } } onCancel: { Task { @MainActor in w.end(j.id) } }
            return .init(state: .done, answer: "did \(j.goal)")
        }
    }

    @Test func agentsTakeTurnsAndTheUserGoesFirst() async {
        let w = Work(), d = desk(w), a = [("a1", "x"), ("a2", "y"), ("a3", "x"), ("a4", "z")].map { d.add($0, from: "Claude", byUser: false, owner: $1).id }
        #expect(d.active.map(\.id) == [a[0], a[1]] && d.isTurn(a[0]) && d.job(a[2])?.why == "it comes after “a1”" && d.job(a[3])?.why == "")
        let mine = d.add("mine", from: "You", byUser: true)
        #expect(mine.state == .working)
        await eventually("mine begins") { w.go.count == 1 }
        d.finish(a[0], .done, "All fine.")
        #expect(d.job(a[0])?.answer == "All fine." && d.waiting.map(\.id) == [a[2], a[3]], "while the user's own and one of theirs work, there is no room")
        w.end(mine.id)
        await eventually("the next one's turn") { d.isTurn(a[2]) }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(w.go.isEmpty && d.job(a[2])?.state == .working, "the app's own model does nothing for them")
        d.stopAll()
        #expect(d.active.isEmpty && d.job(a[3])?.state == .stopped && d.job(a[1])?.state == .stopped && !d.isTurn(a[2]))
    }
    @Test func whatWentWrongIsToldToThem() {
        #expect(Words.whyNot(SafariSurface.gone) == "You closed the tab." && Words.whyNot("the user hasn't allowed Notes") == "It didn't work: you haven't allowed Notes." && Words.whyNot("it took too long") == "It didn't work: it took too long.")
    }
    /// After a crash one card says it, and nothing goes on by itself.
    @Test func whatWasStillGoingIsOffered() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("us-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        func job(_ i: Int, _ state: Job.State, ago: Double = 60, byUser: Bool = true, later: Bool = false) -> Job {
            var j = Job(id: i, goal: "wish \(i)", from: byUser ? "You" : "Claude", byUser: byUser)
            (j.state, j.started, j.later, j.log) = (state, later ? nil : Date(timeIntervalSinceNow: -ago), later ? true : nil, ["step of \(i)"])
            return j
        }
        try JSONEncoder().encode([job(1, .working), job(2, .done), job(3, .asking), job(4, .working, ago: 20_000), job(5, .working, byUser: false), job(6, .waiting, later: true)]).write(to: f)
        var began: [Int] = []
        let d = Desk(file: f) { j, _ in began.append(j.id); return .init(state: .done, answer: "x") }
        #expect(d.cutOff == [1, 3] && d.job(4)?.cut == true && d.job(6)?.state == .paused && d.job(1)?.state == .stopped)
        for _ in 0..<20 { await Task.yield() }
        #expect(began.isEmpty)
        d.furtherCutOff()
        await eventually("both go on") { began.count == 2 }
        #expect(d.cutOff.isEmpty && began.compactMap { d.job($0)?.follows }.sorted() == [1, 3] && d.job(1)?.cut == nil)
        #expect(Desk(file: f) { _, _ in .init(state: .done, answer: "") }.cutOff.allSatisfy { ![1, 3].contains($0) }, "once")
    }
    /// "Go on" and "Do it again": with everything they had changed about it, and "go on" also with what was done.
    @Test func aCutOffTaskGoesOnFromThere() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("us-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        var got: [Job] = [], isCut = true, w = Work()
        let d = Desk(file: f) { j, _ in
            got.append(j)
            if j.goal == "slow" { await withTaskCancellationHandler { await withCheckedContinuation { w.go[j.id] = $0 } } onCancel: { Task { @MainActor in w.end(j.id) } } }
            await Task.yield()
            return .init(state: isCut ? .failed : .done, answer: "x", page: "https://a.example/\(j.id)", isCut: isCut, log: ["step of \(j.id)"], read: ["\(j.id).example"])
        }
        let a = d.add("find a flight to Rome in the background", from: "You, by voice", byUser: true, spoken: true).id
        #expect(d.tell(a, "no, to Oslo") && d.tell(a, "open it"))
        await eventually("cut off") { d.job(a)?.cut == true }
        #expect(d.job(a)?.title == "find a flight to Rome in the background · no, to Oslo · open it" && d.lastCut == a)
        let b = try #require(d.further(a))
        #expect(b.wish == d.job(a)?.wish && b.spoken == true && b.background == false && b.follows == a && d.job(a)?.cut == nil && d.further(a) == nil, "once")
        await eventually("again") { d.job(b.id)?.cut == true }
        isCut = false
        let c = try #require(d.further(b.id))
        #expect(d.tell(c.id, "two seats"))
        #expect(d.before(c.id).map(\.log) == [["step of \(a)"], ["step of \(b.id)"]])
        #expect(d.before(c.id).map(\.read) == [["\(a).example"], ["\(b.id).example"]])
        await eventually("done") { d.job(c.id)?.state == .done }
        #expect(d.job(c.id)?.cut == nil && d.lastCut == nil && d.further(c.id) == nil)
        let e = try #require(d.again(c.id))
        #expect(e.wish == d.job(c.id)?.wish && e.added?.last == "two seats" && e.follows == nil && e.answers == nil && e.spoken == nil && d.before(e.id).isEmpty, "from the beginning")
        await eventually("done again") { d.job(e.id)?.state == .done }
        // The app is closed in the middle of one.
        let s = d.add("slow", from: "You", byUser: true).id, x = d.add("theirs", from: "Codex", byUser: false).id
        await eventually("begun") { w.go[s] != nil }
        let next = desk(Work(), file: f)
        #expect(next.lastCut == s && next.job(x)?.cut == nil && next.job(s)?.state == .stopped)
        next.stopAll()
        d.stop(s)
        await eventually("over") { w.go.isEmpty }
        #expect(d.job(s)?.cut == nil && d.lastCut == nil, "what they have stopped themselves doesn't offer to go on")
        for t in ["go on", "Continue please", "ok, keep going", "finish it", "Go on with that.", "resume from where you stopped"] { #expect(Words.isGoOn(t), "\(t)") }
        for t in ["go on youtube", "continue the video", "finish my essay", "go", "resume the music", "go on to the next page"] { #expect(!Words.isGoOn(t), "\(t)") }
    }
    /// Quitting the app isn't the Stop button: what was at work can go on next time, and what is kept for later is still there.
    @Test func quittingTheAppLosesNothing() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("us-\(UUID()).json"), w = Work(), d = desk(w, file: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let s = d.add("slow", from: "You", byUser: true).id, l = d.add("tidy up", from: "You", byUser: true, later: true).id
        await eventually("begun") { w.go[s] != nil }
        d.shutDown()
        #expect(d.active.isEmpty && d.job(s)?.state == .stopped)
        await eventually("over") { w.go.isEmpty }
        let next = desk(Work(), file: f)
        #expect(next.lastCut == s && next.job(l)?.state.over == false, "\(next.jobs.map(\.state))")
        next.stopAll()
    }
    @Test func aQuestionHoldsUpNobodyElse() async {
        let w = Work(), d = desk(w), q = d.add("ask", from: "You", byUser: true), r = d.add("ask", from: "You", byUser: true), x = (0..<3).map { d.add("x\($0)", from: "You", byUser: true).id }
        await eventually("both ask") { d.questions.count == 2 }
        #expect(x.allSatisfy { d.job($0)?.state == .working } && d.job(q.id)?.state == .asking && d.question?.text == "OK?")
        d.answer(d.questions[0].id, true)
        await eventually("the yes arrives") { d.job(q.id)?.state == .done }
        d.stop(r.id)
        await eventually("a stopped task's question goes away") { d.questions.isEmpty }
        #expect(d.job(r.id)?.state == .stopped)
        d.stopAll()
    }
    /// Nothing may be clicked while nothing shows it, so an answered task has to count as working from the first moment.
    @Test func anAnsweredTaskShowsAsWorkingAtOnce() async {
        let d = Desk(file: nil, away: { 0 }, locked: { false }) { _, ask in
            _ = try? await ask(.approve, "Send it?", "presses “Send”")
            try? await Task.sleep(for: .seconds(1)) // still busy with what was allowed
            return .init(state: .done, answer: "")
        }
        let j = d.add("a", from: "You", byUser: true)
        await eventually("the question") { d.question != nil }
        var shown: [Job.State?] = []
        d.changed = { shown.append(d.job(j.id)?.state) }
        d.answer(d.question!.id, true)
        #expect(shown == [.working])
    }
    @Test func tasksAreRememberedAfterARestart() async {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID()).json"), w = Work(), d = desk(w, file: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let a = d.add("a", from: "You", byUser: true), b = d.add("b", from: "Claude", byUser: false, owner: "s", place: .studio)
        await eventually("started") { w.go.count == 1 && d.isTurn(b.id) }
        w.end(a.id)
        await eventually("done") { d.job(a.id)?.state == .done }
        let again = desk(Work(), file: f)
        #expect(again.job(a.id)?.answer == "did a" && again.job(b.id)?.state == .stopped && again.job(b.id)?.place == .studio && !again.isTurn(b.id))
        #expect(again.add("c", from: "You", byUser: true).id > b.id)
        d.stopAll(); again.stopAll()
    }
    @Test func theScreenGoesToOneAtATime() async {
        let d = desk(Work()), a = d.askForScreen(who: "Claude", reason: "demo", minutes: 2), b = d.askForScreen(who: "Codex", reason: "other", minutes: 99)
        #expect(b.minutes == 30 && d.turn == nil && d.question?.id == a.id)
        d.answer(a.id, true)
        #expect(d.turn?.id == a.id && d.question == nil, "nobody else may ask for it meanwhile")
        d.end(a.id, "done")
        #expect(d.turn == nil && d.question?.id == b.id)
        d.answer(b.id, false)
        #expect(d.turns.last?.state == .ended && d.turns.last?.note == "the user said no")
        let c = d.askForScreen(who: "Claude", reason: "again", minutes: 1)
        d.answer(c.id, true)
        d.stopAll()
        #expect(d.turn == nil && d.turns.last?.note == "the user stopped it")
    }
    @Test func theScreenWhileTheUserIsAway() async {
        var away = 100.0, locked = false
        let d = desk(Work(), away: { away }, locked: { locked }), a = d.askForScreen(who: "Claude", reason: "demo", minutes: 2)
        d.tick()
        #expect(d.turn == nil)
        (away, locked) = (400, true)
        d.tick()
        #expect(d.turn == nil, "never on a locked Mac")
        locked = false
        // Somebody who watches a video touches nothing.
        var (isPlaying, may) = (true, true)
        d.isPlaying = { isPlaying }
        d.mayWhileAway = { may }
        d.tick()
        #expect(d.turn == nil && d.question?.id == a.id)
        (isPlaying, may) = (false, false)
        d.tick()
        #expect(d.turn == nil && d.question?.id == a.id, "they want to be asked")
        may = true
        d.tick()
        #expect(d.turn?.id == a.id && d.question == nil)
        isPlaying = true
        d.tick()
        #expect(d.turn?.id == a.id, "maybe it plays because of the work itself")
        away = 0.1
        d.tick()
        #expect(d.turn == nil && d.turns.last?.note == "the user is back")
    }
    @Test func theTurnEndsWhenTheyDontWantThatAnyMore() {
        var may = true
        let d = desk(Work(), away: { 400 }, locked: { false })
        d.mayWhileAway = { may }
        _ = d.askForScreen(who: "Claude", reason: "demo", minutes: 2)
        d.tick()
        #expect(d.turn?.whileAway == true)
        may = false
        d.tick()
        #expect(d.turn == nil && d.turns.last?.note == "the user wants to be asked first")
    }
    @Test func whatCountsAsPlaying() {
        let now = Date()
        func isOn(_ who: String, _ type: String, _ name: String = "x", since: Double = 60, level: Int = 255) -> Bool { Playing.isOn([["Process Name": who, "AssertType": type, "AssertName": name, "AssertLevel": level, "AssertStartWhen": now.addingTimeInterval(-since)]], now: now) }
        #expect(isOn("Safari", "PreventUserIdleDisplaySleep") && isOn("zoom.us", "NoDisplaySleepAssertion") && isOn("coreaudiod", "PreventUserIdleSystemSleep", "com.apple.audio.BuiltInSpeakerDevice.context.preventuseridlesleep"))
        #expect(!isOn("caffeinate", "PreventUserIdleDisplaySleep") && !isOn("stayawake", "PreventUserIdleDisplaySleep") && !isOn("KeepingYouAwake", "PreventUserIdleDisplaySleep"), "they keep the Mac awake for nobody")
        #expect(!isOn("mds_stores", "BackgroundTask") && !isOn("backupd", "PreventUserIdleSystemSleep") && !isOn("Safari", "PreventUserIdleDisplaySleep", since: 90_000) && !isOn("Safari", "PreventUserIdleDisplaySleep", level: 0) && !Playing.isOn([]))
    }
    @Test func anAgentCanNotPassForTheUser() {
        for n in ["You", "understudy", "Under\u{200B}study ", "", "\n\n", "macOS", "You, by voice", "Apple Support", "Т3 Соdе Уоu"] { #expect(Commands.name(n) == "An agent", "\(n)") }
        #expect(Commands.name("Claude\nneeds nothing") == "Claudeneeds nothing" && Commands.name("Codex") == "Codex")
    }
    /// Asked from a terminal, macOS would ask for the terminal.
    @Test func macOSAsksForTheAppItself() {
        #expect(Access.step(isAllowed: false, openedByMacOS: true) == .ask)
        #expect(Access.step(isAllowed: true, openedByMacOS: true) == .nothing)
        #expect(Access.step(isAllowed: true, openedByMacOS: false) == .reopen, "that answer is about the terminal")
    }
    /// One order for the pill and Talk Back. What can take long comes last.
    @Test func theOrderOfQuestions() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        var open: Set<String> = [], shown: [Question.Kind] = []
        d.isSigningIn = { open.contains($0) }
        let all = [Question.Kind.help, .signIn, .loginOnce, .approve].map { k in Task { try await d.ask(k, who: "Codex", "x", "a.example", owner: "s") } }
        while d.questions.count < 4 { try await Task.sleep(for: .milliseconds(5)) }
        _ = d.askForScreen(who: "Codex", reason: "demo", minutes: 1)
        open = ["a.example"]
        #expect([.approve, .loginOnce].contains(d.question?.kind))
        for q in d.questions where [.approve, .loginOnce].contains(q.kind) { d.answer(q.id, true) }
        #expect(d.question?.kind == .screen, "somebody who signs in may take long")
        open = []
        while let q = d.question { shown.append(q.kind); if q.kind == .signIn { open = ["a.example"] }; if shown.count > 5 { break }; q.kind == .screen ? d.end(q.id, "") : d.answer(q.id, false) }
        #expect(shown == [.signIn, .screen, .help])
        for t in all { _ = try await t.value }
    }
    /// A question of an agent that was stopped would give the login to the next one.
    @Test func aStoppedAgentsQuestionsGo() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, page = Fake([1: Control(role: "button", name: "Send"), 2: Control(role: "button", name: "Next")])
        let c = Commands(desk: d, allowed: { true }, login: { who, ask in { site, why, _ in try await ask(.login, why, site) } }) { _ in { _ in page } }
        for end in 0..<3 {
            let t = Task { try await c.run("open", ["address": "https://a.example", "account": true, "why": "x", "session": "s"], "Codex")["text"] as? String }
            await eventually("asked") { d.question?.kind == .login }
            if end == 0 { c.stop(session: "s") } else if end == 1 { c.stopAll() } else { _ = try await c.run("close", ["session": "s", "gone": true], "Codex") }
            await eventually("gone") { d.questions.isEmpty }
            _ = await t.result
        }
        // An answer nobody came back for holds up nothing.
        _ = try await c.run("open", ["address": "https://a.example", "session": "s"], "Codex")
        #expect(try await c.run("ask_user", ["question": "Send it?", "id": 1, "session": "s", "wait": 0], "Codex")["waiting"] as? Bool == true)
        await eventually("asked") { d.question?.kind == .approve }
        await #expect(throws: Failure.self) { try await c.run("act", ["actions": [["do": "click", "id": 1]], "session": "s"], "Codex") }
        d.answer(d.question!.id, true)
        // The answer takes a moment to get there, and longer beside other tests.
        var r: [String: Any]?
        for _ in 0..<100 where r == nil { r = try? await c.run("act", ["actions": [["do": "click", "id": 1]], "session": "s"], "Codex"); if r == nil { try await Task.sleep(for: .milliseconds(20)) } }
        #expect(r != nil && r?["failed"] == nil && page.pressed == [1], "the yes was for this step")
        c.stopAll()
    }
    @Test func agentsLeaveRoomForTheUser() async {
        let d = desk(Work()), theirs = (0..<5).map { d.add("t", from: "Codex", byUser: false, owner: "\($0)").id }
        let asking = theirs[..<3].map { i in Task { try? await d.ask(.approve, who: "Codex", "OK?", "", for: i, owner: "s") } }
        await eventually("three ask") { d.questions.count == 3 }
        // Those that wait for the user take no room from the others, of whom two work at a time.
        #expect(theirs.allSatisfy(d.isTurn) && !d.isTurn(d.add("t", from: "Codex", byUser: false, owner: "6").id))
        #expect(d.add("mine", from: "You", byUser: true).state == .working)
        d.stopAll()
        for t in asking { _ = await t.value }
        #expect(d.questions.isEmpty)
    }
    @Test func anAgentThatDoesNothingLosesItsTurn() async {
        let d = desk(Work())
        var lost: [String] = [], atWork: Set<String> = ["b"]
        (d.patience, d.isAtWork) = ((0.3, 1.2), { atWork.contains($0) })
        d.lost = { o, byUser, _ in lost.append("\(o) \(byUser)") }
        let a = d.add("a", from: "Codex", byUser: false, owner: "a").id, b = d.add("b", from: "Codex", byUser: false, owner: "b").id
        try? await Task.sleep(for: .milliseconds(600))
        #expect(d.isTurn(a) && lost.isEmpty, "nobody waits for it")
        let c = d.add("c", from: "Codex", byUser: false, owner: "c").id
        await eventually("the next one's turn") { d.isTurn(c) }
        #expect(d.job(a)?.answer.contains("did nothing") == true && lost == ["a false"] && d.isTurn(b), "one in the middle of a step keeps it")
        d.pause(c)
        atWork = []
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(d.job(c)?.state == .paused && d.job(b)?.state == .stopped, "one that the user has paused can't help it")
        d.stop(c)
        #expect(lost == ["a false", "b false", "c true"])
    }
    @Test func theScreenIsForOneAgentAtATime() {
        let d = desk(Work()), a = d.add("a", from: "Codex", byUser: false, owner: "a", place: .screen).id, b = d.add("b", from: "Codex", byUser: false, owner: "b", place: .screen).id, c = d.add("c", from: "Codex", byUser: false, owner: "c", place: .web).id
        #expect(d.isTurn(a) && !d.isTurn(b) && d.isTurn(c) && d.job(b)?.why.contains("screen") == true)
        #expect(d.lines.last?.status == "Codex, for your screen and cursor: waiting: another agent is waiting for the screen or using it")
        d.finish(a, .done, "")
        #expect(d.isTurn(b))
        d.stopAll()
    }
    /// From the first word to the end, the way the command and the tools use it.
    @Test func anAgentsWorkFromTheLineToTheEnd() async throws {
        let w = Work(), d = desk(w), page = Fake([1: Control(role: "button", name: "Next")])
        var closed = 0
        page.told = { if $0 == "close" { closed += 1 } }
        let c = Commands(desk: d, allowed: { true }) { _ in { _ in page } }
        func run(_ command: String, _ s: String, _ a: [String: Any] = [:]) async throws -> [String: Any] { try await c.run(command, a.merging(["session": s, "wait": a["wait"] ?? 0]) { $1 }, "Codex") }
        let click: [String: Any] = ["actions": [["do": "click", "id": 1]]]

        let a = try await run("queue", "a", ["goal": "Try the shop", "where": "web"]), id = a["id"] as! Int
        #expect(a["turn"] as? Bool == true && (a["note"] as? String)?.contains("do it yourself") == true && d.lines.first?.title == "Try the shop" && d.lines.first?.status == "Codex: its turn")
        #expect(try await run("open", "a", ["address": "https://a.example"])["failed"] == nil && d.jobs.count == 1 && d.lines.first?.status == "Codex: working in shop.example")
        #expect(try await run("act", "a", click)["failed"] == nil && page.pressed == [1])

        // One that says nothing about its work is in line all the same, and can say it later.
        #expect(try await run("open", "b", ["address": "https://b.example"])["failed"] == nil && d.lines.last?.title == "Work on b.example")
        let b = try await run("queue", "b", ["goal": "Read the prices", "where": "web"])["id"] as! Int
        #expect(d.jobs.count == 2 && d.lines.last?.title == "Read the prices" && d.isTurn(b))

        let x = try await run("open", "c", ["address": "https://c.example"]), third = x["id"] as! Int
        #expect(x["waiting"] as? Bool == true && (x["text"] as? String)?.contains("isn't your turn") == true && d.job(third)?.state == .waiting)
        await #expect(throws: Failure.self, "somebody else's") { _ = try await run("status", "c", ["id": id]) }
        let said = try await run("wait", "elsewhere", ["id": third])
        #expect(Set(said.keys) == ["id", "state", "turn"] && said["turn"] as? Bool == false, "only whether it may")
        let mine = d.add("private", from: "You", byUser: true).id
        await #expect(throws: Failure.self) { _ = try await run("wait", "c", ["id": mine]) }
        await eventually("begun") { w.go[mine] != nil }
        w.end(mine)
        await eventually("and over") { d.job(mine)?.state == .done }

        // A pause by the user holds the next step.
        d.pause(id)
        let held = try await run("act", "a", click)
        #expect(held["waiting"] as? Bool == true && (held["text"] as? String)?.contains("paused") == true && page.pressed == [1])
        #expect(d.isTurn(third), "its place is free meanwhile")
        d.finish(third, .done, "")
        d.resume(id)
        #expect(try await run("act", "a", click)["failed"] == nil && page.pressed == [1, 1])

        async let turn = run("wait", "elsewhere", ["id": try await run("queue", "c", ["goal": "Third", "where": "web"])["id"]!, "wait": 5])
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await run("finish", "a", ["result": "Works."])["state"] as? String == "done" && d.job(id)?.answer == "Works.")
        #expect(try await turn["turn"] as? Bool == true)
        await eventually("its windows are closed") { closed > 0 }

        // Stopped by the user: told once, nothing pressed, and gone from the pill.
        d.stop(b)
        await #expect(throws: Failure.self) { _ = try await run("act", "b", click) }
        #expect(page.pressed == [1, 1] && !c.busy.contains { $0.session == "b" })
        #expect(w.go[id] == nil && d.jobs.filter { !$0.byUser }.allSatisfy { $0.dollars == 0 })
        _ = try await run("close", "c", ["gone": true])
        #expect(d.active.isEmpty && d.waiting.isEmpty)
        c.stopAll(); d.stopAll()
    }
    /// The commands of agents "a", "b", …, whose window is always this page.
    private func agents(_ d: Desk, _ page: Fake) -> (Commands, (String, String, [String: Any]) async throws -> [String: Any]) {
        let c = Commands(desk: d, allowed: { true }) { _ in { _ in page } }
        return (c, { command, who, a in try await c.run(command, a.merging(["session": who, "wait": a["wait"] ?? 0]) { $1 }, "Codex") })
    }
    /// It hears of it once, and what it puts in line after that waits for the user.
    @Test func theUsersStopCanNotBePassedBy() async throws {
        let d = desk(Work()), (c, run) = agents(d, Fake([1: Control(role: "button", name: "Next")]))
        let page = ["address": "https://a.example"]
        // Stopped while it was still waiting in line.
        for w in ["x", "y"] { _ = try await run("queue", w, ["goal": "g", "where": "web"]) }
        let a = try await run("queue", "a", ["goal": "Try it", "where": "web"])["id"] as! Int
        #expect(!d.isTurn(a))
        d.stop(a)
        #expect(try await run("wait", "elsewhere", ["id": a])["stopped_by_user"] as? Bool == true)
        for w in ["x", "y"] { _ = try await run("finish", w, [:]) }
        await #expect(throws: Failure.self, "told") { _ = try await run("open", "a", page) }
        let again = try await run("open", "a", page), id = again["id"] as! Int
        #expect(again["waiting"] as? Bool == true && (again["text"] as? String)?.contains("let this one begin") == true && d.job(id)?.state == .paused && !d.isTurn(id))
        #expect(try await run("queue", "a", ["goal": "Try it", "where": "web"])["turn"] as? Bool == false && d.job(id)?.goal == "Try it")
        d.resume(id)
        #expect(try await run("open", "a", page)["failed"] == nil && d.isTurn(id), "the user has let it")
        // Between two steps.
        d.stop(id)
        await #expect(throws: Failure.self) { _ = try await run("queue", "a", ["goal": "More", "where": "web"]) }
        let more = try await run("queue", "a", ["goal": "More", "where": "web"])
        #expect(more["state"] as? String == "paused" && more["turn"] as? Bool == false)
        // Neither does a second and a third one get past it.
        for n in ["Second", "Third"] { #expect(try await run("queue", "a", ["goal": n, "where": "web"])["state"] as? String == "paused") }
        #expect(!d.jobs.contains { $0.owner == "a" && d.isTurn($0.id) })
        d.stop(d.waiting.filter { ["Second", "Third"].contains($0.goal) }.map(\.id))
        // Ending what was stopped says so, and is heard with that.
        d.stop(more["id"] as! Int)
        #expect(try await run("finish", "a", ["result": "Done"])["stopped_by_user"] as? Bool == true)
        #expect(try await run("queue", "a", ["goal": "Again", "where": "web"])["state"] as? String == "paused")
        // One that has gone starts anew.
        _ = try await run("close", "a", ["gone": true])
        #expect(try await run("queue", "a", ["goal": "New", "where": "web"])["turn"] as? Bool == true)
        d.stopAll(); c.stopAll()
    }
    /// Only what the user has stopped stops.
    @Test func stoppingWhatWaitsLeavesTheRest() async throws {
        let d = desk(Work()), (c, run) = agents(d, Fake([1: Control(role: "button", name: "Next")]))
        _ = try await run("queue", "a", ["goal": "One", "where": "web"])
        let two = try await run("queue", "a", ["goal": "Two", "where": "web"])["id"] as! Int
        _ = try await run("open", "a", ["address": "https://a.example"])
        d.stop(two)
        #expect(try await run("act", "a", ["actions": [["do": "click", "id": 1]]])["failed"] == nil)
        #expect(try await run("status", "a", ["id": two])["stopped_by_user"] as? Bool == true)
        #expect(try await run("queue", "a", ["goal": "Two again", "where": "web"])["state"] as? String == "paused")
        #expect(try await run("finish", "a", ["result": "Done"])["state"] as? String == "done")
        d.stopAll(); c.stopAll()
    }
    /// While an agent waits for the user, it can be paused, and end its work without taking the call back.
    @Test func aCallOutlivesTheWork() async throws {
        let d = desk(Work()), (c, run) = agents(d, Fake([:]))
        let id = try await run("queue", "a", ["goal": "a", "where": "web"])["id"] as! Int
        #expect(try await run("need", "a", ["text": "Sign in"])["state"] as? String == "waiting")
        await eventually("it asks") { d.job(id)?.state == .asking }
        d.pause(id)
        #expect((try await run("open", "a", ["address": "https://a.example"])["text"] as? String)?.contains("paused") == true)
        d.resume(id)
        #expect(try await run("finish", "a", [:])["state"] as? String == "done")
        #expect(d.questions.count == 1 && d.question?.job == nil)
        d.answer(d.questions[0].id, true)
        #expect(try await run("need", "a", ["text": "Sign in", "wait": 5])["state"] as? String == "yes")
        d.stopAll(); c.stopAll()
    }
    @Test func waitingForTheUserHoldsUpNoOtherAgent() async throws {
        let d = desk(Work()), (c, run) = agents(d, Fake([:]))
        c.patience = 0.4
        for w in ["cli-1", "b"] { _ = try await run("queue", w, ["goal": w, "where": "web"]); #expect(try await run("need", w, ["text": "Sign in, \(w)"])["state"] as? String == "waiting") }
        await eventually("both ask") { d.questions.count == 2 && d.jobs.allSatisfy { $0.state == .asking } }
        let third = try await run("queue", "c", ["goal": "c", "where": "web"])["id"] as! Int
        #expect(d.isTurn(third))
        await eventually("a command that no longer asks was ended") { d.questions.count == 1 && d.job(1)?.state == .working }
        #expect(d.questions.first?.owner == "b", "tools may come back for the answer later")
        // However many they are.
        for w in ["cli-1", "c"] { _ = try await run("finish", w, [:]) }
        for w in ["e", "f", "g"] { let id = try await run("queue", w, ["goal": w, "where": "web"])["id"] as! Int; #expect(d.isTurn(id), "\(w)"); _ = try await run("need", w, ["text": "Sign in, \(w)"]); await eventually("\(w) asks") { d.job(id)?.state == .asking } }
        #expect(d.isTurn(try await run("queue", "h", ["goal": "h", "where": "web"])["id"] as! Int))
        d.answer(d.questions[0].id, true)
        #expect(try await run("need", "b", ["text": "Sign in, b", "wait": 5])["state"] as? String == "yes")
        d.stopAll(); c.stopAll()
    }
    /// The turn at the screen goes with the work it was asked for.
    @Test func theScreenBelongsToTheWork() async throws {
        let d = desk(Work()), (c, run) = agents(d, Fake([:]))
        func screen(_ w: String) async throws -> Int { try await run("screen", w, ["reason": "demo"])["id"] as! Int }
        let a = try await run("queue", "a", ["goal": "a", "where": "screen"])["id"] as! Int, first = try await screen("a")
        #expect(d.job(a)?.state == .asking && d.question?.id == first)
        d.answer(first, true)
        #expect(d.turn?.id == first && d.job(a)?.state == .working)
        let b = try await run("screen", "b", ["reason": "mine"])
        #expect(b["waiting"] as? Bool == true && d.turns.count == 1, "not its turn yet")
        d.stop(a)
        #expect(d.turn == nil && d.turn(first)?.state == .ended, "Stop takes the screen back")
        let second = try await screen("b"), work = try #require(d.turn(second)?.job)
        d.answer(second, true)
        #expect(d.turn?.id == second && d.isTurn(work))
        _ = try await run("release_screen", "b", ["id": second])
        #expect(d.job(work)?.state == .done, "it said nothing about its work but this")
        // A command that asked for it and was ended.
        c.patience = 0.4
        let lost = try await screen("cli-9")
        await eventually("nobody waits for it") { d.turn(lost)?.state == .ended }
        let c3 = try await run("queue", "c", ["goal": "c", "where": "screen"])["id"] as! Int, third = try await screen("c")
        d.answer(third, true)
        _ = try await run("finish", "c", ["id": c3])
        #expect(d.turn == nil && d.job(c3)?.state == .done)
        d.stopAll(); c.stopAll()
    }
    @Test func endingLateStillClosesTheWindow() async throws {
        let d = desk(Work()), page = Fake([:]), (c, run) = agents(d, page)
        var closed = 0
        page.told = { if $0 == "close" { closed += 1 } }
        let id = try await run("queue", "a", ["goal": "a", "where": "web"])["id"] as! Int
        _ = try await run("open", "a", ["address": "https://a.example"])
        d.finish(id, .stopped, "Its turn ended.") // what doing nothing brings, but for an app, which then stays open
        #expect(closed == 0)
        #expect(try await run("finish", "a", ["id": id])["state"] as? String == "stopped")
        await eventually("closed") { closed > 0 }
        // The same when it has looked at it once more since, which put that in line by itself.
        let late = try await run("queue", "h", ["goal": "h", "where": "web"])["id"] as! Int
        d.stop(id)
        _ = try await run("open", "h", ["address": "https://a.example"])
        d.finish(late, .stopped, "Its turn ended.")
        _ = try await run("look", "h", [:])
        #expect(d.work(of: "h")?.isUnnamed == true)
        closed = 0
        _ = try await run("finish", "h", ["id": late])
        await eventually("closed too") { closed > 0 }
        #expect(d.work(of: "h") == nil)
        // No room for its window: no turn is spent on that.
        for w in ["b", "c", "e", "f"] { _ = try await run("open", w, ["address": "https://a.example"]); d.finish(d.jobs.last!.id, .stopped, "Its turn ended.") }
        let n = d.jobs.count
        await #expect(throws: Failure.self) { _ = try await run("open", "g", ["address": "https://a.example"]) }
        #expect(d.jobs.count == n && d.active.isEmpty)
        d.stopAll(); c.stopAll()
    }
    @Test func aLongTasksAnswerStays() async {
        let w = Work(), f = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID()).json"), d = desk(w, file: f), long = d.add("long", from: "You", byUser: true).id
        defer { try? FileManager.default.removeItem(at: f) }
        await eventually("begun") { w.go[long] != nil }
        for _ in 0..<201 { d.stop(d.add("x", from: "You", byUser: true, after: long).id) }
        w.end(long)
        await eventually("ended") { d.job(long)?.state.over ?? true }
        #expect(d.job(long)?.answer == "did long")
    }
    @Test func agentsSeeOnlyTheirSide() async throws {
        let w = Work(), d = desk(w), mine = d.add("private", from: "You", byUser: true)
        var on = true
        let c = Commands(desk: d, allowed: { on }) { _ in { _ in throw Failure("no") } }
        await #expect(throws: Failure.self) { try await c.run("status", ["id": mine.id], "Claude") }
        await #expect(throws: Failure.self) { try await c.run("stop", ["id": mine.id], "Claude") }
        #expect((try await c.run("status", [:], "Claude")["tasks"] as? [Any])?.isEmpty == true)
        let r = try await c.run("do", ["goal": "x", "wait": 0, "byUser": true], "Claude")
        #expect(d.job(r["id"] as! Int)?.byUser == false)
        // Each connection sees its own only.
        d.stop(r["id"] as! Int)
        let own = try await c.run("do", ["goal": "y", "wait": 0, "session": "a"], "Claude")["id"]!, turn = try await c.run("screen", ["reason": "demo", "wait": 0, "session": "a"], "Claude")["id"]!
        for (command, id) in [("status", own), ("stop", own), ("screen_status", turn), ("release_screen", turn)] { await #expect(throws: Failure.self, "\(command)") { try await c.run(command, ["id": id, "session": "b"], "Claude") } }
        #expect((try await c.run("status", ["session": "a"], "Claude")["tasks"] as? [Any])?.count == 1)
        _ = try await c.run("close", ["session": "a", "gone": true], "Claude")
        #expect(d.turns.last?.state == .ended && d.question == nil, "nobody is left to use the screen")
        // Those that open nothing keep no place.
        d.stopAll()
        await eventually("room") { d.active.isEmpty }
        for i in 0..<6 { let r = try await c.run("open", ["address": "example.com", "session": "n\(i)", "wait": 0], "Claude"); #expect(r["failed"] as? Bool == true && (r["text"] as? String)?.contains("no") == true) }
        #expect(c.busy.isEmpty && !d.jobs.contains { $0.isUnnamed && !$0.state.over })
        await #expect(throws: Failure.self) { try await c.run("answer", ["id": 1], "Claude") }
        await #expect(throws: Failure.self, "only the user has macOS ask") { try await c.run("permission", [:], "Claude") }
        #expect(try await c.run("ping", [:], "Claude")["accessibility"] is Bool)
        on = false
        await #expect(throws: Failure.self) { try await c.run("do", ["goal": "x"], "Claude") }
        d.stopAll()
    }
}

/// What agents get the user's attention for.
@MainActor @Suite struct CallTests {
    @Test func anAgentCallsTheUser() async throws {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        let c = Commands(desk: d, allowed: { true }) { _ in { _ in throw Failure("no") } }
        func need(_ a: [String: Any], _ session: String = "a") async throws -> String? { try await c.run("need", a.merging(["session": session, "wait": a["wait"] ?? 5]) { $1 }, "Codex")["state"] as? String }
        func shown(_ k: Question.Kind) async throws -> Question { for _ in 0..<200 where d.question?.kind != k { try await Task.sleep(for: .milliseconds(10)) }; return try #require(d.question) }

        #expect(try await need(["text": "Sign in to the console", "link": "https://console.example.com/in", "wait": 0.1]) == "waiting")
        let q = try await shown(.help)
        #expect(q.who == "Codex" && q.text == "Sign in to the console" && q.link?.host() == "console.example.com")
        #expect(try await need(["text": "Sign in to the console", "wait": 0.1]) == "waiting" && d.questions.count == 1, "calling again goes on waiting")

        // It may stay for long, so it holds up nothing.
        async let risky = need(["text": "Deploy the site", "kind": "allow"], "b")
        let r = try await shown(.approve)
        #expect(r.text == "Deploy the site" && r.detail.contains("can’t check"))
        d.answer(r.id, false)
        #expect(try await risky == "no")
        await #expect(throws: Failure.self, "not again at once") { _ = try await need(["text": "Deploy the site", "kind": "allow"], "b") }

        d.answer(try await shown(.help).id, true)
        #expect(try await need(["text": "Sign in to the console"]) == "yes")
        for wrong in ["http://example.com", "https://me@example.com", "file:///etc", "x"] { await #expect(throws: Failure.self, "\(wrong)") { _ = try await need(["text": "x", "link": wrong], "c") } }

        // Gone with the agent, and with Stop.
        #expect(try await need(["text": "x", "wait": 0.1], "d") == "waiting")
        _ = try? await c.run("close", ["session": "d", "gone": true], "Codex")
        for _ in 0..<200 where d.question != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(d.question == nil)
        #expect(try await need(["text": "x", "wait": 0.1], "e") == "waiting")
        c.stopAll()
        for _ in 0..<200 where d.question != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(d.question == nil)
    }
}

/// The line, pausing, and what the user says in between.
@MainActor @Suite struct LineTests {
    /// Runs until told to end, and passes its gate the way the real one does before each click.
    @MainActor final class Work {
        var end: [Int: Job.State] = [:], steps: [Int: Int] = [:], heard: [Int: [String]] = [:], asks: Set<Int> = []
        weak var desk: Desk?
        func run(_ j: Job, _ ask: Desk.Asking) async -> Desk.Finish {
            while end[j.id] == nil {
                do { try await desk?.gate(j.id) } catch { return .init(state: .stopped, answer: "") }
                heard[j.id, default: []] += desk?.readNews(j.id) ?? []
                steps[j.id, default: 0] += 1
                try? await Task.sleep(for: .milliseconds(10))
            }
            return .init(state: end[j.id]!, answer: "did \(j.wish)")
        }
    }
    private func desk() -> (Desk, Work) {
        let w = Work(), d = Desk(file: nil) { j, ask in await w.run(j, ask) }
        w.desk = d
        return (d, w)
    }
    private func eventually(_ what: Comment, _ n: Int = 300, _ f: () -> Bool) async { for _ in 0..<n where !f() { try? await Task.sleep(for: .milliseconds(10)) }; #expect(f(), what) }

    /// What they ask for begins at once, however much is going on. Only so many can be open, and there the newest comes first.
    @Test func atOnceAndTheRestInLine() async {
        let (d, w) = desk(), a = (1...6).map { d.add("t\($0)", from: "You", byUser: true).id }, theirs = d.add("x", from: "Codex", byUser: false).id
        #expect(d.active.map(\.id) == a && d.waiting.map(\.id) == [theirs])
        let b = (7...9).map { d.add("t\($0)", from: "You", byUser: true).id }
        #expect(d.waiting.map(\.id) == [b[2], b[1], b[0], theirs] && d.job(b[2])?.why == "6 tasks are open already")
        #expect(d.move(b[0], to: .min) == 1 && d.waiting.map(\.id) == [b[0], b[2], b[1], theirs] && d.move(a[0], to: 1) == nil)
        #expect(d.lines.map(\.id) == a + [b[0], b[2], b[1], theirs] && !d.lines[6].canGoUp && !d.lines[9].canGoDown && d.lines[6].isInLine && !d.lines[0].isInLine)
        w.end[a[1]] = .done
        await eventually("the next one begins") { d.job(b[0])?.state == .working }
        #expect(d.waiting.map(\.id) == [b[2], b[1], theirs])
        d.stop(b[2])
        #expect(d.job(b[2])?.answer == "Stopped." && d.waiting.count == 2)
        d.stopAll()
        await eventually("all gone") { d.active.isEmpty && d.lines.isEmpty }
        #expect(w.steps[theirs] == nil && w.steps[b[1]] == nil, "stopping everything starts nothing")
    }

    // MARK: Who has an app

    /// Works in one app in front of the user, one step after the other, as the real one does.
    private func screenDesk(file: URL? = nil, step: Int = 20, inApp: Bool = false) -> (Desk, Work) {
        let w = Work(), d = Desk(file: file) { j, ask in
            guard let d = w.desk else { return .init(state: .failed, answer: "") }
            do {
                try await d.take("app Drawing", for: j.id)
                while w.end[j.id] == nil {
                    try await d.gate(j.id)
                    if w.asks.remove(j.id) != nil { _ = try await ask(.approve, "Send it?", "") ; continue }
                    d.step(j.id, true, inApp: inApp)
                    #expect(!inApp || d.holder("app Drawing") == j.id)
                    try await Task.sleep(for: .milliseconds(step))
                    d.step(j.id, false)
                    w.steps[j.id, default: 0] += 1
                }
            } catch { return .init(state: .stopped, answer: "") }
            return .init(state: w.end[j.id]!, answer: "did \(j.wish)")
        }
        w.desk = d
        d.isFront = { _ in true }
        return (d, w)
    }
    /// A new one is on at once. The one before steps aside between two steps and goes on by itself.
    @Test func theNewestIsInFrontAndTheOthersGoOn() async {
        let (d, w) = screenDesk(), a = d.add("a", from: "You", byUser: true).id
        await eventually("works") { w.steps[a, default: 0] > 1 }
        var back = 0
        d.cameBack[a] = { back += 1 }
        let b = d.add("b", from: "You", byUser: true).id
        await eventually("the new one has the screen") { d.holder("app Drawing") == b && w.steps[b, default: 0] > 1 }
        #expect(d.isAside(a) && d.job(a)?.state == .waiting && d.job(a)?.why == "it goes on after “b”" && d.lines.first?.status == "waiting: it goes on after “b”" && back == 0)
        let n = w.steps[a]
        let c = d.add("c", from: "You", byUser: true).id
        await eventually("and the next") { d.holder("app Drawing") == c }
        #expect(d.isAside(a) && d.isAside(b) && w.steps[a] == n)
        w.end[c] = .done
        await eventually("the newer one first") { d.holder("app Drawing") == b && !d.isAside(b) }
        #expect(d.isAside(a) && w.steps[a] == n)
        w.end[b] = .done
        await eventually("and then the first") { d.holder("app Drawing") == a && w.steps[a]! > n! }
        #expect(back == 1 && d.job(a)?.state == .working && d.job(a)?.why == "" && !d.isAside(a))
        w.end[a] = .done
        await eventually("over") { d.job(a)?.state == .done }
        #expect(!d.isUserWatching)
    }
    /// One that they have paused is nothing that an agent waits for.
    @Test func aPausedOneHoldsNobodyUp() async {
        let (d, w) = screenDesk(), a = d.add("a", from: "You", byUser: true).id
        await eventually("works") { w.steps[a, default: 0] > 1 }
        let b = d.add("b", from: "You", byUser: true).id
        await eventually("aside") { d.isAside(a) && w.steps[b, default: 0] > 1 }
        d.giveScreen(minutes: 60)
        let t = d.askForScreen(who: "Codex", reason: "x", minutes: 1)
        w.end[b] = .done
        d.pause(a)
        await eventually("the agent's turn") { d.turn(t.id)?.state == .granted && !d.isUserWatching }
        d.stopAll()
    }
    /// Two things in one breath: the first one stays in front until it is done, unless they ask for something new.
    @Test func saidInOneBreath() async {
        let (d, w) = screenDesk(), a = d.add("a", from: "You", byUser: true).id, b = d.add("b", from: "You", byUser: true, with: a).id, c = d.add("c", from: "You", byUser: true, with: b).id
        await eventually("in their order") { w.steps[a, default: 0] > 1 && d.job(b)?.state == .waiting && d.job(c)?.state == .waiting }
        #expect(d.job(b)?.why == "it comes after “a”" && w.steps[b] == nil && w.steps[c] == nil)
        let e = d.add("e", from: "You", byUser: true).id
        await eventually("the new one") { d.holder("app Drawing") == e }
        w.end[e] = .done
        await eventually("back to the first") { d.holder("app Drawing") == a }
        w.end[a] = .done
        await eventually("then the second") { d.holder("app Drawing") == b && w.steps[b, default: 0] > 1 }
        #expect(w.steps[c] == nil)
        d.stopAll()
    }
    /// A step in an app has the user's own mouse, so it is finished first. A page that loads for long is not waited for.
    @Test func aStepIsFinishedFirst() async {
        for inApp in [true, false] {
            let (d, w) = screenDesk(step: 2500, inApp: inApp), a = d.add("a", from: "You", byUser: true).id
            await eventually("works") { d.holder("app Drawing") == a }
            try? await Task.sleep(for: .milliseconds(100))
            let began = Date(), b = d.add("b", from: "You", byUser: true).id
            await eventually("has it", 400) { d.holder("app Drawing") == b }
            let took = -began.timeIntervalSinceNow
            // On a busy Mac the clock here starts later than the step.
            #expect(inApp ? took > 1.6 && w.steps[a] == 1 : took > 1.3 && took < 2.1 && w.steps[a] == nil, "\(inApp) \(took)")
            d.stopAll()
        }
    }
    /// One that waits for an answer, or that they have paused, is in nobody's way. With the answer it is the one they want now.
    @Test func whatWaitsForThemHoldsUpNothing() async {
        let (d, w) = screenDesk(), a = d.add("a", from: "You", byUser: true).id
        await eventually("works") { w.steps[a, default: 0] > 1 }
        w.asks.insert(a)
        await eventually("asks") { d.question != nil }
        let b = d.add("b", from: "You", byUser: true).id
        await eventually("works meanwhile") { w.steps[b, default: 0] > 1 }
        #expect(d.job(a)?.state == .asking && d.question != nil)
        d.answer(d.question!.id, true)
        await eventually("goes on") { d.holder("app Drawing") == a && d.isAside(b) }
        d.pause(a)
        await eventually("gives it back") { d.holder("app Drawing") == b && d.job(b)?.state == .working }
        #expect(d.job(a)?.state == .paused)
        d.resume(a)
        await eventually("they want this one now") { d.holder("app Drawing") == a }
        d.stop(a)
        await eventually("and the other to its end") { d.holder("app Drawing") == b }
        d.stopAll()
    }

    // MARK: Later

    @Test func laterComesAfterEverythingElse() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        let (d, w) = screenDesk(file: f), a = d.add("a", from: "You", byUser: true).id, l = d.add("l", from: "You", byUser: true, later: true).id, m = d.add("m", from: "You", byUser: true, later: true).id
        #expect(d.job(l)?.state == .waiting && d.job(l)?.why == "it comes after “a”" && !d.isKept(l) && d.waiting.map(\.id) == [l, m])
        let b = d.add("b", from: "You", byUser: true).id
        await eventually("at once") { d.holder("app Drawing") == b }
        w.end[b] = .done
        await eventually("the first goes on") { d.holder("app Drawing") == a }
        #expect(d.job(l)?.started == nil)
        w.end[a] = .done
        await eventually("now it is its turn, and by itself") { d.holder("app Drawing") == l }
        #expect(d.job(m)?.started == nil && d.job(m)?.why == "it comes after “l”")
        w.end[l] = .done
        await eventually("one after the other") { d.holder("app Drawing") == m }
        w.end[m] = .done
        await eventually("all done") { d.job(m)?.state == .done }
        // With nothing else going on it waits until they say go, and holds up nothing meanwhile.
        let k = d.add("k", from: "You", byUser: true, later: true).id, n = d.add("n", from: "You", byUser: true, later: true).id
        #expect(d.isKept(k) && d.isKept(n) && d.job(k)?.started == nil && d.lines.map(\.status) == ["kept for later", "kept for later"])
        let e = d.add("e", from: "You", byUser: true).id
        await eventually("at once") { d.holder("app Drawing") == e }
        w.end[e] = .done
        await eventually("done") { d.job(e)?.state == .done }
        try await Task.sleep(for: .milliseconds(150))
        #expect(d.isKept(k) && d.isKept(n))
        // Still there after a restart, where everything else that wasn't finished is over.
        d.add("x", from: "Codex", byUser: false)
        let again = screenDesk(file: f)
        #expect(again.0.isKept(k) && again.0.isKept(n) && again.0.lines.count == 2)
        // "Do what is on my list."
        #expect(d.beginKept() == [k, n])
        await eventually("the first") { d.holder("app Drawing") == k }
        #expect(d.job(n)?.why == "it comes after “k”")
        w.end[k] = .done
        await eventually("then the other") { d.holder("app Drawing") == n }
        d.stopAll()
        again.1.end[n] = .done
        again.0.resume(n)
        await again.0.wait(n, seconds: 3)
        #expect(again.0.job(n)?.state == .done && again.0.isKept(k), "one alone, by its button")
    }
    @Test func nowTakesALaterBack() async {
        let (d, w) = screenDesk(), a = d.add("a", from: "You", byUser: true).id, l = d.add("l", from: "You", byUser: true, later: true).id
        await eventually("works") { w.steps[a, default: 0] > 1 }
        d.now(l)
        await eventually("at once") { d.holder("app Drawing") == l && d.isAside(a) }
        #expect(d.job(l)?.later == nil)
        d.stopAll()
    }
    @Test func oneAfterTheOther() async {
        let (d, w) = desk(), a = d.add("book it", from: "You", byUser: true).id, b = d.add("tell her", from: "You", byUser: true, after: a).id, c = d.add("and him", from: "You", byUser: true, after: b).id
        #expect(d.job(b)?.state == .waiting && d.job(b)?.why == "it comes after “book it”")
        w.end[a] = .done
        await eventually("it follows") { d.job(b)?.state == .working }
        w.end[b] = .failed
        await eventually("nothing follows a failure") { d.job(c)?.state == .stopped }
        #expect(d.job(c)?.answer == "The task before it didn't work." && w.steps[c] == nil)
    }
    @Test func aPauseHoldsTheNextStep() async {
        let (d, w) = desk(), a = d.add("a", from: "You", byUser: true).id
        await eventually("runs") { w.steps[a, default: 0] > 2 }
        d.pause(a)
        try? await Task.sleep(for: .milliseconds(150))
        let n = w.steps[a]
        #expect(d.job(a)?.state == .paused)
        d.tell(a, "only the blue ones")
        try? await Task.sleep(for: .milliseconds(150))
        #expect(w.steps[a] == n && d.hasNews(a) && d.job(a)?.wish == "a\nLater the user added: only the blue ones")
        // Its place is free meanwhile.
        let more = (0..<3).map { _ in d.add("b", from: "You", byUser: true).id }
        #expect(more.allSatisfy { d.job($0)?.state == .working })
        d.resume(a)
        await eventually("goes on and reads it") { w.heard[a] == ["only the blue ones"] && d.job(a)?.state == .working }
        w.end[a] = .done
        await eventually("over") { d.job(a)?.state == .done }
        #expect(!d.tell(a, "too late"))
        _ = (0..<3).map { _ in d.add("b", from: "You", byUser: true).id }
        let l = d.add("c", from: "You", byUser: true).id, last = d.add("d", from: "You", byUser: true).id
        #expect(d.waiting.map(\.id) == [last, l], "six are open")
        d.pause(last)
        d.stop(more[0])
        await eventually("a paused one is passed over") { d.job(l)?.state == .working && d.job(more[0])?.state == .stopped }
        #expect(d.job(last)?.state == .paused && w.steps[last] == nil)
        // All at once: no place gets free in between for one that is only waiting.
        let some = (0..<4).map { _ in d.add("e", from: "You", byUser: true).id }, unbegun = some.filter { w.steps[$0] == nil && d.job($0)?.started == nil }
        d.pause(d.jobs.filter { !$0.state.over }.map(\.id))
        #expect(!unbegun.isEmpty && unbegun.allSatisfy { d.job($0)?.started == nil && d.job($0)?.state == .paused })
        d.stop(some)
        d.resume(d.jobs.filter { $0.id != last && $0.state == .paused }.map(\.id))
        d.resume(last)
        d.stop(more[1])
        await eventually("until it may") { d.job(last)?.state == .working }
        d.stopAll()
    }
    /// A changed task may not go on with a yes to the old one.
    @Test func newWordsTakeAQuestionBack() async {
        var ended: [String] = []
        let d = Desk(file: nil) { _, ask in
            do { ended.append(try await ask(.approve, "Send it on Monday?", "") ? "yes" : "no") } catch is Withdrawn { ended.append("withdrawn") } catch { ended.append("stopped") }
            return .init(state: .done, answer: "")
        }
        let a = d.add("send it", from: "You", byUser: true).id
        await eventually("asks") { d.question != nil }
        #expect(d.job(a)?.state == .asking)
        d.tell(a, "make it Tuesday")
        await eventually("taken back") { ended == ["withdrawn"] }
        #expect(d.question == nil)
    }
    @Test func oneLoginServesOneTaskAtATime() async {
        var got: [Int] = [], go: Set<Int> = []
        weak var desk: Desk?
        let d = Desk(file: nil) { j, _ in
            do {
                try await desk!.hold("login a.com", "login", for: j.id)
                got.append(j.id)
                while !go.contains(j.id) { try await Task.sleep(for: .milliseconds(10)) }
            } catch { return .init(state: .stopped, answer: "") }
            return .init(state: .done, answer: "")
        }
        desk = d
        let a = d.add("one", from: "You", byUser: true).id, b = d.add("two", from: "You", byUser: true).id
        await eventually("one has it") { got == [a] && d.job(b)?.state == .waiting }
        #expect(d.job(b)?.why == "“one” is using the same login" && d.lines.last?.status == "waiting: “one” is using the same login")
        go.insert(a)
        await eventually("then the other") { got == [a, b] && d.job(b)?.state == .working }
        go.insert(b)
        await eventually("both done") { d.job(b)?.state == .done }
    }
    @Test func theUserGivesTheScreenAheadAndTakesItBack() {
        let d = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        #expect(d.askForScreen(who: "Codex", reason: "a", minutes: 1).state == .waiting)
        d.giveScreen(minutes: 15)
        #expect(d.turn?.reason == "a" && d.question == nil && d.isScreenOpen, "whoever waits gets it")
        d.pauseTurn()
        #expect(d.turn?.isPaused == true)
        d.resumeTurn()
        #expect(d.turn?.isPaused == false)
        let b = d.askForScreen(who: "Claude", reason: "b", minutes: 1)
        #expect(b.state == .waiting, "one at a time")
        d.end(d.turn!.id, "done")
        #expect(d.turn?.id == b.id)
        d.takeBack()
        #expect(d.turn == nil && !d.isScreenOpen && d.turns.last?.note == "the user took their screen back")
        #expect(d.askForScreen(who: "Codex", reason: "c", minutes: 1).state == .waiting && d.question?.text == "c", "and has to ask again")
    }
    @Test func oldListsCanStillBeRead() throws {
        let old = #"[{"id":3,"goal":"g","from":"You","byUser":true,"state":"done","answer":"a","created":1,"dollars":0.1,"steps":2,"log":[]}]"#
        let j = try JSONDecoder().decode([Job].self, from: Data(old.utf8))
        #expect(j[0].id == 3 && j[0].wish == "g" && j[0].spoken == nil)
    }
    @Test func theUsersHand() {
        var j = Watch.Judge()
        #expect(j.hear(.move(2), at: 1) == .nothing && j.hear(.move(2), at: 1.1) == .nothing && j.hear(.move(3), at: 1.2) == .touched)
        var still = Watch.Judge()
        for i in 0..<20 { #expect(still.hear(.move(2), at: Double(i)) == .nothing, "a hand that only rests there") }
        #expect(still.hear(.press, at: 30) == .touched && still.hear(.escape, at: 31) == .touched && still.hear(.escape, at: 31.6) == .ended && still.hear(.escape, at: 40) == .touched)
    }

    /// The last task ended while they were typing. Only their own most recent result counts.
    @Test(arguments: [Job.State.done, .failed, .stopped]) func typedJustAfterTheTaskEnded(state: Job.State) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ended-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        func job(_ id: Int, _ state: Job.State, ago: Double, byUser: Bool = true) -> Job {
            var j = Job(id: id, goal: "Find a train", from: byUser ? "You" : "Helper", byUser: byUser)
            j.state = state; j.ended = Date(timeIntervalSinceNow: -ago)
            return j
        }
        try JSONEncoder().encode([job(1, state, ago: 5), job(2, .done, ago: 30), job(3, .done, ago: 1, byUser: false)]).write(to: file)
        let d = Desk(file: file) { _, _ in .init(state: .done, answer: "Done.") }
        defer { d.stopAll() }
        let next = d.typed("When that's finished, close this tab")
        #expect(next.goal == "Close this tab" && next.firsts == [1] && next.later == nil)
        if state == .done { #expect(next.state == .working) }
        else { #expect(next.state == .stopped && next.started == nil && next.answer == "The task before it didn't work.") }
    }

    @Test func typedWithoutARecentTaskKeepsTheWholeWish() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("old-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var old = Job(id: 1, goal: "Find a train", from: "You", byUser: true)
        old.state = .failed; old.ended = Date(timeIntervalSinceNow: -90)
        try JSONEncoder().encode([old]).write(to: file)
        let d = Desk(file: file) { _, _ in .init(state: .done, answer: "Done.") }
        defer { d.stopAll() }
        let kept = d.typed("Open Notes later")
        #expect(kept.state == .paused && d.isKept(kept.id))
        let words = "Look up how to peel eggs after they're done"
        let now = d.typed(words)
        #expect(now.goal == words && now.state == .working && now.firsts.isEmpty && now.later == nil)
    }

    @Test func typedWhenDoneStopsIfFirstStops() async {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") }
        defer { d.stopAll() }
        let a = d.add("Find and open the museum site", from: "You", byUser: true)
        let b = d.typed("When that's finished, close this tab")
        let c = d.typed("Open Notes later")
        #expect(b.goal == "Close this tab" && b.after == a.id && b.later == nil)
        #expect(c.goal == "Open Notes" && c.after == nil && c.later == true)
        d.stop(a.id)
        _ = await d.wait(a.id, seconds: 5)
        #expect(d.job(b.id)?.started == nil && d.job(b.id)?.state == .stopped)
        #expect(d.active.map(\.id) == [c.id], "plain later still runs")
    }

    @Test func typedWhenBothAreFinishedWaitsForAllOpenTasks() async {
        for s in ["When both are finished, close all tabs", "When they're done, close all tabs", "Once all of them are finished, close all tabs", "When everything is finished, close all tabs", "After both are done close this tab"] {
            let d = Words.deferred(s)
            #expect(d?.after == true && d?.goal.lowercased().hasPrefix("close ") == true, "\(s) -> \(String(describing: d))")
        }
        var ends: [Int: Job.State] = [:]
        let d = Desk(file: nil) { j, _ in
            while ends[j.id] == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(state: ends[j.id] ?? .stopped, answer: "Done.")
        }
        defer { d.stopAll() }
        let a = d.add("Find a train", from: "You", byUser: true)
        let b = d.add("Find a hotel", from: "You", byUser: true)
        let c = d.typed("When both are finished, close all tabs")
        let extra = d.typed("Open Notes later")
        #expect(c.goal == "Close all tabs" && c.after == a.id && c.also == [b.id] && c.later == nil && c.state == .waiting)
        let third = d.add("Check the weather", from: "You", byUser: true)
        #expect(third.state == .working && !c.firsts.contains(third.id))
        ends[a.id] = .done
        _ = await d.wait(a.id, seconds: 1)
        #expect(d.job(c.id)?.state == .waiting && d.job(c.id)?.started == nil, "still waits for the second task")
        d.stop(b.id)
        _ = await d.wait(b.id, seconds: 1)
        #expect(d.job(c.id)?.state == .stopped && d.job(c.id)?.started == nil, "cancelled when one prerequisite stops")
        ends[third.id] = .done
        _ = await d.wait(third.id, seconds: 1)
        #expect(d.active.map(\.id) == [extra.id], "plain later still runs independently")
        // Also when phrasing uses "when you're done with everything" with two open tasks.
        d.stop(extra.id)
        let e1 = d.add("First search", from: "You", byUser: true), e2 = d.add("Second search", from: "You", byUser: true)
        let all = d.typed("When you're done with everything, close all tabs")
        #expect(all.after == e1.id && all.also == [e2.id] && all.later == nil)
        d.stop(e1.id); ends[e2.id] = .done
        _ = await d.wait(e2.id, seconds: 1)
        #expect(d.job(all.id)?.state == .stopped && d.job(all.id)?.started == nil)
    }

    @Test func typedDeferredQuickCommandsWaitForBoth() async {
        for (line, goal) in [
            ("When both are finished, pause the music", "Pause the music"),
            ("When both are finished, save this as a PDF", "Save this as a PDF"),
            ("When both are finished, switch to the next tab", "Switch to the next tab"),
            ("Pause the music when you're done", "Pause the music"),
        ] {
            let d = Words.deferred(line)
            #expect(d?.goal == goal && d?.after == true && Words.quick(goal) != nil, "\(line): \(String(describing: d))")
        }
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") }
        defer { d.stopAll() }
        let a = d.add("Find a train", from: "You", byUser: true)
        let b = d.add("Find a hotel", from: "You", byUser: true)
        let c = d.typed("When both are finished, pause the music")
        #expect(c.goal == "Pause the music" && c.after == a.id && c.also == [b.id] && c.later == nil && c.state == .waiting)
    }

    @Test func typedGoOnAfterRelaunchKeepsChainOrder() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-goon-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        func make() -> Desk { Desk(file: f) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") } }
        let d = make()
        let a = d.add("Find and open the museum site", from: "You", byUser: true)
        _ = d.typed("When that's finished, close this tab")
        d.shutDown()
        let e = make()
        defer { e.stopAll() }
        let first = e.typed("Go on")
        #expect(first.goal == a.goal && e.cutOff.isEmpty)
        #expect(e.active.map(\.goal) == [a.goal])
        #expect(e.waiting.map(\.goal) == ["Close this tab"] && e.waiting.first?.after == first.id)
        let second = try #require(e.waiting.first?.id)
        e.stop(first.id)
        _ = await e.wait(first.id, seconds: 5)
        #expect(e.job(second)?.state == .stopped && e.job(second)?.started == nil)
    }

    @Test func twoDeferredTasksAndAFollowUpDontStall() async {
        var order: [String] = []
        let d = Desk(file: nil) { j, _ in
            if j.goal == "Find the trains" { try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") }
            order.append(j.goal)
            return .init(state: .done, answer: "Done.")
        }
        defer { d.stopAll() }
        let a = d.add("Find the trains", from: "You", byUser: true)
        _ = d.add("Open Notes", from: "You", byUser: true, later: true)
        let news = d.add("Open the news", from: "You", byUser: true, later: true)
        let music = d.add("Play music", from: "You", byUser: true, after: news.id)
        d.stop(a.id)
        _ = await d.wait(music.id, seconds: 2)
        #expect(order == ["Open Notes", "Open the news", "Play music"])
    }

    @Test func relaunchGoOnKeepsTaskOrder() async {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-chain-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        func make() -> Desk { Desk(file: f) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") } }
        let d = make()
        let a = d.add("Find and open the museum site", from: "You", byUser: true)
        _ = d.add("Bookmark it", from: "You", byUser: true, after: a.id)
        d.shutDown()
        let e = make()
        defer { e.stopAll() }
        e.furtherCutOff()
        #expect(e.active.map(\.goal) == [a.goal])
        #expect(e.waiting.map(\.goal) == ["Bookmark it"] && e.waiting.first?.after == e.active.first?.id)
        let resumedFirst = e.active[0].id, resumedSecond = e.waiting[0].id
        e.stop(resumedFirst)
        _ = await e.wait(resumedFirst, seconds: 5)
        #expect(e.job(resumedSecond)?.state == .stopped && e.job(resumedSecond)?.started == nil)
    }

    /// The first step fails for want of a connection, and again after "Go on". Each time the whole chain goes on, in its order, and never only its last step.
    @Test(arguments: [false, true]) func goingOnTwiceKeepsTheChain(closed: Bool) async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-twice-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        var isDown = true, began: [String] = []
        func make(_ waits: Bool = false) -> Desk { Desk(file: f) { j, _ in
            if waits { try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") }
            began.append(j.goal)
            return isDown ? .init(state: .failed, answer: "No connection.", isCut: true) : .init(state: .done, answer: "Done.")
        } }
        func over(_ d: Desk) async throws { for _ in 0..<500 where !d.jobs.allSatisfy(\.state.over) { try await Task.sleep(for: .milliseconds(10)) } }
        var d = make(closed)
        defer { d.stopAll() }
        let all = ["Find and open the museum site", "Close this tab", "Play some jazz"]
        let a = d.add(all[0], from: "You", byUser: true), b = d.add(all[1], from: "You", byUser: true, after: a.id)
        d.add(all[2], from: "You", byUser: true, after: b.id)
        if closed { d.shutDown(); d = make() } else { try await over(d); #expect(began == [all[0]]) }
        for _ in 0..<2 {
            began = []
            let first = d.typed("Go on")
            #expect(first.goal == all[0] && d.waiting.map(\.goal) == Array(all[1...]) && d.waiting.first?.after == first.id)
            try await over(d)
            #expect(began == [all[0]], "the rest waits for that one")
        }
        (isDown, began) = (false, [])
        // The button at the last one, too.
        let last = try #require(d.jobs.last)
        #expect(last.cut == true && last.answer == "The task before it didn't work.")
        d.further(last.id)
        try await over(d)
        #expect(began == all && d.jobs.suffix(3).allSatisfy { $0.state == .done } && d.lastCut == nil)
    }
    /// What they have stopped, or what can't go on, takes what comes after it along for good.
    @Test(arguments: [false, true]) func nothingGoesOnWithoutTheOneBefore(isStopped: Bool) async throws {
        var isEnded = false
        let d = Desk(file: nil) { _, _ in while !isEnded, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }; return .init(state: .failed, answer: "There is no such site.") }
        defer { d.stopAll() }
        let a = d.add("Find and open the museum site", from: "You", byUser: true), b = d.add("Close this tab", from: "You", byUser: true, after: a.id)
        if isStopped { d.stop(a.id) } else { isEnded = true }
        for _ in 0..<500 where d.job(b.id)?.state.over != true { try await Task.sleep(for: .milliseconds(10)) }
        #expect(d.job(b.id)?.state == .stopped && d.job(b.id)?.cut == nil && d.lastCut == nil && d.further(b.id) == nil)
    }

    @Test func reorderedListSurvivesRestart() {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("desk-order-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        func make() -> Desk { Desk(file: f) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") } }
        let d = make()
        _ = d.add("Open Notes", from: "You", byUser: true, later: true)
        let b = d.add("Open Maps", from: "You", byUser: true, later: true)
        d.move(b.id, to: 1)
        d.shutDown()
        let e = make()
        defer { e.stopAll() }
        #expect(e.waiting.map(\.goal) == ["Open Maps", "Open Notes"])
    }

    @Test func pausingAnAgentsTaskPausesItsScreenTurn() async throws {
        let d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") }
        var moved: [Bool] = []
        d.turnMoved = { moved.append($0) }
        let c = Commands(desk: d, allowed: { true }) { _ in { _ in throw CancellationError() } }
        defer { d.stopAll(); c.stopAll() }
        let r = try await c.run("screen", ["reason": "Demo", "session": "a", "wait": 0], "Demo")
        let id = try #require(r["id"] as? Int)
        d.answer(id, true)
        let job = try #require(d.turn?.job)
        d.pause(job)
        #expect(moved == [true])
        let s = try await c.run("screen_status", ["id": id, "session": "a", "wait": 0], "Demo")
        #expect(s["state"] as? String == "paused")
        d.resume(job)
        #expect(moved == [true, false])
        let s2 = try await c.run("screen_status", ["id": id, "session": "a", "wait": 0], "Demo")
        #expect(s2["state"] as? String == "granted")
        // Resuming the job preserves a separate user-touch pause.
        d.pause(job)
        d.pauseTurn()
        d.resume(job)
        let s3 = try await c.run("screen_status", ["id": id, "session": "a", "wait": 0], "Demo")
        #expect(s3["state"] as? String == "paused")
    }
}
