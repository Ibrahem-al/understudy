import Foundation
import Synchronization
import Testing
import TalkCore
@testable import TalkBack

private actor Answers: ConversationBrain {
    var questions: [(String, [Turn], Errands?)] = []
    let takesTasks: Bool
    init(tasks: Bool = true) { takesTasks = tasks }
    func limited(_ l: String?) {}
    func prepare(_ history: [Turn], several: Bool, tasks: Bool) {}
    func isMeant(_ talk: [Addressed.Said]) async -> (Bool, sure: Bool) { (true, true) }
    func isWorthTrying(_ talk: [Addressed.Said]) -> Bool { false }
    func retell(_ goal: String, _ answer: String, begins: @Sendable (String) async -> Void) async -> String? { nil }
    func reply(to user: String, newest: String?, answer: String?, history: [Turn], several: Bool, owed: Bool, older: Bool, trial: Trial?, errands: Errands?, _ emit: @escaping @Sendable (Brain.Event) -> Void) async throws {
        questions.append((user, history, errands))
        emit(.text("Should I look for a boat tour?"))
    }
}

/// Says and hands over what a test has written down for it, and keeps what it was asked.
private actor Script: ConversationBrain {
    typealias Play = @Sendable (_ user: String, _ emit: @Sendable (Brain.Event) -> Void) async -> Void
    var asked: [(user: String, history: [Turn], errands: Errands?)] = []
    private let play: Play
    init(_ play: @escaping Play) { self.play = play }
    let takesTasks = true
    func limited(_ l: String?) {}
    func prepare(_ history: [Turn], several: Bool, tasks: Bool) {}
    func isMeant(_ talk: [Addressed.Said]) async -> (Bool, sure: Bool) { (true, true) }
    func isWorthTrying(_ talk: [Addressed.Said]) -> Bool { false }
    func retell(_ goal: String, _ answer: String, begins: @Sendable (String) async -> Void) async -> String? { nil }
    func reply(to user: String, newest: String?, answer: String?, history: [Turn], several: Bool, owed: Bool, older: Bool, trial: Trial?, errands: Errands?, _ emit: @escaping @Sendable (Brain.Event) -> Void) async throws {
        asked.append((user, history, errands))
        await play(user, emit)
    }
}
/// What was handed over to Understudy. Each task gets the next number and goes on until the test says that it is over.
private final class Tasks: Sendable {
    private let orders = Mutex([Understudy.Order]()), jobs = Mutex([Understudy.Job]())
    var all: [Understudy.Order] { orders.withLock { $0 } }
    var started: [Understudy.Order] { all.filter { if case .task = $0 { true } else { false } } }
    /// What it says when it is asked how everything stands.
    func knows(_ j: [Understudy.Job]) { jobs.withLock { $0 = j } }
    var desk: TaskDesk {
        TaskDesk(ask: { [self] order in
            orders.withLock { $0.append(order) }
            switch order {
            case .task: return .init(task: 100 + started.count, state: .working)
            case .status: var r = Understudy.Reply(); r.jobs = jobs.withLock { $0 }; return r
            default: return .init()
            }
        }, warm: {})
    }
}
/// Waits for something that happens in a moment.
private func eventually(_ what: Comment, _ f: () async -> Bool) async throws {
    for _ in 0..<600 { if await f() { return }; try await Task.sleep(for: .milliseconds(5)) }
    Issue.record("never happened: \(what)")
}

