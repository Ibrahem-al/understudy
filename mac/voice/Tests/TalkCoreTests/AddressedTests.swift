import Testing
@testable import TalkCore

@Suite struct AddressedTests {
    @Test(arguments: ["Talk Back, what's the time?", "Hey Talk Back can you help", "talkback add eggs to the list", "Hang on. Talk Back, stop.", "So what do you think, Talk Back?", "Okay, talk bag, tell us a joke", "um talk back who won"])
    func callingIt(_ t: String) { #expect(Addressed.called(t) == true) }
    @Test(arguments: ["Talk Back is pretty good, isn't it?", "I asked Talk Back that yesterday.", "Talk Back said it was twelve.", "Did you turn Talk Back off?", "Talk Back's voice is nice"])
    func talkingAboutIt(_ t: String) { #expect(Addressed.called(t) == false) }
    // Its name inside Understudy.
    @Test(arguments: ["Understudy, what's the time?", "Hey Understudy, can you help", "What do you think, under study?", "Thanks, Understudy."]) func callingItUnderstudy(_ t: String) { #expect(Addressed.called(t) == true) }
    @Test(arguments: ["Understudy is pretty good, isn't it?", "I asked Understudy that yesterday."]) func talkingAboutUnderstudy(_ t: String) { #expect(Addressed.called(t) == false) }
    @Test(arguments: ["We understood each other.", "I'm under pressure to study."]) func notItsName(_ t: String) { #expect(Addressed.called(t) == nil) }
    @Test(arguments: ["Good morning, Talk Back.", "Morning Talk Back!", "Okay, good night Talk Back", "Bye, Talk Back."]) func greetingIt(_ t: String) { #expect(Addressed.called(t) == true) }
    @Test(arguments: ["Hey computer, how far is the moon?", "What's that in euros, assistant?", "Okay speaker, stop."]) func calledByWhatItIs(_ t: String) { #expect(Addressed.called(t) == true) }
    @Test(arguments: ["Did you fix the computer?", "My assistant quit.", "Turn the speaker down.", "I bought a phone, a lamp and a computer."]) func onlyAThing(_ t: String) { #expect(Addressed.called(t) == nil) }
    // Only what could be a question or a wish for it is shown to the online model, if that's switched on.
    @Test(arguments: ["Did you lock the door?", "Tell us a story", "And now play something else.", "Okay, look up the train times.", "How tall is the Eiffel Tower", "I wonder what that costs"]) func mayBeForIt(_ t: String) {
        #expect(Addressed.mayBe([.init(who: "Person 1", text: "We're home."), .init(who: "Person 2", text: t)]))
    }
    @Test(arguments: ["I'm so tired today.", "Mum called this morning.", "Anna, your keys are on the table.", "Yeah, fine with me."]) func staysOnTheMac(_ t: String) {
        #expect(!Addressed.mayBe([.init(who: "Person 1", text: "We're home."), .init(who: "Person 2", text: t)]))
        #expect(Addressed.mayBe([.init(who: Addressed.agent, text: "It's nine."), .init(who: "Person 2", text: t)]))
    }
    @Test(arguments: ["What's the time?", "Don't talk behind my back", "We can talk when I'm back"]) func notNamed(_ t: String) { #expect(Addressed.called(t) == nil) }

    @Test(arguments: ["What about whales?", "And in Korean?", "Another one, please.", "Why?", "Okay, how about Spain?"]) func goingOn(_ t: String) { #expect(Addressed.goesOn(t)) }
    @Test(arguments: ["What about you, Tom?", "And did you eat?", "Another one of those days.", "Why did he leave?", "And then we went home."]) func notGoingOn(_ t: String) { #expect(!Addressed.goesOn(t)) }

    @Test func whatTheModelGets() {
        let a = Addressed.Said(who: Addressed.agent, text: String(repeating: "word ", count: 60) + "the end."), b = Addressed.Said(who: "Person 2", text: "Who's in it?"), c = Addressed.Said(who: "Person 1", text: "Nice.")
        let after = Addressed.questions([c, c, c, a, b]), alone = Addressed.questions([a, c, b])
        #expect(after.count == 1 && after[0].plain && after[0].talk.hasPrefix("Person 1: Nice.") && after[0].talk.hasSuffix("the end.\nPerson 2: Who's in it?") && after[0].talk.count < 280)
        // It has to agree with itself in two ways when it hasn't just spoken.
        #expect(alone.map(\.plain) == [false, true] && alone[0].talk == alone[1].talk && alone[0].examples.allSatisfy { !$0.talk.contains(" | ") })
    }
    @Test func whereEverybodyTalks() {
        var w = WhoTalks(); w.update(judged: 9_000, lastMinute: [.init(0, 4_000, 0), .init(3_500, 5_000, 1), .init(6_000, 7_000, 0)])
        #expect(w.talk(from: 48_000, to: 104_000) == [0: [0..<16_000, 48_000..<56_000], 1: [8_000..<32_000]])
        #expect(w.talk(from: 160_000, to: 170_000).isEmpty)
    }
    @Test func aloneKeepsWhatNobodyElseCovers() {
        var w = WhoTalks(); w.update(judged: 9_000, lastMinute: [.init(0, 4_000, 0), .init(1_000, 1_500, 1), .init(3_000, 3_200, 1), .init(6_000, 7_000, 1)])
        #expect(w.alone(0, from: 0, to: 5_000) == [0..<900, 1_600..<2_900, 3_300..<4_000])
    }

    /// Videos begin with one, and it makes nobody one of those who talk with it.
    @Test func knowsAMereGreeting() {
        for t in ["Welcome back.", "Hey guys, welcome back!", "Hello everyone", "Good morning", "Hi there", "Hey, what's up guys", "Welcome to the show."] { #expect(Addressed.isGreeting(t), "\(t)") }
        for t in ["Hello, how long does it take?", "The second one.", "Good morning, open my mail", "Hey, make it Saturday", ""] { #expect(!Addressed.isGreeting(t), "\(t)") }
    }
}
