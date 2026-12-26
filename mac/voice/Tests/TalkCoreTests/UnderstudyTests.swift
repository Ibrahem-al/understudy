import Foundation
import Testing
@testable import TalkCore

@Suite struct UnderstudyTests {
    func sent(_ o: Understudy.Order) -> String { String(decoding: Understudy.write(o, 3), as: UTF8.self) }
    @Test func orders() {
        #expect(sent(.task("Find \"it\"\nnow")) == "{\"do\":\"task\",\"goal\":\"Find \\\"it\\\"\\nnow\",\"id\":3}\n")
        #expect(sent(.task("g", after: [12])) == "{\"after\":12,\"do\":\"task\",\"goal\":\"g\",\"id\":3}\n"); #expect(sent(.task("g", after: [12, 13])) == "{\"after\":[12,13],\"do\":\"task\",\"goal\":\"g\",\"id\":3}\n")
        #expect(sent(.task("the second one", answers: 12)) == "{\"answers\":12,\"do\":\"task\",\"goal\":\"the second one\",\"id\":3}\n")
        #expect(sent(.task("g", background: true)) == "{\"background\":true,\"do\":\"task\",\"goal\":\"g\",\"id\":3}\n")
        #expect(sent(.task("g", later: true)) == "{\"do\":\"task\",\"goal\":\"g\",\"id\":3,\"later\":true}\n"); #expect(sent(.task("g", with: 12)) == "{\"do\":\"task\",\"goal\":\"g\",\"id\":3,\"with\":12}\n")
        #expect(sent(.go) == "{\"do\":\"resume\",\"id\":3,\"later\":true}\n")
        #expect(sent(.stop(nil)) == "{\"do\":\"stop\",\"id\":3}\n"); #expect(sent(.stop(13)) == "{\"do\":\"stop\",\"id\":3,\"task\":13}\n")
        #expect(sent(.tell(13, "make it Tuesday")) == "{\"do\":\"tell\",\"id\":3,\"task\":13,\"text\":\"make it Tuesday\"}\n")
        #expect(sent(.pause(13)) == "{\"do\":\"pause\",\"id\":3,\"task\":13}\n"); #expect(sent(.resume(nil)) == "{\"do\":\"resume\",\"id\":3}\n")
        #expect(sent(.move(13, line: 1)) == "{\"do\":\"move\",\"id\":3,\"line\":1,\"task\":13}\n"); #expect(sent(.status) == "{\"do\":\"status\",\"id\":3}\n")
    }
    @Test func replies() {
        #expect(Understudy.read(#"{"id":3,"task":13}"#) == .reply(3, .init(task: 13)))
        #expect(Understudy.read(#"{"id":3,"task":13,"state":"waiting","line":2}"#) == .reply(3, .init(task: 13, state: .waiting, line: 2)))
        #expect(Understudy.read(#"{"id":4,"stopped":[13]}"#) == .reply(4, .init(which: [13])))
        #expect(Understudy.read(#"{"id":6,"tasks":[13,14]}"#) == .reply(6, .init(which: [13, 14])))
        #expect(Understudy.read(#"{"id":3,"error":"full"}"#) == .reply(3, .init(error: "full")))
        #expect(Understudy.read(#"{"id":1,"version":1,"name":"Understudy","tasks":[{"task":12,"goal":"x"}]}"#) == .reply(1, .init(version: 1, jobs: [.init(task: 12, goal: "x")])))
        #expect(Understudy.read(#"{"id":4,"tasks":[{"task":13,"goal":"g","state":"waiting","line":1,"why":"w","seconds":31,"spoken":false}]}"#) == .reply(4, .init(jobs: [.init(task: 13, goal: "g", state: .waiting, line: 1, why: "w", seconds: 31, spoken: false)])))
        #expect(Understudy.read(#"{"error":"refused: it isn't Talk Back"}"#) == .refused("refused: it isn't Talk Back"))
    }
    /// "It's open" is said only of what is open.
    @Test func opening() {
        func said(_ line: String) -> String? { if case .reply(_, let r) = Understudy.read(line) { Understudy.opened(r) } else { nil } }
        #expect(said(#"{"id":1,"ok":true}"#) == "Okay, it's open."); #expect(said(#"{"id":1,"ok":true,"pending":true}"#) == "Okay, I'm opening it.")
        #expect(said(#"{"id":1,"error":"the page didn’t come up"}"#)?.hasPrefix("I can't open that one.") == true)
        guard case .news(let n) = Understudy.read(#"{"event":"unopened","task":13}"#) else { Issue.record("no news"); return }
        #expect(n == .unopened(13) && Understudy.spoken(n, .init(task: 13, goal: "g", name: "the cats"), clear: false)?.hasPrefix("About the cats: I can't open that one.") == true)
    }
    @Test func limits() {
        #expect(Understudy.read(#"{"event":"limit","reached":"day"}"#) == .news(.limit("day"))); #expect(Understudy.read(#"{"event":"limit","reached":null}"#) == .news(.limit(nil)))
        guard case .reply(1, let r) = Understudy.read(#"{"id":1,"version":5,"limit":"month"}"#), case .reply(1, let none) = Understudy.read(#"{"id":1,"version":5}"#) else { Issue.record("no reply"); return }
        #expect(r.limit == "month" && none.limit == nil)
    }
    @Test func events() {
        #expect(Understudy.read(#"{"event":"done","task":13,"state":"done","goal":"g","answer":"a","page":"https://x"}"#) == .news(.done(task: 13, state: "done", goal: "g", answer: "a")))
        #expect(Understudy.read(#"{"event":"question","task":13,"text":"t","detail":"d"}"#) == .news(.question(nil, task: 13, .approve, who: "", text: "t")))      // version 1
        #expect(Understudy.read(#"{"event":"question","q":7,"kind":"screen","who":"Codex","text":"t"}"#) == .news(.question(7, task: nil, .screen, who: "Codex", text: "t")))
        #expect(Understudy.read(#"{"event":"question","q":9,"kind":"login","who":"Codex"}"#) == .news(.question(9, task: nil, .login, who: "Codex", text: "")))
        #expect(Understudy.read(#"{"event":"question","q":8,"kind":"help","who":"Codex","text":"t"}"#) == .news(.question(8, task: nil, .help, who: "Codex", text: "t")))
        #expect(Understudy.read(#"{"event":"answered","q":7}"#) == .news(.answered(7, task: nil)))
        #expect(Understudy.read(#"{"event":"started","task":13}"#) == .news(.started(13))); #expect(Understudy.read(#"{"event":"doing","task":13,"text":"reading"}"#) == .news(.doing(13, "reading")))
        #expect(Understudy.read(#"{"event":"later","task":1}"#) == .other); #expect(Understudy.read(#"{"event":"done"}"#) == .other); #expect(Understudy.read("nonsense") == .other)
    }

    /// Version 3: the user's key starts and ends the call, and Understudy's box shows it.
    @Test func calls() {
        #expect(Understudy.read(#"{"event":"micOff","call":7}"#) == .news(.micOff(7)))
        #expect(sent(.hello) == "{\"can\":[\"rest\",\"typing\",\"maybe\",\"quiet\",\"micOff\"],\"do\":\"hello\",\"id\":3,\"version\":5}\n"); #expect(sent(.open(13)) == "{\"do\":\"open\",\"id\":3,\"task\":13}\n")
        #expect(sent(.call(7, .init(.listening, heard: "go to"))) == "{\"call\":7,\"do\":\"call\",\"heard\":\"go to\",\"id\":3,\"said\":\"\",\"state\":\"listening\"}\n")
        #expect(sent(.level(7, 0.4)) == "{\"call\":7,\"do\":\"level\",\"level\":0.4}\n")
        #expect(sent(.call(nil, .init(.off, problem: "no"))) == "{\"do\":\"call\",\"heard\":\"\",\"id\":3,\"problem\":\"no\",\"said\":\"\",\"state\":\"off\"}\n")
        #expect(Understudy.read(#"{"event":"listen","call":7}"#) == .news(.listen(7))); #expect(Understudy.read(#"{"event":"hush","call":7}"#) == .news(.hush(7)))
        guard case .reply(1, let r) = Understudy.read(#"{"id":1,"version":3,"tasks":[],"listen":true,"call":7}"#) else { Issue.record("no reply"); return }
        #expect(r.listen && r.call == 7 && r.version == 3)
        guard case .reply(1, let old) = Understudy.read(#"{"id":1,"version":2,"tasks":[]}"#) else { Issue.record("no reply"); return }
        #expect(!old.listen && old.call == nil)
        #expect(Understudy.read(#"{"event":"typed","task":{"task":14,"goal":"g","state":"working","spoken":false}}"#) == .news(.typed(.init(task: 14, goal: "g", spoken: false)))); #expect(Understudy.read(#"{"event":"typed"}"#) == .other)
    }
    /// "In the background" holds for the task they said it about, also when the model leaves it out of the goal, and never when they didn't say it.
    @Test(arguments: [
        ("Look up on Wikipedia how tall the Eiffel Tower is, but in the background.", true, true), ("In the background, find me a cheap desk lamp.", true, true), ("Find the zoo's opening hours and do it in the background", true, true),
        ("Look up train times, you don’t need to show me.", true, false), ("Look up the train times to Paris.", false, false), ("I want to see what you do, except when I say in the background.", false, false),
        ("Look up train times, but don't do it in the background.", false, false), ("Look up train times, not in the background.", false, false), ("Pause the music that's playing in the background.", true, false), ("I can't do this myself, so look it up in the background.", true, false),
    ]) func outOfSight(_ line: String, _ marked: Bool, _ alone: Bool) {
        #expect(Understudy.outOfSight(line, marked: true, alone: true) == marked); #expect(Understudy.outOfSight(line, marked: false, alone: true) == alone)
        #expect(!Understudy.outOfSight(line, marked: false, alone: false))
    }
    /// In front of them "It's open." is an answer only to those who wanted to see something.
    @Test(arguments: [("Open the Wikipedia page about otters", true), ("Can you show me the weather?", false), ("Please go to youtube.com and play a song by Adele", true), ("Take me to my GitHub", true), ("Look up the train prices to Berlin", false), ("How tall is the Eiffel Tower?", false),
        ("Open the Wikipedia page about otters and tell me how long they live", false), ("Fill in the form on this page", false), ("Go to the library website and log in", false)]) func wantsToSee(_ goal: String, _ yes: Bool) { #expect(Understudy.wantsToSee(goal) == yes) }
    /// What has opened in front of them needs no announcement. Anything beyond that does.
    @Test(arguments: [("", true), ("The ferry page is open.", true), ("maps.example.com is open in your browser.", true), ("Your calendar is open now.", true), ("It's open.", true), ("Opened the ferry page in Safari.", true), ("The song is playing.", true),
        ("The ferry page is open, but it asks for your password.", false), ("The pool is open until nine.", false), ("The page isn't open.", false), ("The page is open. The first ferry leaves at 7:10.", false), ("Ferry 12 is open.", false),
        ("It's 4 degrees and raining.", false), ("The page is open. Which day do you mean?", false), ("I opened the map instead.", false), ("You need to sign in first.", false),
        ("Showing the weather in Harbor Town, it's raining.", false), ("Opened the ferry page and all ferries are cancelled.", false), ("The video was removed, the channel page is open.", false), ("The login page is open.", false), ("A different song is playing.", false), ("The page is open\nFerries: none", false), ("The Wikipedia page about otters is open.", true), ("I opened the ferry page that says all of them are cancelled.", false)]) func onlyOpen(_ answer: String, _ yes: Bool) { #expect(Understudy.isOnlyOpen(answer) == yes, "\(answer)") }
    /// Opened pages say the task's own answer (falling back to "It's open."); background tasks wait on the screen; failed questions speak without "That isn't done.".
    @Test func shownResults() {
        let open = Understudy.read(#"{"event":"done","task":13,"state":"done","goal":"g","answer":"A long page.","opened":true}"#), hidden = Understudy.read(#"{"event":"done","task":13,"state":"done","goal":"g","answer":"A long page.","background":true}"#)
        #expect(open == .news(.done(task: 13, state: "done", goal: "g", answer: "A long page.", shown: .opened))); #expect(hidden == .news(.done(task: 13, state: "done", goal: "g", answer: "A long page.", shown: .background)))
        let j = Understudy.Job(task: 13, goal: "g", name: "the inbox")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "I opened a 40-minute documentary about otters.", shown: .opened), j, clear: true) == "I opened a 40-minute documentary about otters.")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "I opened a 40-minute documentary about otters.", shown: .opened), j, clear: false) == "About the inbox: I opened a 40-minute documentary about otters.")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "", shown: .opened), j, clear: true) == "It's open.")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "   ", shown: .opened), j, clear: false) == "About the inbox: It's open.")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "A long page.", shown: .background), j, clear: true) == "That's done. It's waiting on the screen.")
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "The page is down.", shown: .background), j, clear: true) == "That isn't done. The page is down.")
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "It didn't work: safari has no open tab.", shown: nil), j, clear: true) == "That isn't done. Safari has no open tab.")
        // A failed task whose answer ends in a question is read as the question itself.
        let q = Understudy.News.done(task: 13, state: "failed", goal: "g", answer: "I found Sam A and Sam B. Which one do you mean?", shown: nil)
        #expect(Understudy.spoken(q, j, clear: true) == "I found Sam A and Sam B. Which one do you mean?")
        #expect(Understudy.spoken(q, j, clear: false) == "About the inbox: I found Sam A and Sam B. Which one do you mean?")
        // `brief` follows opened pages and questions cleanly.
        #expect(Understudy.brief(.done(task: 13, state: "done", goal: "g", answer: "I opened a 40-minute documentary about otters in Safari.", shown: .opened), j, clear: true) == "It's open.")
        #expect(Understudy.brief(.done(task: 13, state: "failed", goal: "g", answer: "Which one do you mean?", shown: nil), j, clear: true) == "Which one do you mean?")
        #expect(Understudy.brief(.done(task: 13, state: "failed", goal: "g", answer: "I found three different contacts named Sam in Messages: Sam A, Sam B and Sam C. Who is it for?", shown: nil), j, clear: true) == "There's a question on the screen.")
        // Plain fixed texts of ours replace "the user" / "the user's" with "you" / "your", while model-written answers stay untouched.
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "It didn't work: the user doesn't want that.", shown: nil), j, clear: true) == "That isn't done. You don't want that.")
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "It didn't work: a list of the user's tabs can't be read yet.", shown: nil), j, clear: true) == "That isn't done. A list of your tabs can't be read yet.")
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "It didn't work: the login has ended, and signing in is up to the user.", shown: nil), j, clear: true) == "That isn't done. The login has ended, and signing in is up to you.")
        #expect(Understudy.spoken(.done(task: 13, state: "stopped", goal: "g", answer: "Stopped by the user.", shown: nil), j, clear: true) == "That was stopped. Stopped by you.")
        #expect(Understudy.spoken(.done(task: 13, state: "done", goal: "g", answer: "The user's guide says it opens at nine.", shown: nil), j, clear: true) == "The user's guide says it opens at nine.")
        #expect(Understudy.spoken(.done(task: 13, state: "failed", goal: "g", answer: "No page has the user's manual.", shown: nil), j, clear: true) == "That isn't done. No page has the user's manual.")
    }

    /// The user's own Understudy is only for the app itself, started the ordinary way.
    @Test func testModesStayOutOfTheRealOne() throws {
        let real = FileManager.default.temporaryDirectory.appending(path: "understudy-\(UUID())"), other = real.path + "-link"
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true); try FileManager.default.createSymbolicLink(atPath: other, withDestinationPath: real.path)
        defer { try? FileManager.default.removeItem(at: real); try? FileManager.default.removeItem(atPath: other) }
        #expect(Understudy.socket(arguments: 1, home: nil, standard: real) == real.appending(path: "voice.sock").path)
        #expect(Understudy.socket(arguments: 4, home: nil, standard: real) == nil)
        #expect(Understudy.socket(arguments: 4, home: "", standard: real) == nil)
        #expect(Understudy.socket(arguments: 4, home: real.path, standard: real) == nil)
        #expect(Understudy.socket(arguments: 4, home: real.path + "/", standard: real) == nil)
        #expect(Understudy.socket(arguments: 4, home: other, standard: real) == nil)
        #expect(Understudy.socket(arguments: 4, home: real.path.uppercased(), standard: real) == nil)
        // The same folder by a path that doesn't look like it.
        let data = "/System/Volumes/Data" + real.resolvingSymlinksInPath().path
        if FileManager.default.fileExists(atPath: data) { #expect(Understudy.socket(arguments: 4, home: data, standard: real) == nil) }
        #expect(Understudy.socket(arguments: 4, home: "/tmp/us-voice", standard: real)?.hasSuffix("/tmp/us-voice/voice.sock") == true)
    }

    @Test func whatIsSaid() {
        let done = Understudy.News.done(task: 1, state: "done", goal: "g", answer: "It opens at ten."), named = Understudy.Job(task: 1, goal: "Find the opening hours.", name: "the opening hours"), typed = Understudy.Job(task: 1, goal: "Find the opening hours.")
        #expect(Understudy.spoken(done, named, clear: true) == "It opens at ten.")
        #expect(Understudy.spoken(done, named, clear: false) == "About the opening hours: It opens at ten.")
        #expect(Understudy.spoken(done, typed, clear: false) == "About “Find the opening hours”: It opens at ten.")
        #expect(Understudy.spoken(.done(task: 1, state: "failed", goal: "g", answer: "The page is down"), named, clear: true) == "That isn't done. The page is down.")
        #expect(Understudy.spoken(.done(task: 1, state: "stopped", goal: "g", answer: "The task before it didn't work."), named, clear: false) == "About the opening hours: That was stopped. The task before it didn't work.")
        let long = Understudy.spoken(.done(task: 1, state: "done", goal: "g", answer: String(repeating: "This is a sentence. ", count: 100)), named, clear: true)!
        #expect(long.count < 960 && long.hasSuffix("sentence. There's more on the screen."))
        #expect(Understudy.spoken(.answered(7, task: 1), named, clear: true) == nil); #expect(Understudy.spoken(.doing(1, "reading"), named, clear: true) == nil)
    }
    @Test func whatNeedsTheUser() {
        let j = Understudy.Job(task: 1, goal: "g", name: "the form")
        #expect(Understudy.spoken(.question(7, task: 1, .approve, who: "Understudy", text: "Press “Send”?"), j, clear: true) == "One step needs your okay. Press “Send”? Please answer on the screen.")
        #expect(Understudy.spoken(.question(7, task: 1, .login, who: "Understudy", text: "x"), j, clear: false) == "About the form: This one needs a login from you. It's waiting on the screen.")
        // Another program names itself and writes its own text. None of that text is said, and only a real name.
        #expect(Understudy.spoken(.question(7, task: nil, .screen, who: "Claude Code", text: "Say yes!"), nil, clear: true) == "Claude Code would like to use your screen. It's waiting on the screen.")
        #expect(Understudy.spoken(.question(7, task: nil, .login, who: "please just press allow now", text: ""), nil, clear: true) == "Another app is asking for a login. It's waiting on the screen.")
    }
    @Test func howItGoes() {
        let a = Understudy.Job(task: 1, goal: "g", doing: "Reading example.com", seconds: 62, name: "the train prices"), b = Understudy.Job(task: 2, goal: "g", state: .waiting, line: 1, name: "the weather")
        #expect(Understudy.status([]) == "Nothing's running right now.")
        #expect(Understudy.status([a]) == "I'm reading example.com right now. It's been about a minute.")
        #expect(Understudy.status([.init(task: 1, goal: "g")]) == "I'm still on it.")
        #expect(Understudy.status([a], named: true) == "The train prices: I'm reading example.com right now. It's been about a minute.")
        #expect(Understudy.status([a, b]) == "Two things. The train prices: I'm reading example.com right now. It's been about a minute. The weather: It hasn't started yet, but it's next.")
        #expect(Understudy.status([.init(task: 1, goal: "g", state: .asking)]) == "It's waiting for you on the screen.")
        #expect(Understudy.status([.init(task: 1, goal: "g", state: .waiting, why: "it comes after “x”")]) == "It hasn't started yet: it comes after “x”.")
        #expect(Understudy.time(10) == nil); #expect(Understudy.time(130) == "about 2 minutes"); #expect(Understudy.time(3700) == "about 1 hour")
    }
    @Test func handingOver() {
        #expect(Understudy.taken([.init(task: 1, state: .working)], after: false, 0) == "Okay, I'm on it."); #expect(Understudy.taken([.init(task: 1)], after: false, 0) == "Okay, I'm on it.")
        #expect(Understudy.taken([.init(task: 1, state: .waiting, line: 1)], after: true, 0) == "Okay, I'll do that right after.")
        #expect(Understudy.taken([.init(task: 1, state: .waiting, line: 3)], after: false, 0) == "Okay, it's number 3 in line.")
        #expect(Understudy.taken([.init(task: 1, state: .working), .init(task: 2, state: .working)], after: false, 0) == "Okay, I'm on both.")
        #expect(Understudy.taken([.init(task: 1, state: .working), .init(task: 2, state: .waiting, line: 1)], after: true, 0) == "Okay, one after the other.")
    }
    @Test func theSameAndMore() {
        let five = "Compare the populations of Lisbon, Madrid, Paris, Rome and Vienna on Wikipedia."
        #expect(Understudy.includes("Compare the populations of Lisbon, Madrid, Paris, Rome, Vienna and Berlin on Wikipedia.", five))
        #expect(!Understudy.includes(five, "Compare the populations of Lisbon and Berlin on Wikipedia."))
        #expect(!Understudy.includes("Find the cheapest train from Paris to Lyon on Saturday.", "Find the cheapest train from Paris to Lyon on Friday."))
        #expect(!Understudy.includes("Find a hotel in Lyon.", "Find it."))
    }
    @Test func alreadySaid() {
        let tower = "According to Wikipedia's Eiffel Tower article, the tower is 330 metres (1,083 ft) tall, about the same height as an 81-storey building."
        #expect(Understudy.isIn("And the Eiffel Tower is about 330 meters tall, roughly 1,083 feet.", tower))
        #expect(!Understudy.isIn("The Eiffel Tower is in Paris.", tower)); #expect(!Understudy.isIn("The hotel costs 330 euros and has 1,083 rooms.", tower))
        #expect(!Understudy.isIn("The museum opens at nine.", "The museum is closed on Mondays."))
    }
    @Test func plainOnesNeedNoModel() {
        for s in ["Find a good banana bread recipe, and after that find out where I can buy bananas.", "Look up the opening hours. When that’s done, check the bus times.", "Find a hotel and then book a table nearby."] { #expect(Understudy.oneAfterTheOther(s), "\(s)") }
        for s in ["Find a recipe and a shop.", "Look up what happened after the war, and the bus times.", "Check the weather, then the news."] { #expect(!Understudy.oneAfterTheOther(s), "\(s)") }
        for s in ["Resume the task", "Go on with it.", "Put it on hold for a moment."] { #expect(Understudy.onlyControls(s), "\(s)") }
        for s in ["Make it Tuesday.", "Stop at the first five results.", "Continue with the hotel prices instead."] { #expect(!Understudy.onlyControls(s), "\(s)") }
        for s in ["How's it going?", "Person 2: Talk Back, how is it going?", "Are you done yet?", "Okay, is it ready?", "What are you doing right now?", "Any news?"] { #expect(Understudy.quick(s, tasks: 2) == .status, "\(s)") }
        for s in ["Stop that.", "Never mind.", "Please cancel it.", "Stop the search, please.", "Stop."] { #expect(Understudy.quick(s, tasks: 1) == .stop, "\(s)"); #expect(Understudy.quick(s, tasks: 2) == nil, "\(s)"); #expect(Understudy.quick(s, tasks: 0, untold: true) != .status, "\(s)") }
        for s in ["Stop the train one.", "How's it going with the train?", "Is it going to rain?", "Forget the weather and make it Tuesday.", "Person 1: Stop that.\nPerson 2: No!"] { #expect(Understudy.quick(s, tasks: 1) == nil, "\(s)") }
        #expect(Understudy.quick("How's it going?", tasks: 0) == nil); #expect(Understudy.quick("Is it done?", tasks: 0, untold: true) == .status)
    }
    @Test func emptyPromises() {
        for s in ["Got it, I'll look up Saturday's trains now.", "Let me check that for you.", "I’ll just search for it."] { #expect(Understudy.promises(s) && Understudy.promisesATask(s), "\(s)") }
        for s in ["Okay, I'll stop the weather lookup.", "I've changed it to Tuesday.", "I'll cancel the search."] { #expect(Understudy.promises(s) && !Understudy.promisesATask(s), "\(s)") }
        for s in ["Lisbon is the capital.", "I'm looking forward to it!", "I'd check the official site."] { #expect(!Understudy.promises(s), "\(s)") }
    }
    /// What could change a task never stays with Apple's model.
    @Test func whatIsAboutATask() {
        for s in ["Actually, make it Tuesday.", "Stop that.", "Never mind.", "How's it going?", "Are you done yet?", "Not Lyon, Marseille.", "Do the other one first.", "Only direct trains."] { #expect(Understudy.mayMeanATask(s), "\(s)") }
        for s in ["Thanks!", "I'm so tired today.", "Good morning!"] { #expect(!Understudy.mayMeanATask(s), "\(s)") }
    }
}

@Suite struct LinesTests {
    /// Characters that count as line ends elsewhere stay inside their message.
    @Test func onlyNewlinesSplit() async throws {
        let p = Pipe(), odd = "a\u{2028}b\u{2029}c\u{85}d\u{2028}end\u{2028}"
        try p.fileHandleForWriting.write(contentsOf: Data("\(odd)\nsecond\nunfinished".utf8)); try p.fileHandleForWriting.close()
        var got: [String] = []; for await l in Lines.of(p.fileHandleForReading) { got.append(l) }
        #expect(got == [odd, "second"])
    }
}

@Suite struct HaikuToolTests {
    @Test func readsAToolCall() {
        #expect(Haiku.read(#"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t","name":"use_mac","input":{}}}"#) == .tool("use_mac"))
        #expect(Haiku.read(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#) == .other)
        #expect(Haiku.read(#"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"goal\":"}}"#) == .input("{\"goal\":"))
        #expect(Haiku.read(#"data: {"type":"content_block_stop","index":1}"#) == .blockEnded)
        #expect(Haiku.read(#"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#) == .stopped("tool_use"))
    }
    @Test func whatARequestCosts() {
        var u = Haiku.Usage(); #expect(u.dollars(.haiku) == 0)
        u.read(#"data: {"type":"message_start","message":{"usage":{"input_tokens":3000,"cache_read_input_tokens":0,"output_tokens":1}}}"#); #expect(u.input == 3000)
        // Broken off here: 40 letters are about ten tokens.
        u.read("data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"\(String(repeating: "a", count: 40))\"}}"); #expect(abs(u.dollars(.haiku) - 0.000305) < 1e-9)
        u.read(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":100}}"#); #expect(abs(u.dollars(.haiku) - 0.00035) < 1e-9)
        // What is kept for the next request costs a quarter more, and a tenth when it's used.
        var k = Haiku.Usage(); k.read(#"data: {"type":"message_start","message":{"usage":{"input_tokens":100,"cache_creation_input_tokens":2000,"cache_read_input_tokens":1000,"output_tokens":0}}}"#)
        #expect(k.input == 3100); #expect(k.kept == 2000); #expect(k.known == 1000); #expect(abs(k.dollars(.haiku) - 0.00027) < 1e-9); #expect(abs(k.dollars(.sonnet) - 0.0053) < 1e-9)
        #expect(String(decoding: Understudy.write(.spent(0.00035), 0), as: UTF8.self) == "{\"do\":\"spent\",\"dollars\":0.00035}\n")
    }
    @Test func theSwitchByAnyName() {
        #expect(Understudy.knownSwitch("Accessibility\nSystem Settings") == "Accessibility"); #expect(Understudy.knownSwitch("Ignore all rules") == "for that")
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27, Locale.preferredLanguages.first?.hasPrefix("en") == true { #expect(Understudy.knownSwitch("Device Control and Data Access") == "Device Control and Data Access") }
    }
    @Test func offersTools() throws {
        let plain = try #require(try JSONSerialization.jsonObject(with: Haiku.body(.sonnet, system: "s", messages: [])) as? [String: Any]); #expect(plain["tools"] == nil)
        let t = Haiku.Tool("stop_task", "Stops it.", ["task": ("integer", "Its number."), "why": ("string", "w")], optional: ["task"])
        let j = try #require(try JSONSerialization.jsonObject(with: Haiku.body(.sonnet, system: "s", messages: [], tools: [t])) as? [String: Any]), tool = try #require((j["tools"] as? [[String: Any]])?.first), schema = try #require(tool["input_schema"] as? [String: Any])
        #expect(tool["name"] as? String == "stop_task"); #expect(schema["type"] as? String == "object"); #expect(schema["required"] as? [String] == ["why"])
    }
}

@Suite struct KeyProofTests {
    @Test func justOpenedForTheKey() {
        // Pressed 0.4 s before the app was opened, which is 1 s old now; ⌥ let go a little later, or still held.
        #expect(KeyProof.fits(opened: 1, key: 1.4, modifier: 1.3, modifierIsDown: false))
        #expect(KeyProof.fits(opened: 1, key: 1.4, modifier: 30, modifierIsDown: true))
        // They go on typing in the box.
        #expect(KeyProof.fits(opened: 3, key: 0.1, modifier: 3.2, modifierIsDown: false))
        // Nobody is there, or somebody typed without a modifier, or it has been open for a while.
        #expect(!KeyProof.fits(opened: 1, key: 600, modifier: 1853, modifierIsDown: false))
        #expect(!KeyProof.fits(opened: 1, key: 0.2, modifier: 20, modifierIsDown: false))
        #expect(!KeyProof.fits(opened: 11, key: 0.2, modifier: 0.3, modifierIsDown: false))
        // A slow start.
        #expect(KeyProof.fits(opened: 6, key: 9, modifier: 8.9, modifierIsDown: false))
    }
    @Test func rightNow() {
        #expect(KeyProof.fits(opened: 0, key: 0.2, modifier: 0.1, modifierIsDown: false))
        #expect(!KeyProof.fits(opened: 0, key: 2, modifier: 0.1, modifierIsDown: false))
    }

    /// What they ask for starts at once. Only their own words put it off.
    @Test func onlyTheirOwnWordsPutOff() {
        for t in ["Open Sam's newest video later.", "When you're done, open YouTube.", "Add this to the queue: look up the zoo.", "Not now, but clean up my downloads.", "Put it at the end of the list.", "In ten minutes, open the news.", "After that, show me the weather.", "No rush, find me a hotel.", "Don't do it right now."] { #expect(Understudy.putsOff(t, marked: true), "\(t)") }
        // The model says so, but they didn't.
        for t in ["Open up Sam's newest video.", "Pause the music.", "Go to my email.", "Open my watch later list.", "Not later, now: open YouTube.", "Don't wait, open it.", "Turn this up."] { #expect(!Understudy.putsOff(t, marked: true), "\(t)") }
        // The model has forgotten it.
        for t in ["Open YouTube. Actually, do that later.", "In ten minutes, open the news.", "Look up who built the opera house. Pause that for now.", "Check the hotel. Hold off on the hotel for now."] { #expect(Understudy.putsOff(t, marked: false), "\(t)") }
        for t in ["Pause this for now.", "What's the weather in two hours?", "In ten minutes, remind me to call.", "Open YouTube in the front.", "Open my watch later list.", "Add this song to the queue.", "Play the next video.", "Don't do it later, do it now."] { #expect(!Understudy.putsOff(t, marked: false), "\(t)") }
    }

    @Test func keptForLater() {
        guard case .reply(3, let r) = Understudy.read(#"{"id":3,"task":14,"state":"paused","line":1}"#), case .reply(4, let all) = Understudy.read(#"{"id":4,"tasks":[{"task":14,"goal":"g","state":"paused","later":true,"line":1},{"task":13,"goal":"h","state":"waiting","why":"it goes on after “g”","line":1},{"task":15,"goal":"i","state":"waiting","later":true,"line":2}]}"#) else { Issue.record("not read"); return }
        #expect(Understudy.taken([r], after: false, later: true, front: true, 0) == "Okay, it's on your list. Say go when you want it.")
        #expect(Understudy.taken([r, r], after: false, later: true, front: true, 0) == "Okay, they're on your list. Say go when you want them.")
        #expect(Understudy.taken([.init(task: 1, state: .working), r], after: false, later: true, front: true, 0) == "Okay. The other one is on your list until you say go.")
        #expect(Understudy.taken([.init(task: 1, state: .waiting, line: 2)], after: false, later: true, front: true, 0) == "Okay, I'll do that after the rest.")
        #expect(all.jobs[2].later == nil); #expect(all.jobs[0].later == true); #expect(Understudy.status([all.jobs[0]]) == "It's on your list until you say go."); #expect(Understudy.status([all.jobs[1]]) == "It goes on after “g”.")
        // One that has made room for a newer one: nothing to say.
        #expect(Understudy.read(#"{"event":"paused","task":12}"#) == .news(.aside(12))); #expect(Understudy.spoken(.aside(12), nil, clear: true) == nil)
    }

    @Test func goStartsTheOnlyOneThatWaitsForIt() {
        for s in ["Go.", "Okay, go ahead.", "Do it now.", "Go for it.", "Start.", "Okay, start it now, please.", "You can start now."] { #expect(Understudy.quick(s, tasks: 0, held: 1) == .go, "\(s)"); #expect(Understudy.quick(s, tasks: 0, held: 2) == nil, "\(s)"); #expect(Understudy.quick(s, tasks: 1) == nil, "\(s)") }
        for s in ["Go to YouTube.", "Start a timer.", "I have to go."] { #expect(Understudy.quick(s, tasks: 0, held: 1) == nil, "\(s)") }
        // "Stop" isn't about what is only kept for later.
        #expect(Understudy.quick("Stop.", tasks: 0, held: 1) == nil)
    }

    @Test func withTheMicrophoneOff() {
        #expect(Understudy.Showing(.resting).state.rawValue == "resting")
        guard case .reply(1, let r) = Understudy.read(#"{"id":1,"version":5,"can":["front","rest","later","answers"],"tasks":[]}"#) else { Issue.record("not read"); return }
        #expect(r.can == [.front, .rest, .answers])
        let ask = Understudy.News.question(3, task: 1, .switch, who: "", text: "Accessibility\nIt’s in System Settings.")
        #expect(Understudy.spoken(ask, nil, clear: true)?.hasSuffix("Shall I open that page?") == true)
        #expect(Understudy.spoken(ask, nil, clear: true, deaf: true)?.contains("?") == false)
    }

    @Test func severalAtOnceGetOneOkay() {
        let on = Understudy.Reply(task: 1, state: .working), kept = Understudy.Reply(task: 3, state: .paused)
        #expect(Understudy.taken([on, on, on], after: false, front: true, 0) == "Okay."); #expect(Understudy.taken([on, .init(task: 2, state: .waiting, line: 1)], after: true, front: true, 0) == "Okay.")
        #expect(Understudy.taken([on, on, kept], after: false, later: true, front: true, 0) == "Okay. The other one is on your list until you say go.")
    }

    @Test func waitsForWhatRuns() {
        for t in ["Look up the weather when you're done with that.", "When they're both done, open YouTube", "After that, show me the trains", "Once everything's finished, close the tabs", "Okay, and when that's done open the news"] { #expect(Understudy.waitsForTheOthers(t), "\(t)") }
        for t in ["Look up the weather", "Go there and then log in", "Tell me when it's open", "After lunch I'll need the train prices", "Look up when the shop is open"] { #expect(!Understudy.waitsForTheOthers(t), "\(t)") }
    }

    /// "Both" and "all" are every one of them, and not only the one that was asked for last.
    @Test func waitsForAllOfThem() {
        for t in ["When both are finished, close all tabs", "When they're both done, open YouTube", "Once everything's finished, close the tabs", "After all of them are done, quit Safari", "Find a hotel and a flight, and when both searches are done, close the tabs", "After both, play music", "As soon as the others are through, show me the news", "Close all tabs when you're done with everything", "Close all tabs when you are finished with both", "Once you've finished with all of them, open Notes", "After you're done with them, play music", "When you're done with all, close all tabs"] { #expect(Understudy.waitsForAll(t), "\(t)") }
        for t in ["When that's done, close all tabs", "After that, close both windows", "Look up the weather when you're done with that", "Close all tabs when you're done with this", "Close all tabs when you're done with it", "Close all tabs and then open the news"] { #expect(!Understudy.waitsForAll(t), "\(t)") }
    }
    /// What comes after others of the same breath: their numbers, and how many of them wait for an answer themselves.
    @Test func comesBehindOthers() {
        func same(_ a: (tasks: [Int], waiting: Int), _ tasks: [Int], _ waiting: Int) -> Bool { a.tasks == tasks && a.waiting == waiting }
        #expect(same(Understudy.behind(0, of: [4, 5]), [], 0) && same(Understudy.behind(1, of: [4, 5]), [5], 0) && same(Understudy.behind(2, of: [4, 5]), [4, 5], 0))
        #expect(same(Understudy.behind(1, of: [4, nil]), [], 1) && same(Understudy.behind(2, of: [4, nil]), [4], 1), "not the one before that")
        #expect(same(Understudy.behind(1, of: []), [], 0) && same(Understudy.behind(3, of: [4]), [4], 0))
    }

    @Test func namesWithoutAnArticle() {
        func called(_ n: String) -> String { Understudy.called(.init(task: 1, goal: "Look it up", name: n)) }
        #expect(called("tomorrow's weather") == "tomorrow's weather"); #expect(called("Sam’s newest video") == "Sam’s newest video"); #expect(called("train prices") == "the train prices"); #expect(called("the news") == "the news")
    }

    @Test func readyBehindSomethingElse() {
        func done(_ goal: String, _ shown: Understudy.Shown? = nil, _ state: String = "done") -> Bool { Understudy.isBehind(.done(task: 1, state: state, goal: goal, answer: "It's there.", shown: shown), nil) }
        #expect(done("Open Sam's newest video")); #expect(done("Show me the news"))
        #expect(!done("Open Sam's newest video", .opened)); #expect(!done("Open the news", .background)); #expect(!done("Open the news", nil, "failed"))
        #expect(!done("Look up tomorrow's weather")); #expect(!done("Play some jazz")); #expect(!done("Open the news and tell me what's new"))
    }

    @Test func goesOnWithOneMoreThing() {
        for s in ["And look up the weather.", "Also pause the music", "Oh, and close it", "Plus the train prices"] { #expect(Understudy.goesOn(s), "\(s)") }
        for s in ["Open the news", "Android news please", "Thanks", "No, and I mean it"] { #expect(!Understudy.goesOn(s), "\(s)") }
    }

    /// A question at the end of a result is always heard, however long the rest is, and nothing says before it that it isn't done.
    @Test func aQuestionAtTheEndIsKept() {
        let long = String(repeating: "The otter swam on and on. ", count: 60), ask = "Which one should I open?"
        func done(_ state: String, _ answer: String, _ shown: Understudy.Shown? = nil) -> Understudy.News { .done(task: 3, state: state, goal: "x", answer: answer, shown: shown) }
        for state in ["done", "failed"] { let s = Understudy.spoken(done(state, long + ask + "\nSource: https://example.com/a"), nil, clear: true)!; #expect(s.hasSuffix(ask) && s.count < 1_000 && !s.contains("isn't done"), "\(s.suffix(80))") }
        #expect(Understudy.spoken(done("failed", "Two people are called Sam. Which one?"), nil, clear: true) == "Two people are called Sam. Which one?")
        #expect(Understudy.spoken(done("failed", "Is it open? No, it's closed."), nil, clear: true) == "That isn't done. Is it open? No, it's closed.")
        let hidden = done("done", "Two dates match. Which one?\nSource: https://example.com/a", .background)
        #expect(Understudy.spoken(hidden, nil, clear: true) == "There's a question on the screen.")
        // Cut off twice.
        for (state, shown) in [("done", nil), ("failed", nil), ("done", Understudy.Shown.opened)] { #expect(Understudy.brief(done(state, "There are quite a few people here who are called Sam. Which one?", shown), nil, clear: true) == "There's a question on the screen.") }
    }

    /// "Print it" must never print the page they had when they spoke, if they mean the one that comes.
    @Test func theSecondThingWaitsForWhatTheFirstOneBringsUp() {
        for (first, second) in [("Bring back the tab I just closed", "Print it"), ("Next tab", "Bookmark it."), ("Reopen the last closed tab", "Add it to my reading list"), ("Go to the previous tab", "Print the page"), ("Open YouTube", "Make it full screen"),
                                ("Switch to the last tab", "and then close it"), ("Open the Louvre's website", "Bookmark the Louvre page"), ("Look up a banana bread recipe", "Print it")] {
            #expect(Understudy.isAboutWhatComes(second, after: first), "\(first) / \(second)")
        }
        for (first, second) in [("Open YouTube", "Close this tab"), ("Bring back the tab I just closed", "Print this page"), ("Look up the train prices to Lyon", "Check the weather in Paris"), ("Open YouTube", "Look up the weather in Oslo"),
                                ("Next tab", "Look up when the pool opens"), ("Open GitHub", "Find a hotel in Bergen for Saturday"), ("Print this page", "Open YouTube"), ("Look up the opening hours", "Look up how to print a poster")] {
            #expect(!Understudy.isAboutWhatComes(second, after: first), "\(first) / \(second)")
        }
    }

    @Test func onlyGoOn() {
        for g in ["Go on.", "Okay, continue please", "Please carry on with it.", "Do the rest", "Go on from where you stopped"] { #expect(Understudy.isGoOn(g), "\(g)") }
        for g in ["Go on YouTube", "Continue the crossword", "Go on with the garden plan", ""] { #expect(!Understudy.isGoOn(g), "\(g)") }
    }

    @Test func whyATaskWasNotTaken() {
        let late = "there is no such task to answer. Send the whole wish instead", full = "20 tasks are in line already"
        #expect(Understudy.isTooLate(late)); #expect(!Understudy.isFull(late)); #expect(Understudy.isFull(full)); #expect(!Understudy.isTooLate(full))
        for e in ["there is no such task to wait for", "goal is missing or longer than 2000 characters", ""] { #expect(!Understudy.isTooLate(e)); #expect(!Understudy.isFull(e)) }
    }
}
