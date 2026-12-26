import Testing
@testable import TalkCore

@Suite struct SoundsAlikeTests {
    private func name(_ request: String, _ recent: String...) -> String? { SoundsAlike.doubt(request, recent: recent)?.name }

    @Test func aNameFromTheirLastTasks() {
        #expect(name("open the Carmen store and look for a strap that fits my watch", "sync my garmin watch", "find the Garmin manual") == "Garmin")
        #expect(name("Carmen store and look for a strap", "sync my Garmin watch") == "Garmin")
        #expect(name("Look up flights to Merlin", "Book a hotel in Berlin") == "Berlin")
        #expect(name("What are Carmen's opening hours?", "Call Garmin's support") == "Garmin")
        // What they typed twice counts for more than what was misheard once.
        #expect(name("Call Carmen again", "go to Carmen support", "sync my garmin watch", "garmin login") == "Garmin")
    }
    @Test func nothingToAsk() {
        #expect(name("Look up the train prices to Lyon", "sync my Garmin watch") == nil)
        // It is in there already, or was used just as often.
        #expect(name("Is Garmin better than Carmen?", "sync my Garmin watch") == nil)
        #expect(name("Call Carmen again", "Call Carmen", "sync my Garmin watch") == nil)
        #expect(name("Go to Garmin support", "Go to Garmin support") == nil)
        // Ordinary words.
        #expect(name("Find the latest version of the app", "sync my Garmin watch") == nil)
        #expect(name("What kind of bird is a merlin?", "Book a hotel in Berlin") == nil)
        #expect(name("Compare the prices", "look for prizes in the game") == nil)
        #expect(name("Remind me on Monday", "Remind me on Sunday") == nil)
        // Sounds the same, so a question wouldn't help, or was a slip of the finger.
        #expect(name("Open YouTube", "open yotube") == nil); #expect(name("Open YouTube", "open youtune") == nil)
        #expect(name("Open Instagram", "open instagrma") == nil); #expect(name("Open GitHub", "open gitjub") == nil)
        #expect(name("Open Dallas news", "Open Dulles airport") == nil)
        #expect(name("", "x") == nil); #expect(name("Call Carmen") == nil)
    }
    @Test func onlyWhatDecidesWhereItGoes() {
        for ask in ["Open Carmen support", "Text Carmen that I'm late", "Look up flights with Carmen", "Send a message to Carmen", "Open Safari and search for Carmen", "Find the mail that Carmen sent me", "Put on Carmen"] { #expect(name(ask, "sync my Garmin watch") == "Garmin", "\(ask)") }
        // It is only written down, where they can see it.
        for write in ["Add a strap from Carmen to my shopping list", "Remind me to call Carmen", "Send Dana a message that Carmen is late", "Open Notes and write down Carmen strap", "Put Carmen on my list", "Tell Dana: Carmen called"] { #expect(name(write, "sync my Garmin watch") == nil, "\(write)") }
    }
    @Test func aNameOnceConfirmed() {
        let d = SoundsAlike(heard: "Carmen", name: "Garmin"), before = ["Open the Garmin store and look for a strap that fits my watch"]
        #expect(d.fits("Now find me the Carmen strap in blue", before)); #expect(d.fits("Is my Carmen watch waterproof?", before))
        // About something else. The word may be right this time.
        #expect(!d.fits("Play the opera Carmen", before)); #expect(!d.fits("Open the Carmen website", before)); #expect(!d.fits("Find a strap", ["Find a strap"]))
    }
    @Test func answers() {
        let d = SoundsAlike(heard: "Carmen", name: "Garmin")
        for yes in ["Yes.", "Yeah", "Garmin.", "Yes, Garmin.", "Yes, Carmen.", "I said Garmin", "That's right", "Correct."] { #expect(d.answer(yes) == .yes(more: ""), "\(yes)") }
        #expect(d.answer("Yes, and only the blue ones.") == .yes(more: "and only the blue ones."))
        for no in ["No.", "No, Carmen.", "No, I said Carmen", "Nope"] { #expect(d.answer(no) == .no, "\(no)") }
        #expect(d.answer("Carmen.") == .unclear); #expect(d.answer("I said Carmen") == .unclear)
        #expect(d.answer("Never mind.") == .drop); #expect(d.answer("Cancel that") == .drop)
        #expect(d.answer("No, Polar") == .other(not: true)); #expect(d.answer("No, not Carmen, Garmin") == .other(not: true)); #expect(d.answer("I meant Polar") == .other(not: true))
        for gone in ["Okay, forget it.", "Okay, never mind.", "Never mind the Garmin", "Oh, just leave it", "Forget it, thanks."] { #expect(d.answer(gone) == .drop, "\(gone)") }
        #expect(d.answer("Yes, and leave the old one open") == .yes(more: "and leave the old one open"))
        // They don't want it any more, and say something else with it.
        for gone in ["Never mind, just open my mail.", "Okay, forget that and look up the weather", "Leave that and open the news"] { #expect(d.answer(gone) == .other(not: true), "\(gone)") }
        #expect(d.answer("What time is it?") == .other(not: false)); #expect(d.answer("") == .other(not: false))
        #expect(d.spelled == "Garmin, with a G?"); #expect(SoundsAlike(heard: "x", name: "Lyon").spelled == "Lyon, with an L?")
    }
    @Test func putRight() {
        let d = SoundsAlike(heard: "Carmen", name: "Garmin")
        #expect(d.corrected("go to Carmen support, carmen's page") == "go to Garmin support, Garmin's page"); #expect(d.corrected("Carmens") == "Carmens")
    }
}

@Suite struct TypingAndCutOffTests {
    private let job = Understudy.Job(task: 13, goal: "g", name: "Garmin support")
    @Test func messages() {
        #expect(Understudy.read(#"{"event":"typing","call":7}"#) == .news(.typing(7))); #expect(Understudy.read(#"{"event":"quiet","call":7}"#) == .news(.quiet(7)))
        #expect(String(decoding: Understudy.write(.hello, 1), as: UTF8.self) == "{\"can\":[\"rest\",\"typing\",\"maybe\",\"quiet\",\"micOff\"],\"do\":\"hello\",\"id\":1,\"version\":5}\n")
        guard case .reply(1, let r) = Understudy.read(#"{"id":1,"version":5,"can":["front","rest"],"tasks":[],"recent":["call Garmin",7,"open the news"]}"#) else { Issue.record("no reply"); return }
        #expect(r.recent == ["call Garmin", "open the news"] && r.can == [.front, .rest])
    }
    @Test func inAFewWords() {
        let long = "I can't reach anyone for you yet, because the shop is closed on Thursdays."
        #expect(Understudy.brief(.done(task: 13, state: "failed", goal: "g", answer: long), job, clear: false) == "About the Garmin support: That isn't done. It says why on the screen.")
        #expect(Understudy.brief(.done(task: 13, state: "done", goal: "g", answer: long), job, clear: true) == "That's done. It's on the screen.")
        #expect(Understudy.brief(.done(task: 13, state: "done", goal: "g", answer: "29 euros."), job, clear: true) == "29 euros.")
        #expect(Understudy.brief(.question(7, task: 13, .approve, who: "Understudy", text: "May I look through the tabs you have open?"), job, clear: true) == "I need your okay, on the screen.")
        #expect(Understudy.brief(.question(7, task: nil, .screen, who: "Claude Code", text: ""), nil, clear: true) == "Claude Code needs you, on the screen.")
        #expect(Understudy.brief(.started(13), job, clear: true) == nil)
    }
}
