import Foundation
import Testing
@testable import TalkCore

@Suite struct SecondReadingTests {
    private func plain(_ a: String, _ b: String) -> String { SecondReading.best(a, b, asked: false) }
    private func asked(_ a: String, _ b: String) -> String { SecondReading.best(a, b, asked: true) }

    @Test func hearsNamesBetter() {
        #expect(plain("Find a hotel in Rova Neemy.", "Find a hotel in Rovaniemi.") == "Find a hotel in Rovaniemi.")
        // The same words: what is being worked on already goes on.
        #expect(plain("open youtube", "Open YouTube.") == "open youtube")
        // Two more words are always allowed.
        #expect(plain("Open Tube.", "Please open the Tube.") == "Please open the Tube.")
    }

    @Test func withoutASecondReadingTheFirstOneCounts() {
        for asks in [false, true] { for none in ["", "…", " "] { #expect(SecondReading.best("Open the map of Oslo.", none, asked: asks) == "Open the map of Oslo.") } }
    }

    @Test func whatIsMuchLongerIsOtherPeoplesTalk() {
        #expect(plain("Open the map.", "Open the map and then she went home.") == "Open the map.")
        let ten = "one two three four five six seven eight nine ten"
        #expect(plain(ten, ten + " eleven twelve thirteen") == ten + " eleven twelve thirteen")
        #expect(plain(ten, ten + " eleven twelve thirteen fourteen") == ten)
    }

    @Test func nothingBecomesEasierToAllow() {
        // While something waits for a yes, the second reading is never what counts.
        for (a, b) in [("Yet.", "Yes."), ("Oh.", "Okay."), ("Guess the first one.", "Yes, the first one."), ("Go forward.", "Go for it."), ("Send it to Tim.", "Send it to Kim."), ("", "Yes.")] { #expect(asked(a, b) == a) }
        // Nor what is in it next to a no.
        #expect(asked("Hm, in a second.", "No, the second one.") == "Hm, in a second. No.")
        #expect(asked("Yes.", "No, yes, do it.") == "No.")
        #expect(asked("Yes.", "Yes, please.") == "Yes.")
    }

    @Test func aNoInEitherReadingCounts() {
        for no in ["No.", "Nope.", "Don't.", "Never mind.", "Forget it.", "Not that one."] {
            #expect(asked("Go.", no) == "No."); #expect(KeepListening.isOnlyANo(asked("Go.", no)))
            for asks in [false, true] { #expect(SecondReading.best(no, "Go.", asked: asks) == no) }
        }
        for stop in ["Stop.", "Cancel.", "Wait."] {
            #expect(asked("Top.", stop) == stop); #expect(plain("Top.", stop) == stop)
            for asks in [false, true] { #expect(SecondReading.best(stop, "Top.", asked: asks) == stop) }
        }
        #expect(asked("Go, top.", "No, stop.") == "No, stop.")
        #expect(asked("No, top.", "No, stop.") == "No, stop.")
        // Also in what is much longer, but nothing else of it.
        #expect(plain("Open the map.", "Open the map. No, wait, she said open the door.") == "Open the map. No, wait.")
        #expect(asked("Yes.", "Yes, and he said no, it's not here.") == "No.")
        #expect(plain("", "No, then we went down to the harbour.") == "No.")
        // The first one has a stop and the second one a no.
        #expect(plain("Stop the music.", "No the music.") == "Stop the music. No.")
        #expect(plain("No, stop the music.", "No, start the music.") == "No, stop the music.")
    }

    /// A whole request stays one while something waits for a yes, and doesn't stop the task that is running.
    @Test func aRequestIsNotOnlyANo() {
        #expect(asked("Top songs of 2020.", "Stop songs of 2020.") == "Top songs of 2020. Stop.")
        #expect(Understudy.quick(asked("Top songs of 2020.", "Stop songs of 2020."), tasks: 1) == nil)
        #expect(asked("Now look up trains to Oslo", "No, look up trains to Oslo.") == "Now look up trains to Oslo. No.")
        // Whatever could be a yes is gone, however long it is.
        for yes in ["Yes, the first one.", "Go for it, please.", "Send it to Tim.", "The second one.", "Of course, book the hotel."] { #expect(asked(yes, "No, " + yes) == "No.") }
        // And nothing that is decided without a model takes the rest for a yes.
        let plan = [Files.Found("/made/up/Letters/garden plan.pdf")]
        for first in ["Yes.", "Okay, go ahead.", "Garden plan.", "The garden plan, please.", "Open settings.", "Start.", "Do it.", "Mm-hm, letters."] { for no in ["No.", "Don't.", "Stop.", "Cancel that.", "Wait, not yet."] {
            let got = asked(first, no); #expect(!Understudy.agrees(got)); #expect(Understudy.quick(got, tasks: 0, held: 1) != .go)
            switch Files.answer(got, plan) { case .this, .which: Issue.record("\(first) and \(no) became \(got)"); default: break }
        } }
    }

    /// "Garmin?", after "Carmen". A mere no means "the way you heard it" there, and then the task goes out.
    @Test func correctingANameIsNotAMereNo() {
        let doubt = SoundsAlike(heard: "Carmen", name: "Garmin")
        #expect(doubt.answer("I meant Polar.") == .other(not: true)); #expect(doubt.answer(asked("I meant Polar.", "No, I meant Polar.")) == .other(not: true))
        #expect(asked("Nevermind.", "Never mind.") == "Nevermind."); #expect(doubt.answer(asked("Nevermind.", "Never mind.")) == .drop)
    }

    /// Among several people the call by name decides whether it was meant.
    @Test func theCallByNameIsKept() {
        #expect(plain("Talk Back, how far is Oslo?", "Chalk bag, how far is Oslo?") == "Talk Back, how far is Oslo?")
        #expect(plain("Talk Back, find Rova Neemy.", "Talk Back, find Rovaniemi.") == "Talk Back, find Rovaniemi.")
        #expect(plain("Chalk bag, how far is Oslo?", "Talk Back, how far is Oslo?") == "Talk Back, how far is Oslo?")
        #expect(plain("Talk Back, top it.", "Chalk bag, stop it.") == "Talk Back, top it. Stop.")
    }

    @Test func aReplyDoesNotWaitForLong() async {
        let slow = Task { () -> String in try? await Task.sleep(for: .seconds(30)); return "Yes." }, began = Date()
        #expect(await SecondReading.inTime(slow, by: Date().addingTimeInterval(0.1)) == nil)
        #expect(Date().timeIntervalSince(began) < 20); #expect(!slow.isCancelled); slow.cancel()
        #expect(await SecondReading.inTime(Task { "Oslo" }, by: Date().addingTimeInterval(5)) == "Oslo")
        #expect(SecondReading.limit <= 0.6)
    }

    @Test func withoutItsFileThereIsNone() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), folder = home.appending(path: "Library/Application Support/Understudy/Models"), file = folder.appending(path: "cohere-transcribe-2.0-Q8_0.gguf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: home) }
        #expect(SecondReading.file(in: home) == nil)
        // Half a download. (No space is used on the disk.)
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil)); let h = try FileHandle(forWritingTo: file); try h.truncate(atOffset: 1_000_000)
        #expect(SecondReading.file(in: home) == nil)
        try h.truncate(atOffset: 2_352_361_856); try h.close()
        #expect(SecondReading.file(in: home)?.lastPathComponent == file.lastPathComponent)
    }
}