private actor Speech: ConversationMouth {
    var said = "", isHeld = false
    var finished = false
    func finish() { finished = true }
    var done: Bool { finished || said.isEmpty }
    var hasSound: Bool { !done }
    var audible: Bool { hasSound && !isHeld }
    var secondsLeft: Double { audible ? 0.8 : 0 }
    var heard: String { "" } // Sound has begun but the first word is incomplete.
    func begin(held: Bool) { stop(); isHeld = held }
    func say(_ text: String) { said += text }
    func hold() { isHeld = true }
    func release() { isHeld = false }
    func stop() { said = ""; isHeld = false; finished = false }
    func mute() { stop() }
    func drop(_ filler: String) -> Bool { false }
}
/// Speaks everything at once, so that a reply comes to its end.
private actor Quickly: ConversationMouth {
    var said = "", isHeld = false
    var done: Bool { !isHeld }
    var hasSound: Bool { !said.isEmpty }
    var audible: Bool { hasSound && !isHeld }
    var secondsLeft: Double { 0 }
    var heard: String { said }
    func begin(held: Bool) { said = ""; isHeld = held }
    func say(_ text: String) { said += (said.isEmpty ? "" : " ") + text }
    func hold() { isHeld = true }
    func release() { isHeld = false }
    func stop() { said = ""; isHeld = false }
    func mute() { stop() }
    func drop(_ filler: String) -> Bool { false }
}
/// Two files that sound alike, in a folder of their own that goes when the tests are over.
private let cottages: String = {
    let home = NSTemporaryDirectory() + "talk-\(getpid())"
    try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    for (n, name) in ["Cottage Garden.rbxl", "Cottage Roof.rbxl"].enumerated() {
        FileManager.default.createFile(atPath: home + "/" + name, contents: Data("x".utf8), attributes: [.modificationDate: Date(timeIntervalSince1970: Double(2_000 - n * 1_000))])
    }
    setenv("TALK_FILES", home, 1)
    atexit { try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "talk-\(getpid())") }
    return home
}()
private final class Silent: Loudspeaker {
    func play(_ samples: [Float]) {}
    func volume(_ v: Float) {}
    func silence() {}
    let played = 0
}

@Suite struct ConversationTests {
    @Test(arguments: [true, false]) func onlyTypingWaitsForTheNextTask(typing: Bool) async {
        let over = Mutex(false)
        let c = Conversation(ears: Ears(), brain: Answers(), mouth: Speech(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) {
            if case .over = $0 { over.withLock { $0 = true } }
        }
        await c.use(TaskDesk(ask: { _ in .init() }, warm: {}))
        await c.heard(.here(version: 5, [.init(task: 12, goal: "Open the news")], can: [.front, .rest]))
        if typing { await c.typing() } else { await c.rest() }
        await c.idle(10)
        #expect(!over.withLock { $0 })
        await c.heard(.done(task: 12, state: "done", goal: "Open the news", answer: "It’s open.", shown: .opened))
        await c.idle(9)
        #expect(over.withLock { $0 } == !typing)
        await c.quit()
    }

    /// The shortcut while thinking turns off only the microphone. Typing also dismisses the answer.
    @Test(arguments: [true, false]) func aPendingAnswerWithTheMicrophoneOff(typing: Bool) async throws {
        let (wait, ready) = AsyncStream.makeStream(of: Void.self), events = Mutex([String]())
        let brain = Script { _, emit in
            for await _ in wait {}
            emit(.text("About four hundred metres."))
        }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) {
            switch $0 {
            case .rest: events.withLock { $0.append("off") }
            case .dropped: events.withLock { $0.append("dropped") }
            case .agent(let words, _): events.withLock { $0.append(words) }
            case .over: events.withLock { $0.append("over") }
            default: break
            }
        }
        await c.use(Tasks().desk)
        await c.heard(.here(version: 5, [], can: [.front, .rest]))
        await c.act(.commit("How deep is the lake?"))
        if typing { await c.typing() } else { await c.rest(keepsReply: true) }
        #expect(await c.isResting)
        ready.finish()
        try await eventually("the answer is spoken or dismissed") { await c.idle(0); return events.withLock { $0.count >= 2 } }
        await c.idle(9)
        #expect(events.withLock { $0 } == (typing ? ["off", "dropped"] : ["off", "About four hundred metres.", "over"]))
        await c.quit()
    }

