import Testing
@testable import TalkCore

/// What goes to Understudy in their own words, without asking a model.
@Suite struct PlainTaskTests {
    @Test func opensWhatEverybodyKnows() {
        for (said, name) in [("Open YouTube.", "YouTube"), ("Go to my mail", "your mail"), ("Hey, can you open Reddit for me, please?", "Reddit"), ("Go to example.com.", "example.com"), ("Open the news.", "the news"), ("Talk Back, open the Spotify app.", "Spotify")] {
            let p = PlainTask(said); #expect(p?.opens == true, "\(said)"); #expect(p?.name == name, "\(said)")
        }
        #expect(PlainTask("Talk Back, open the Spotify app.")?.goal == "open the Spotify app.")
    }
    @Test func looksThingsUp() {
        for (said, name) in [("Look up the train prices to Lyon.", "the train prices"), ("Find me a good recipe for banana bread without eggs.", "the recipe"), ("Search YouTube for cat videos.", "the cat videos"), ("Look for a strap that fits my watch.", "the strap"),
                             ("Look up who is the president of France.", ""), ("Play the newest video by Sam.", "the newest video"), ("Make this text bigger.", "")] {
            let p = PlainTask(said); #expect(p?.goal == said, "\(said)"); #expect(p?.name == name, "\(said)"); #expect(p?.opens == false, "\(said)")
        }
    }
    /// Several things, something said before, a file of theirs, a time, a "wait", or half a sentence: that is for the model.
    @Test func leavesEverythingElseToTheModel() {
        for said in ["Open YouTube and pause the music.", "Open the news, add milk to my list.", "Open it.", "Open that again.", "Open my castle place.", "Open the budget spreadsheet.", "Open YouTube later.", "Open YouTube in the background.", "Don't open YouTube.", "Open YouTube. No, wait.",
                     "Look up the weather in Lyon tomorrow.", "Look up the trains when you're done with that.", "Look for a hotel in", "Look up the opening hours", "Check the status.", "Find his newest album.", "Find the invoice from Garmin.", "Look for the contract with Telekom.", "Find the notes for my car.", "Get me two tickets for the Coldplay concert.", "Look up the", "Open the Carmen store page.", "Find my essay.", "Find something fun.", "Find out who that is.", "Look it up.", "Close YouTube.", "Send Anna a message.", "What's the weather?", "I was going to open YouTube.",
                     "Open YouTube if it's not open.", "Actually, open Reddit instead.", "Stop looking up the weather.", "Search for the one that is cheaper.", "Check my mail.", ""] { #expect(PlainTask(said) == nil, "\(said)") }
    }
    @Test func tellsARequestFromTalk() {
        for said in ["Rename this page to Summer plans.", "Could you write a note that says call Anna?", "Open the Carmen store page.", "Please play some jazz."] { #expect(PlainTask.isRequest(said, alone: false), "\(said)") }
        for said in ["What's on my list?", "Where are you doing that?", "Actually, open Reddit.", "No, wait.", "Do everything on my list now.", "Make a note of it.", "And don't open it.", "To Berlin."] { #expect(!PlainTask.isRequest(said, alone: false), "\(said)") }
        for said in ["Pause the hotel search.", "Put the train search on hold.", "Show me what you found.", "Check the status."] { #expect(!PlainTask.isRequest(said, alone: false), "\(said)") }
        for (said, n) in [("Open the news, and look up the weather.", 2), ("Open the news, add milk to my list and look up the weather.", 3), ("Open the news. Then open YouTube.", 2), ("Go to the library website and log in.", 1), ("Open the Carmen store page.", 1)] { #expect(PlainTask.pieces(said) == n, "\(said)") }
    }
    /// Right after talk about something else, only what names its own thing is clear by itself.
    @Test func standsAlone() {
        for said in ["Look up the train prices to Berlin.", "Open YouTube.", "Look up the weather in Lyon.", "Make this text bigger."] { #expect(PlainTask(said)?.standsAlone == true, "\(said)") }
        for said in ["Find a hotel near the station.", "Look for a cheaper hotel in Lyon.", "Search for cat videos."] { #expect(PlainTask(said)?.standsAlone == false, "\(said)") }
    }
    @Test func getsReadyWithoutSayingSo() {
        #expect(String(decoding: Understudy.write(.maybe("Look up the train prices to Lyon."), 9), as: UTF8.self) == "{\"do\":\"maybe\",\"goal\":\"Look up the train prices to Lyon.\",\"id\":9}\n")
    }
    @Test func namesStayWhole() {
        #expect(PlainTask("Play Sam B's newest video.")?.goal == "Play Sam B's newest video.")
        #expect(PlainTask("Look up Sam 2 on Wikipedia.")?.goal == "Look up Sam 2 on Wikipedia.")
    }
}
