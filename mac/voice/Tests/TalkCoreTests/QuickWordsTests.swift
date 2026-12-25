import Testing
@testable import TalkCore

@Suite struct QuickWordsTests {
    @Test func understudyKnowsThese() {
        for (say, goal, name) in [("Pause the music.", "Pause the music.", "the music"), ("Can you stop the video please?", "Can you stop the video please?", "the video"), ("Hey Understudy, next song", "next song", "the song"),
                                  ("Skip this track, Talk Back.", "Skip this track.", "the track"), ("Next song, please.", "Next song.", "the song"), ("Pause the music, thank you", "Pause the music", "the music"), ("Pause YouTube", "Pause YouTube", "the player")] {
            let w = QuickWords.wish(say); #expect(w?.goal == goal && w?.name == name && w?.needs == .media && w?.bare == false, "\(say)")
        }
        for tabs in ["Next tab.", "Close all my tabs", "Okay, close this tab.", "Understudy, go back to the last tab"] { let w = QuickWords.wish(tabs); #expect(w?.needs == .tabs && w?.bare == false, "\(tabs)") }
    }
    /// They can mean something else.
    @Test func withoutSayingWhat() {
        for (say, pauses) in [("Pause.", true), ("Pause it now", true), ("Next one", false), ("Play it", false), ("Skip", false)] { let w = QuickWords.wish(say); #expect(w?.bare == true && w?.pauses == pauses, "\(say)") }
    }
    @Test func notThese() {
        for s in ["", "Hold it.", "Hold that", "Stop.", "Continue.", "Pause the music and open the news.", "Play something by Sam", "Play YouTube", "Close the news", "Look up the next song contest", "Next tab\nand then", "Is the music paused?", "Resume"] { #expect(QuickWords.wish(s) == nil, "\(s)") }
    }
}
