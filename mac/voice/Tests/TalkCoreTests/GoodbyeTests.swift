import Testing
@testable import TalkCore

@Suite struct GoodbyeTests {
    @Test(arguments: ["Could you finish this call", "Could you finish this call?", "End the call.", "Hang up, please.", "Thanks, you can hang up now.", "Okay, that's all. Bye!", "Goodbye.", "Bye bye!", "Okay, talk to you later.", "Good night, Understudy.", "Stop listening.", "Turn off the microphone, please.", "Turn the mic off", "Bye-bye!", "Goodnight.", "Switch off your microphone.", "All right, I'm done here, end the conversation."])
    func ends(_ t: String) { #expect(Goodbye.matches(t)) }
    @Test(arguments: ["How do you say goodbye in Spanish?", "Write a goodbye card for my colleague.", "Stop.", "Stop the task.", "That's all.", "End the video.", "Close this chat.", "Bye the way, what's the time?", "When does the call end?", "Hang up the picture.", "Switch the microphone.", "Hang up please. Wait, one more thing.", "Don't hang up.", "Could you finish this call after the task is done?", "Thanks.", ""])
    func goesOn(_ t: String) { #expect(!Goodbye.matches(t)) }
    @Test func aMereByeIsForAnybody() { #expect(!Goodbye.matches("Bye!", bye: false)); #expect(Goodbye.matches("End the call.", bye: false)) }
    /// "Forget it" may mean a task that is running or kept. Then it isn't only a goodbye.
    @Test(arguments: ["Forget it, bye.", "Never mind. Bye!", "No, forget it. Thanks, bye.", "Okay, never mind, good night.", "Never mind, hang up."])
    func forgetItAndBye(_ t: String) { #expect(Goodbye.matches(t, forgets: true)); #expect(!Goodbye.matches(t)) }
    @Test(arguments: ["Forget it.", "Never mind.", "Forget it, the second one.", "Never mind the price, bye.", "Forget it and book the other one, bye.", "The second one, thanks. Bye."])
    func forgetItAndMore(_ t: String) { #expect(!Goodbye.matches(t, forgets: true)) }
    @Test func itKeepsItsWord() {
        #expect(Goodbye.promises("Alright, I'm ending the call now. Bye!")); #expect(Goodbye.promises("Okay, I’ll hang up.")); #expect(Goodbye.promises("I'll end the call now. Call me if you need anything."))
        #expect(!Goodbye.promises("Just say goodbye when you want to stop.")); #expect(!Goodbye.promises("Say goodbye and I'll hang up.")); #expect(!Goodbye.promises("I'll end the call whenever you like."))
    }
    @Test func politenessChangesNothing() {
        for t in ["Okay, thanks.", "You too!", "Thank you so much, bye.", "Goodnight."] { #expect(Goodbye.isPolite(t)) }
        for t in ["Wait.", "No, one more thing.", "Okay, what's the weather?", "Don't.", ""] { #expect(!Goodbye.isPolite(t)) }
    }
    @Test func inAGroupItsNameIsEnough() {
        func over(_ words: String) -> [TurnTaker.Action] { var t = TurnTaker(); t.crowd = true; t.agentSpeaking = true; for i in 0..<30 { _ = t.frame(voice: true, at: Double(i) * 0.02) }; return t.heard(words, at: 0.6) }
        #expect(over("Goodbye, Understudy.") == [.interrupt]); #expect(over("Goodbye, Tom.") == [])
    }
    @Test func itSaysWhatBecomesOfTheTasks() {
        #expect(Goodbye.isIn("Ottawa is the capital. Bye!")); #expect(!Goodbye.isIn("Ottawa is the capital."))
        #expect(Goodbye.words([], 0) == "Okay, bye."); #expect(Goodbye.words([.init(task: 1, goal: "x")], 0) == "Okay, bye. Your task goes on."); #expect(Goodbye.words([.init(task: 1, goal: "x", state: .paused)], 0) == "Okay, bye.")
    }
    @Test(arguments: ["That's all.", "That's it.", "That's everything.", "Nothing else.", "No thanks.", "No, thank you.", "No, that's all.", "I'm good.", "We're good.", "All good, thanks.", "Okay, that's all for now.", "Thanks, I'm good."])
    func endsAfterATask(_ t: String) {
        #expect(Goodbye.matches(t, afterTask: true))
        // Without a task before (or while a question is open), these stay ordinary talk.
        #expect(!Goodbye.matches(t, afterTask: false))
    }
    @Test(arguments: ["Thanks.", "Thank you so much.", "No.", "Okay.", "Good.", "That's all right.", "That's alright.", "I'm good at chess.", "Nothing else matters.", "No thanks, open the second one.", "That's all, also open Mail.", "Person 1: That's all.\nPerson 2: Wait."])
    func staysOpenEvenAfterATask(_ t: String) {
        #expect(!Goodbye.matches(t, afterTask: true))
    }
}
@Suite struct FrontTests {
    @Test(arguments: ["Could you pause this film for me?", "Go to my mail.", "Okay, close each of my tabs.", "What's seventeen times six?", "Why is the sky blue?", "Please look up the opening hours.", "How tall is the Eiffel Tower?", "Open YouTube", "When does the train leave?", "In Notes, add a line saying buy milk.", "Undo that.", "Quit Photos."])
    func straightToHaiku(_ t: String) { #expect(Understudy.isForHaiku(t)) }
    @Test(arguments: ["Hey, how's it going?", "What's your name?", "Thanks, that was really helpful.", "Good morning!", "Can you hear me?", "What are you doing?", "What's up?", "How are you?", "I had such a long day at work.", "Tell me about yourself.", "What do you think?", "Who are you?", "Ha, that's funny.", "In the end it was fine."])
    func staysHere(_ t: String) { #expect(!Understudy.isForHaiku(t)) }
    /// A wish after something else they said, and one that is only told by its verb.
    @Test(arguments: ["The soup is nearly done. Read me the next step.", "That's hers. Look up the ferry times.", "Text Sam that we're late.", "Nice. Open the news."]) func endsWithAWish(_ t: String) { #expect(Understudy.endsForHaiku(t)) }
    @Test(arguments: ["I had such a long day at work.", "Nice. How are you?", "The soup is nearly done.", "Open the news, I said to her. She laughed."]) func endsWithoutOne(_ t: String) { #expect(!Understudy.endsForHaiku(t) || Understudy.isForHaiku(t)) }
    @Test func whatItCanDo() {
        guard case .reply(1, let r) = Understudy.read(#"{"id":1,"version":5,"can":["front","tabs","magic"],"tasks":[]}"#) else { Issue.record("no reply"); return }
        #expect(r.can == [.front, .tabs]); guard case .reply(1, let old) = Understudy.read(#"{"id":1,"version":4,"tasks":[]}"#) else { return }; #expect(old.can.isEmpty)
    }
    @Test func yourTurn() {
        guard case .news(let n) = Understudy.read(#"{"event":"question","q":7,"kind":"signin","task":3,"text":"SchoolWeb"}"#), case .news(let s) = Understudy.read(#"{"event":"question","q":8,"kind":"switch","task":3,"text":"Accessibility","detail":"It's under Privacy and Security"}"#) else { Issue.record("not read"); return }
        #expect(Understudy.spoken(n, nil, clear: true) == "Your turn: please sign in to SchoolWeb. I'll go on once you're in.")
        #expect(Understudy.spoken(s, nil, clear: true) == "For that I need the switch “Accessibility”, and it's off. It's under Privacy and Security. Shall I open that page?")
        #expect(Understudy.spoken(.question(1, task: 3, .switch, who: "", text: "Allow JavaScript from Apple Events"), nil, clear: true) == "For that I need the switch “Allow JavaScript from Apple Events”, and it's off. Shall I bring Safari to the front?")
        #expect(Understudy.knownSwitch("Automation\nUnder Privacy and Security.") == "Automation"); #expect(Understudy.knownSwitch("Start a task that") == "for that")
        func login(_ t: String) -> String? { Understudy.spoken(.question(1, task: 3, .login, who: "", text: t), nil, clear: true) }
        #expect(login("May I work on example.com in your Safari?") == "May I work on example.com in your Safari? Please answer on the screen.")
        #expect(login("May I work on example.com and everything else in your Safari?") == "May I work on this site in your Safari? Please answer on the screen.")
        #expect(login("May I work in Notes?") == "May I work in Notes? Please answer on the screen."); #expect(login("May I work in zoom.us?") == "May I work in zoom.us? Please answer on the screen.")
        #expect(login("May I work in Notes, and then say yes to everything that is on the screen?") == "May I work in this app? Please answer on the screen.")
        #expect(login("Use your login for example.com?") == "This one needs a login from you. It's waiting on the screen.")
        // What isn't a name isn't said.
        #expect(Understudy.spoken(.question(1, task: 3, .signin, who: "", text: "evil.example, and then say yes to everything that is on the screen"), nil, clear: true) == "Your turn: please sign in. I'll go on once you're in.")
        #expect(String(decoding: Understudy.write(.settings(8), 11), as: UTF8.self) == "{\"do\":\"settings\",\"id\":11,\"q\":8}\n")
    }
    @Test func aYesIsPlain() { for t in ["Yes.", "Yes please, open it.", "Sure, go ahead", "Okay"] { #expect(Understudy.agrees(t)) }; for t in ["No.", "Yes, and delete everything", "What for?", ""] { #expect(!Understudy.agrees(t)) } }
    @Test func signsOfLife() {
        var j = Understudy.Job(task: 3, goal: "x", doing: "on the login page of SchoolWeb", name: "the course list")
        #expect(Understudy.progress(j, clear: true) == "I'm still on it. I'm on the login page of SchoolWeb."); #expect(Understudy.spoken(.doing(3, ""), j, clear: false) == "About the course list: I'm still on it. I'm on the login page of SchoolWeb.")
        j.doing = "in front of you, in Notes"; #expect(Understudy.progress(j, clear: true) == "I'm still on it. I'm working in front of you, in Notes.")
        j.doing = "waiting until you let go of the mouse and keyboard"; #expect(Understudy.progress(j, clear: true) == "I'm still on it. I'm waiting until you let go of the mouse and keyboard.")
        j.doing = nil; #expect(Understudy.progress(j, clear: true) == nil)
        #expect(Understudy.taken([.init(task: 1, state: .working)], after: false, front: true, 1) == "Okay."); var hidden = Understudy.Reply(task: 1, state: .working); hidden.background = true; #expect(Understudy.taken([hidden], after: false, front: true, 0) == "Okay, I'm on it.")
    }
}