    @Test(arguments: [true, false]) func stopDuringSpeechOrWorkDoesNotTouchThePlayer(speaking: Bool) async {
        let speech = Speech()
        let c = Conversation(ears: Ears(), brain: Answers(), mouth: speech, speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(TaskDesk(ask: { order in
            if order == .playing { Issue.record("checked the player while busy") }
            if case .task = order { Issue.record("started a media task while busy") }
            return .init()
        }, warm: {}))
        await c.heard(.here(version: 5, speaking ? [] : [.init(task: 2, goal: "Find a train")], can: [.front, .media]))
        if speaking {
            await c.heard(.done(task: 1, state: "done", goal: "Find Sam", answer: "Which Sam?"))
            await c.hear([])
            #expect(await speech.audible)
            await c.act(.began)
            await c.act(.interrupt)
        }
        await c.act(.commit("Stop."))
        await c.quit()
    }

    @Test(arguments: [true, false]) func bareStopPausesOnlyPlayingMedia(playing: Bool) async throws {
        let orders = Mutex([Understudy.Order]())
        let c = Conversation(ears: Ears(), brain: Answers(), mouth: Speech(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(TaskDesk(ask: { order in
            if case .task = order { orders.withLock { $0.append(order) }; return .init(task: 2, state: .working) }
            #expect(order == .playing)
            #expect(String(decoding: Understudy.write(order, 1), as: UTF8.self) == "{\"do\":\"playing\",\"id\":1}\n")
            if case .reply(_, let r) = Understudy.read("{\"id\":1,\"playing\":\(playing)}") { return r }
            return .init()
        }, warm: {}))
        await c.heard(.here(version: 5, [], can: [.media, .front]))
        await c.heard(.done(task: 1, state: "done", goal: "Play some jazz", answer: "Playing."))
        await c.act(.prepare("Stop."))
        await c.act(.commit("Stop."))
        for _ in 0..<100 where playing && orders.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(orders.withLock { $0 } == (playing ? [.task("Pause the music.")] : []))
        await c.quit()
    }

    @Test(arguments: [true, false]) func quickAnswerKeepsTheQuestion(fromTask: Bool) async throws {
        let brain = Answers(), mouth = Speech()
        let c = Conversation(ears: Ears(), brain: brain, mouth: mouth, speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(TaskDesk(ask: { _ in .init() }, warm: {}))
        await c.heard(.here(version: 5, [], can: [.front, .answers]))
        if fromTask {
            await c.heard(.done(task: 5, state: "done", goal: "Find Sam", answer: "Which Sam did you mean, Baker or Bell?"))
        } else {
            await c.act(.commit("How deep is the lake?"))
        }
        for _ in 0..<100 {
            await c.hear([])
            if await mouth.audible { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        await c.hear([])
        let question = await mouth.said
        try #require(question.hasSuffix("?"))
        let answer = fromTask ? "Sam Bell" : "Yes please"
        await c.act(.prepare(answer))
        for _ in 0..<100 {
            if await brain.questions.last?.0 == answer { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let last = await brain.questions.last
        #expect(last?.0 == answer)
        #expect(last?.1.map(\.agent) == [question])
        if fromTask { #expect(last?.2?.answerable == 5) }
        await c.quit()
    }

    /// "Go to the previous tab and bookmark it": the first is over, one way or the other, before the second is written down. It still belongs behind that one,
    /// or it would be about the page from before. What names the page they had, or needs none, only belongs to the same breath.
    @Test(arguments: [("Bookmark it", "done", true), ("Bookmark it", "failed", true), ("Close this tab", "done", false), ("Find a hotel in Bonn", "done", false)])
    func whatComesNextKeepsItsPlace(second: String, state: String, waits: Bool) async throws {
        let isOver = Mutex(false), tasks = Tasks()
        let brain = Script { _, emit in
            emit(.order(.start("Go to the previous tab", name: "the tab")))
            for _ in 0..<600 where !isOver.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
            emit(.order(.start(second, name: "the second")))
        }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Speech(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(tasks.desk)
        await c.heard(.here(version: 5, [], can: [.media, .front]))
        await c.act(.commit("Go to the previous tab and then the other thing."))
        try await eventually("the first is handed over") { tasks.started.count == 1 }
        await c.heard(.done(task: 101, state: state, goal: "Go to the previous tab", answer: "That was it."))
        isOver.withLock { $0 = true }
        try await eventually("the second is handed over") { tasks.started.count == 2 }
        #expect(tasks.started.last == (waits ? .task(second, after: [101]) : .task(second, with: 101)))
        await c.quit()
    }

    /// "Close this tab and find flights", and they go on with "to Paris" when the tab is closed already. The whole wish comes once more, and the models see what of it is done.
    @Test(arguments: [true, false]) func whatIsDoneStaysDoneWhenTheyGoOn(isOver: Bool) async throws {
        let tasks = Tasks()
        let brain = Script { user, emit in
            guard !user.contains("Paris") else { return }
            emit(.order(.start("Close this tab", name: "the tab")))
            try? await Task.sleep(for: .seconds(3)) // the rest is still being written
        }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Speech(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(tasks.desk)
        await c.heard(.here(version: 5, [], can: [.media, .front]))
        await c.act(.commit("Close this tab and find flights."))
        try await eventually("the first is handed over") { tasks.started.count == 1 }
        if isOver { await c.heard(.done(task: 101, state: "done", goal: "Close this tab", answer: "Closed 1 tab.")) }
        await c.act(.prepare("To Paris."))
        try await eventually("it is asked again") { await brain.asked.count == 2 }
        let last = try #require(await brain.asked.last)
        #expect(last.user.contains("Close this tab and find flights") && last.user.contains("To Paris"))
        #expect((last.history.last?.done?.contains("Close this tab") == true) == isOver)
        // One that is still at it hasn't got the whole of it, so it stops.
        try await Task.sleep(for: .milliseconds(30))
        #expect(tasks.all.contains(.stop(101)) == !isOver)
        await c.quit()
    }

    /// Two files fit, and something wants music after the one they choose. Until they say which, the question stays, also when a result is told in between.
    private func askedForAFile(_ f: (_ c: Conversation, _ tasks: Tasks, _ brain: Script, _ said: @Sendable () -> [String], _ wait: (Int) async -> Void) async throws -> Void) async throws {
        try #require(FileSearch(home: cottages).home == FileSearch.here()?.home)
        let tasks = Tasks(), said = Mutex([String]())
        let brain = Script { user, emit in
            if user.contains("Gray") { return emit(.order(.answer(7, "Gray", whole: "Text Sam Gray"))) }
            guard user.contains("Cottage") else { return emit(.text(user.contains("deep") ? "About ten metres." : "Okay.")) }
            emit(.order(.start("Open my Cottage project", name: "the project", file: .init(name: "cottage", kind: "roblox"))))
            emit(.order(.start("Play music", name: "the music", previous: 1)))
        }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { if case .agent(let t, _) = $0 { said.withLock { $0.append(t) } } }
        await c.use(tasks.desk)
        await c.heard(.here(version: 5, [], can: [.media, .front, .answers]))
        func wait(_ seconds: Int) async { for _ in 0..<seconds * 4 { await c.hear([Float](repeating: 0, count: 4_000)) } }
        await c.act(.commit("Open my Cottage project and then play music."))
        for _ in 0..<2_000 where !said.withLock({ $0.last?.hasSuffix("Which one do you mean?") == true }) { await c.hear([]); try await Task.sleep(for: .milliseconds(5)) }
        try #require(said.withLock { $0.last?.contains("First: cottage garden") == true }, "\(said.withLock { $0 })")
        try await f(c, tasks, brain, { said.withLock { $0 } }, wait)
        await c.quit()
    }
    private func says(_ text: String, _ c: Conversation) async throws {
        await c.act(.began); await c.act(.prepare(text)); await c.act(.commit(text))
        for _ in 0..<40 { await c.hear([]); try await Task.sleep(for: .milliseconds(5)) }
    }
    private func isRoof(_ o: [Understudy.Order]) -> Bool {
        guard o.count == 2, case .task(let goal, _, _, _, _, _) = o[0] else { return false }
        return goal.hasPrefix("Open my Cottage project") && goal.contains("Cottage Roof.rbxl") && o[1] == .task("Play music", after: [101])
    }

    @Test(arguments: [false, true]) func aResultInBetweenLeavesTheFileQuestion(waitsForTheQuestion: Bool) async throws {
        try await askedForAFile { c, tasks, _, said, wait in
            await c.heard(.done(task: 7, state: "done", goal: "How is the weather", answer: "It's sunny."))
            for _ in 0..<40 where said().last?.contains("sunny") != true { await wait(1) }
            #expect(said().last?.contains("sunny") == true)
            if waitsForTheQuestion {
                await wait(3)
                #expect(said().last == "And which file did you mean, cottage garden or cottage roof?")
                // Only once, whatever else comes.
                await c.heard(.done(task: 8, state: "done", goal: "How late is it in Lima", answer: "It's noon."))
                await wait(12)
                #expect(said().last?.contains("noon") == true)
            }
            try await says("The second one.", c)
            #expect(isRoof(tasks.started), "\(tasks.started)")
        }
    }
    /// The result asks something itself. "The second one" is about that then, and the file comes afterwards.
    @Test func theFileComesAfterWhatAResultAsks() async throws {
        try await askedForAFile { c, tasks, brain, said, wait in
            await c.heard(.done(task: 7, state: "done", goal: "Text Sam", answer: "Which Sam, Gray or Green?"))
            await wait(12)
            #expect(said().last?.hasSuffix("Which Sam, Gray or Green?") == true, "\(said())")
            try await says("The second one.", c)
            #expect(tasks.started.isEmpty)
            let last = await brain.asked.last
            #expect(last?.user == "The second one." && last?.errands?.answerable == 7)
            try await says("Gray, please.", c)
            guard case .task(_, _, _, _, _, answers: 7) = tasks.started.last else { Issue.record("\(tasks.started)"); return }
            await wait(3)
            #expect(said().last == "And which file did you mean, cottage garden or cottage roof?")
            try await says("The second one.", c)
            guard tasks.started.count == 3, case .task(let goal, _, _, _, _, _) = tasks.started[1] else { Issue.record("\(tasks.started)"); return }
            #expect(goal.contains("Cottage Roof.rbxl") && tasks.started[2] == .task("Play music", after: [102]))
        }
    }
    @Test func theFileQuestionStaysForAMoment() async throws {
        try await askedForAFile { c, tasks, _, said, _ in
            try await says("How deep is the lake?", c)
            #expect(said().last == "About ten metres.")
            try await says("The second one.", c)
            #expect(isRoof(tasks.started), "\(tasks.started)")
        }
    }
    /// These are about the lake then.
    @Test(arguments: ["Okay, thank you.", "No, that's wrong.", "Yes, and play some jazz."]) func whatIsSaidToSomethingElseIsNotAboutTheFile(_ text: String) async throws {
        try await askedForAFile { c, tasks, brain, said, _ in
            try await says("How deep is the lake?", c); try await says(text, c)
            let last = await brain.asked.last
            #expect(last?.user == text)
            #expect(said().last == "Okay." && tasks.started.isEmpty)
        }
    }
    /// Taken back, it is gone, and what should have come after it as well.
    @Test(arguments: ["Never mind.", "Forget it.", "Stop.", "Neither of them."]) func theFileQuestionIsDropped(_ no: String) async throws {
        try await askedForAFile { c, tasks, _, said, wait in
            await wait(2)
            try await says(no, c)
            await c.heard(.done(task: 7, state: "done", goal: "How is the weather", answer: "It's sunny."))
            await wait(12)
            #expect(said().last?.contains("sunny") == true, "\(said())")
            try await says("The second one.", c)
            #expect(tasks.started.isEmpty, "\(tasks.started)")
        }
    }

    /// "Leave it." is no answer, and then it doesn't ask for the file once more.
    @Test(arguments: ["Leave it.", "None, I'll do it myself.", "Thanks."]) func whoeverHasSpokenIsntAskedForTheFileAgain(_ text: String) async throws {
        try await askedForAFile { c, _, _, said, wait in
            try await says(text, c)
            await c.heard(.done(task: 7, state: "done", goal: "How is the weather", answer: "It's sunny."))
            await wait(14)
            #expect(said().last?.contains("sunny") == true, "\(said())")
        }
    }
    /// The question that was asked last is gone, also right after it, and nobody touches the music. After "wait" it is still open.
    @Test(arguments: ["Never mind.", "Nevermind.", "Okay, stop.", "Forget it.", "No, that's not it. Never mind.", "Wait."], [false, true]) func neverMindDropsTheLastQuestion(_ no: String, atOnce: Bool) async throws {
        try await askedForAFile { c, tasks, brain, said, wait in
            if !atOnce { await wait(2) }
            if no == "Wait." { try await says(no, c); try await says("The second one.", c); #expect(isRoof(tasks.started), "\(tasks.started)"); return }
            try await says(no, c); try await says("The second one.", c)
            #expect(tasks.started.isEmpty && !tasks.all.contains(.playing), "the file: \(tasks.all)")
            // A task's question.
            await c.heard(.done(task: 7, state: "done", goal: "Text Sam", answer: "Which Sam, Gray or Green?"))
            for _ in 0..<60 where said().last?.hasSuffix("Green?") != true { await wait(1) }
            if !atOnce { await wait(2) }
            let before = await c.memory
            try #require(before?.results.last?.isOpen == true)
            try await says(no, c)
            let after = await c.memory
            #expect(after?.results.last?.isOpen == false && after?.history.last?.agent.hasSuffix("?") == false)
            try await says("The second one.", c)
            let last = await brain.asked.last
            #expect(last?.user == "The second one." && last?.errands?.answerable == nil && last?.errands?.justAsked == false)
            #expect(tasks.started.isEmpty && !tasks.all.contains(.playing), "\(tasks.all)")
        }
    }

    /// "Go on" was said, and the microphone is off. Only the first task came with the reply; when the second one begins, the call stays for it, and tells how it ends.
    @Test func theCallStaysForTheRestOfAChain() async throws {
        let tasks = Tasks(), said = Mutex([String]()), over = Mutex(false), rests = Mutex(0)
        let brain = Script { _, emit in emit(.order(.start("Go on", name: "that"))) }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) {
            if case .agent(let t, _) = $0 { said.withLock { $0.append(t) } }
            if case .over = $0 { over.withLock { $0 = true } }
            if case .rest = $0 { rests.withLock { $0 += 1 } }
        }
        func idle(_ seconds: Int) async throws { for _ in 0..<seconds { await c.idle(1); try await Task.sleep(for: .milliseconds(5)) } }
        await c.use(tasks.desk); await c.heard(.here(version: 5, [], can: [.front, .rest, .answers]))
        try await says("Go on.", c)
        #expect(tasks.started.count == 1)
        await c.rest()
        await c.heard(.done(task: 101, state: "done", goal: "Open the museum site", answer: "The museum site is open now."))
        tasks.knows([.init(task: 101, goal: "Open the museum site", state: .done), .init(task: 102, goal: "Find its opening hours")])
        await c.heard(.started(102))
        try await idle(60)
        #expect(!over.withLock { $0 } && said.withLock { $0.last?.contains("museum site") == true }, "\(said.withLock { $0 })")
        await c.heard(.done(task: 102, state: "done", goal: "Find its opening hours", answer: "From nine to five."))
        try await idle(5)
        #expect(!over.withLock { $0 } && said.withLock { $0.last?.contains("nine to five") == true }, "\(said.withLock { $0 })")
        try await idle(10)
        #expect(over.withLock { $0 } && rests.withLock { $0 } == 1)
        await c.quit()
    }

    /// They had typed a search before the call. It ends without a word, and then the call isn't kept for it any longer.
    @Test(arguments: [true, false], [5, 40]) func whatEndsSilentlyKeepsNoCall(listens: Bool, after: Int) async throws {
        let tasks = Tasks(), said = Mutex([String]()), over = Mutex(false)
        let brain = Script { _, emit in emit(.order(.start("Pause the music", name: "the music"))) }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) {
            if case .agent(let t, _) = $0 { said.withLock { $0.append(t) } }
            if case .over = $0 { over.withLock { $0 = true } }
        }
        var search = Understudy.Job(task: 9, goal: "Find a train", state: .working, spoken: false)
        func wait(_ seconds: Int) async throws { for _ in 0..<seconds where !over.withLock({ $0 }) { if listens { await c.hear([Float](repeating: 0, count: 16_000)) } else { await c.idle(1) }; try await Task.sleep(for: .milliseconds(5)) } }
        tasks.knows([search])
        await c.use(tasks.desk); await c.heard(.here(version: 5, [search], can: [.front, .rest, .answers]))
        try await says("Pause the music.", c)
        await c.heard(.done(task: 101, state: "done", goal: "Pause the music", answer: "Paused.", shown: .opened))
        if !listens { await c.rest() }
        try await wait(after)
        #expect(!over.withLock { $0 }, "the search still runs")
        search.state = .done; search.answer = "At nine."; tasks.knows([search])
        let before = said.withLock { $0 }
        try await wait(33)
        #expect(over.withLock { $0 } && said.withLock { $0 } == before, "\(said.withLock { $0 })")
        await c.quit()
    }

    /// Five typed ones are over. Asking how everything stands brings them all again, and what a task has just asked is still open.
    @Test(arguments: [false, true]) func whatWasTypedDoesNotPushAQuestionOut(inTheNextCall: Bool) async throws {
        let typed = (1...5).map { Understudy.Job(task: $0, goal: "How far is the moon, \($0)", state: .done, answer: "Far.", spoken: false) }
        let tasks = Tasks(), brain = Script { _, emit in emit(.text("Okay.")) }
        func call() -> Conversation { Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in } }
        tasks.knows(typed)
        var c = call()
        await c.use(tasks.desk); await c.heard(.here(version: 5, typed, can: [.media, .front, .answers]))
        await c.heard(.done(task: 6, state: "done", goal: "Text Sam", answer: "Which Sam, Gray or Green?"))
        for _ in 0..<48 { await c.hear([Float](repeating: 0, count: 4_000)) }
        if inTheNextCall {
            let memory = try #require(await c.memory); await c.quit()
            c = call(); await c.use(tasks.desk); await c.heard(.here(version: 5, typed, can: [.media, .front, .answers])); await c.remember(memory)
        }
        try await says("The second one.", c)
        let errands = await brain.asked.last?.errands
        #expect(errands?.answerable == 6 && errands?.results.map(\.task) == [2, 3, 4, 5, 6])
        await c.quit()
    }
    /// One they have typed and that ends now is the newest, whatever was given after it.
    @Test func whatEndsNowIsTheNewest() async throws {
        let tasks = Tasks(), brain = Script { _, emit in emit(.text("Okay.")) }
        let c = Conversation(ears: Ears(), brain: brain, mouth: Quickly(), speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        var long = Understudy.Job(task: 1, goal: "Find a hotel", state: .working, spoken: false)
        let short = (2...6).map { Understudy.Job(task: $0, goal: "How far is the moon, \($0)", state: .done, answer: "Far.", spoken: false) }
        await c.use(tasks.desk); await c.heard(.here(version: 5, [long] + short, can: [.media, .front, .answers]))
        long.state = .done; long.answer = "The Lakeside."; tasks.knows([long] + short)
        try await says("What has it found?", c)
        try await eventually("asked") { await brain.asked.last?.errands?.results.last?.task == 1 }
        await c.quit()
    }
}

extension ConversationTests {
    @Test(arguments: ["task", "chat", "off"]) func stopLeavesTheMusicAlone(_ kind: String) async throws {
        let mouth = Speech()
        let c = Conversation(ears: Ears(), brain: Answers(tasks: kind != "off"), mouth: mouth, speaker: Silent(), onlyWhenSpokenTo: { true }, listensFor: { 30 }) { _ in }
        await c.use(TaskDesk(ask: { order in
            if order == .playing { Issue.record("checked the music for \(kind)") }
            if case .task = order { Issue.record("gave an order") }
            return .init()
        }, warm: {}))
        await c.heard(.here(version: 5, [], can: [.front, .media, .answers]))
        if kind != "off" {
            if kind == "task" { await c.heard(.done(task: 5, state: "done", goal: "Find Sam", answer: "Which Sam?")) }
            else { await c.act(.commit("How deep is the lake?")) }
            for _ in 0..<100 {
                await c.hear([])
                if await mouth.audible { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            await c.hear([])
            await mouth.finish()
            await c.hear([])
            let before = try #require(await c.memory)
            try #require(before.history.last?.agent.hasSuffix("?") == true)
            if kind == "task" { try #require(before.results.last?.isOpen == true) }
            await c.typing()
            await c.idle(2)
            await c.wake()
        }
        await c.act(.began)
        await c.act(.commit("Stop."))
        let after = await c.memory
        #expect(after?.results.last?.isOpen != true)
        #expect(after?.history.last?.agent.hasSuffix("?") != true)
        await c.quit()
    }
}
