import Foundation
import Synchronization
import TalkCore

/// Where spoken tasks go. `ask` throws when Understudy isn't there.
struct TaskDesk: Sendable {
    let ask: @Sendable (Understudy.Order) async throws -> Understudy.Reply
    /// They have started to talk, so a task may follow.
    let warm: @Sendable () -> Void
}

/// The parts of a conversation that need models. Tests can answer and speak without loading them.
protocol ConversationBrain: Actor {
    var takesTasks: Bool { get }
    func limited(_ l: String?)
    func prepare(_ history: [Turn], several: Bool, tasks: Bool)
    func isMeant(_ talk: [Addressed.Said]) async -> (Bool, sure: Bool)
    func isWorthTrying(_ talk: [Addressed.Said]) -> Bool
    func retell(_ goal: String, _ answer: String, begins: @Sendable (String) async -> Void) async -> String?
    func reply(to user: String, newest: String?, answer: String?, history: [Turn], several: Bool, owed: Bool, older: Bool, trial: Trial?, errands: Errands?, _ emit: @escaping @Sendable (Brain.Event) -> Void) async throws
}
extension Brain: ConversationBrain {}

protocol ConversationMouth: Actor {
    func begin(held: Bool)
    func say(_ text: String)
    func hold()
    func release()
    func stop()
    func mute()
    func drop(_ filler: String) -> Bool
    var done: Bool { get }
    var hasSound: Bool { get }
    var isHeld: Bool { get }
    var audible: Bool { get }
    var secondsLeft: Double { get }
    var heard: String { get }
    var said: String { get }
}
extension Mouth: ConversationMouth {}

/// The whole back and forth: listens all the time, also while talking, and decides when to answer, carry on or stop.
actor Conversation {
    enum Event: Sendable, Codable {
        case listening, hearing(String), thinking, speaking(Brain.Source?), user(String), agent(String, Brain.Source?), interrupted, carriedOn, problem(String)
        /// For the transcript. It gets everybody's words whether or not they are answered, a moment after they are said.
        case said(Line, Date)
        /// A reply given up because they went on talking, and what was heard of it.
        case dropped(String, Brain.Source?)
        /// Understudy got a task or was told something about one, in words for the transcript.
        case task(String)
        /// They talk with each other, so it stays quiet.
        case notMeant
        /// Seconds from the end of the person's speech to the first sound of the reply.
        case answered(after: Double)
        /// What it is saying, as far as it's known, while it is saying it. `agent` comes when that is over.
        case saying(String)
        /// Nobody has said anything for two minutes, nothing is running and nothing is left to tell.
        case nobody
        /// They wanted to end the call, and the goodbye has been said: the microphone has to go off now.
        case goodbye
        /// A task has been given and they have stopped talking: the microphone has to go off, but the call goes on. `resting`: now it is off. `awake`: they opened it again.
        case rest, resting, awake
        /// The microphone is off, and there is nothing left to wait for or to tell.
        case over
    }

    private let ears: Ears, brain: any ConversationBrain, mouth: any ConversationMouth, speaker: any Loudspeaker
    private let tell: @Sendable (Event) -> Void

    private var turns = TurnTaker(), voice = VoiceActivity(), gate = VoiceGate(), who = WhoTalks(), leftover: [Float] = [], heardSamples = 0
    private var history: [Said] = []
    private static let onHold = "On hold: "
    private static let newTask = App.name == "Understudy" ? "Task: " : "Task for Understudy: "
    struct Said: Codable { let user: [Line], agent: String, byHaiku: Bool; var fromTask = false, done: [String] = [], about: String?, marked: String?, note: String? }
    /// The conversation as the models get it: with labels as soon as there is a second person, also on what was said before.
    private var past: [Turn] { past(labels: who.several) }
    private func past(labels: Bool) -> [Turn] { history.map { Turn(user: $0.user.isEmpty ? "(A task has news.)" : $0.marked ?? Line.render($0.user, labels: labels), agent: $0.agent, byHaiku: $0.byHaiku, fromTask: $0.fromTask, done: $0.done.isEmpty ? nil : $0.done.joined(separator: "; "), about: $0.about, note: $0.note) } }

    /// The reply being thought up or spoken.
    private struct Reply {
        /// `words`: what was said last. `user`: with anything said before it that hasn't been answered yet.
        let id: Int, words: String, span: Ears.Span?; var user: [Line], asides: Int, carried: [Line] = [], undecided: [Line] = [], sorted = false
        /// `user` for the models, when part of it wasn't said to the agent and is marked as that.
        var marked: String?
        /// Only what was said last, and whether that was meant for the agent. Nil: not known yet. `alone`: there was nobody else it could be meant for. `sure`: no second look needed.
        var new: [Line], mine: Bool? = nil, alone = false, sure = false
        /// They were still speaking when the time was up. It may be a video after all, so it is looked at first.
        var cutShort = false
        var source: Brain.Source?, task: Task<Void, Never>?, committed: Double?, generated = false, audible = false, spokeUp = 0
        /// Since when it could be heard if nobody were talking.
        var waiting: Double?
        /// What the person wants from Understudy. It goes out once they have finished speaking. `started`: the tasks begun for this reply.
        var orders: [Brain.Errand] = [], sending = false, started: [Int] = [], carriedOut = false, done: [String] = [], fromTask = false
        /// It asks which file they mean, or goes on asking. `note`: what the models see of it, because file names stay here.
        var asksForFile = false, asksForName = false, note: String?
        /// They have said that it is none of the files.
        var dropsFile = false
        /// It didn't get what they answered to a task's question, and asks for that with these words.
        var asksAgain: (words: String, task: Int)?
        /// Why Claude couldn't be asked, until they have finished speaking.
        var problem: String?
        /// What it changes about the question for a name. Not before they have finished speaking: "No" can still become "No, that one".
        var name: NameEnd?
        /// What Understudy has been asked to get ready for, in case it comes to that.
        var maybe: String?
        /// The task from the same breath that this one comes right behind, after a question about its name.
        var behind: Int?
        /// When they began to say it.
        var began = 0.0
        /// A name it puts right without having had an answer. That has to be said.
        var puts: String?
        /// The question for a name that it has settled, for when it is taken back.
        var settled: NameQuestion?
        /// They have begun to type meanwhile. What they asked it to do still gets done, but nothing is answered any more.
        var onlyActs = false
        /// It has been done, and nothing needs to be said about it.
        var silent = false
        /// For macOS's log: when its first order was complete, and when it was certain that they had finished.
        var ordered: Double?, decided: Double?
        /// What follows the first sentence of a long result, and whether that one is on its way already.
        var rest: String?, hasBegun = false
        /// The call is over after this one. `bye`: the goodbye is in it already.
        var ends = false, bye = false
        /// It has been thought up to the end. `acting`: it is going to ask Understudy for something. `filler`: words said only to bridge the wait.
        var thought = false, acting = false, filler = ""
        /// The results the models knew about, and the news it told along with the answer.
        var knew: Set<Int> = [], told: [News] = []
        /// Not an answer: it tells the news of a task.
        var news: News?
        /// They pressed the key in the middle of it, and this is what they had heard by then. It is thought up and carried out to the end, without a sound.
        var stopped: String?
        /// When they pressed the key in it. If it isn't audible any more, it still has something to say, once they have had time to say something themselves. `okayed`: "Okay" they have heard already.
        var pressed: Double?, okayed = false
        /// A question they have to answer, or that something couldn't be done. If they press the key before they have heard it, it comes once more.
        var needs: String?, again = false
    }
    /// Something to tell: which task it is about, and since when it waits to be told.
    /// `waits`: its long answer is just being put into a few words.
    /// `again`: they heard a part of it. `tries`: how often they heard next to nothing of it, `cut`: when that was.
    /// `brief`: it is told in a few words, and only once.
    private struct News { var what: Understudy.News; let job: Understudy.Job?, at: Double; var again = false, waits = false, tries = 0, cut = -1000.0, brief = false
        /// Only its first sentence is there. The rest is still being written.
        var unfinished = false
        /// When it came, on the clock of the log.
        var came = 0.0
        /// The task whose result it is.
        var result: Int? { if case .done(let t, _, _, _, _) = what { t } else { nil } }
        var isDoing: Bool { if case .doing = what { true } else { false } }
    }
    /// Long results in the few words they are told in, by task.
    private var complete: [Int: Understudy.News] = [:]
    /// How often in a row it was cut off while telling news. After the second time it waits for a real pause and says less.
    private var cuts = 0
    private static let realPause = 3.0
    private var reply: Reply?, lastID = 0
    /// Said and finished, but talked over before the answer could be heard: it belongs to the next question.
    private var carried: [Line] = []
    /// `carried` is known to be meant for the agent, not only taken for that.
    private var owes = false
    /// Said among themselves while the agent talked. Nothing to answer, but it belongs to the conversation, so the next question brings it along.
    private var asides: [Line] = []
    /// Said, but before it was clear whether it was meant for the agent, they went on.
    private var undecided: [Line] = []
    /// The last things anybody said, the agent too, to judge by who the next one is meant for.
    private var recent: [Addressed.Said] = []
    private let onlyWhenSpokenTo: @Sendable () -> Bool, listensFor: @Sendable () -> Double
    /// Spoken tasks. Nil: they are switched off.
    private var desk: TaskDesk?, errands = Errands(), news: [News] = [], warmed = -60.0, looked = -60.0
    /// How many exchanges there had been when a task was given, which programs were just announced as asking for something, and every question so far:
    /// they come again when the line was interrupted.
    private var given: [Int: Int] = [:], announced: [String: Double] = [:], asked: Set<String> = [], ended: Set<Int> = []
    /// Tasks taken back, and those of them that Understudy hasn't confirmed yet.
    private var withdrawn: Set<Int> = [], unstopped: Set<Int> = []
    /// When the agent last stopped speaking, and whether that was news. What began before `echoUntil` can be its own voice.
    private var agentEnded = -60.0, toldNews = false, beganAt = 0.0, echoUntil = -60.0
    /// How many times somebody has finished speaking.
    private var commits = 0, interruptedSpeech = false
    /// How often Understudy was asked to get ready since they began to speak.
    private var maybes = 0
    /// Somebody has just finished, and the reply is being told so. `cutting`: or the time was up.
    private var committing = false, cutting = false
    /// The last thing it said was that it's on a new task. "Never mind" then means the task.
    private var justBegun = false
    /// It has already said that this takes a while, about the question that is open now.
    private var stalled = false
    /// When they talked over its goodbye. "Okay, thanks" changes nothing about that.
    private var farewell: Double?
    /// When a task was begun or last talked about, and what it was doing then.
    private var signs: [Int: (at: Double, doing: String?)] = [:]
    /// The question about a switch in System Settings that is off, and every open question on the screen by its id.
    private var missing: (q: Int, task: Int?)?, openQuestions: Set<Int> = []
    /// What the tasks are called, and how often something about them was changed.
    private var names: [Int: String] = [:], changes = 0
    /// The file somebody wants something done with, once it has been asked about. `person`: only they can say that it's the right one. `heard`: they heard its name.
    /// `bare`: a mere yes is about this, because nobody has said anything else since. `rest`: what was to come after it, which goes out with it or not at all.
    /// `since`: how often they have said something else since, as with what a task asks. `isBehind`: it has said something else itself. `isDue`: that was a result, so it asks once more, but only once (`askedAgain`).
    /// `asked`: the last question of a task before it.
    private struct FileQuestion { let goal: String, called: String, after: [Int], later: Bool, background: Bool, found: [Files.Found], person: Int; var rest: [Brain.Errand] = [], heard = false, bare = true, at = 0.0
        var since = 0, isBehind = false, isDue = false, askedAgain = false, asked = 0
        /// Now it is the last thing that was asked.
        mutating func isAsked(_ now: Double, _ e: Errands) { (at, bare, isBehind, asked) = (now, true, false, e.results.map(\.asked).max() ?? 0) }
    }
    private var fileQuestion: FileQuestion?, files: FileSearch?
    /// "Garmin?": a name in a task sounds like one from their last tasks. `orders` wait for the answer; everything else they asked for has gone out, the last of it was `behind`. `heard`: they didn't press the key before the name.
    private struct NameQuestion { var doubt: SoundsAlike; let orders: [Brain.Errand], person: Int, behind: Int?; var at: Double, spelled = false, heard = false }
    private var nameQuestion: NameQuestion?
    /// `sent`: what they had asked for goes out with it as it was heard, together with something new.
    private struct NameEnd { var open: NameQuestion?, confirmed: SoundsAlike?, refused: SoundsAlike?, sent = false }
    /// The turn with that question in it, and how the models see it once the task goes out after all.
    private var asking: Int? { history.lastIndex { $0.note?.hasPrefix("(You asked") == true } }
    private static func goesOut(_ q: NameQuestion) -> String { "(You asked them whether they meant \(q.doubt.name). What they had asked for is being done now the way you heard it, so don't do it again.)" }
    /// What waits only because there is one question at a time, and isn't about that name.
    private func others(_ q: NameQuestion) -> [Brain.Errand] {
        var its = false, out: [Brain.Errand] = []
        for o in q.orders { if case .start(_, _, _, let previous, _, _, _) = o { its = Self.edited(o, q.doubt.corrected) != o || previous > 0 && its }; if !its { out.append(o) } }
        return out
    }
    private func settleName() {
        guard let e = reply?.name else { return }
        if e.sent, let q = nameQuestion, let i = asking { history[i].note = Self.goesOut(q) }
        // Dropped stays dropped.
        reply!.name = nil; if e.confirmed != nil || e.refused != nil { reply!.settled = nameQuestion }; nameQuestion = e.open; confirmed += [e.confirmed].compactMap(\.self); refused += [e.refused].compactMap(\.self)
    }
    /// What they asked for lately, in their own words, newest first, and the tasks that is known of. Settled already: names they have confirmed in this conversation, and those that were right as heard.
    private var requests: [String] = [], requestsOf: Set<Int> = [], confirmed: [SoundsAlike] = [], refused: [SoundsAlike] = []
    /// Tasks about such a file: what they asked for, in their own words, and the file.
    private var filed: [Int: (goal: String, file: Files.Found)] = [:]
    /// Replies given up in a row, so that a lively group doesn't put the agent off for good.
    private var givenUp = 0
    /// The last words heard, and work that has to be done before the call can close.
    private var telling = "", taskEnded = 0.0, toldNobody = 0.0
    private var latest = "", unfinished: [Task<Void, Never>] = [], ending = false
    /// What the agent said last, to know its echo by.
    private var lastSaid = ""
    /// All of the last reply that they stopped with the key. What they heard of a question in it has no question mark.
    private var stoppedIn = ""
    private var voiceEnded = 0.0, lowered = false, checking = false, checkAgain = false, doubted = 0.0
    /// The microphone is off since `restBegan`, and has been for `rested` seconds in this call. The ears don't know about that time.
    private var resting = false, restBegan = 0.0, rested = 0.0, toldOver = false
    /// The last thing they said to it was something to do, and that has been handed over. `entrusted`: something was, since the call began.
    /// `leftAlone`: after that they went on talking with each other. `wokeAt`: when they opened the microphone again.
    /// `isTyping`: they are writing the next one into the box.
    private var isGiven = false, entrusted = false, leftAlone = false, wokeAt = -60.0, isTyping = false
    /// Last word from someone talking with it, last spoken reply or result (not automated progress updates), and last time speech was dismissed as not meant for it.
    private var lastUserWord = -60.0, lastSpoken = -60.0, notMeantAt = -60.0
    /// The voice that asked for it, every voice that has talked with it, and the one behind `carried`: whoever talked over its answer needn't be the one who asked.
    private var askedBy: Int?, talkers: Set<Int> = [], carriedBy: Int?
    private func voice(in s: Ears.Span?) -> Int? { s.flatMap { s in who.turns(from: s.start, to: s.end).max { $0.length < $1.length }?.voice } }
    /// When they put a task on hold in this call.
    private var heldAt: [Int: Double] = [:]
    /// The task given last, for "…and also…", and what it was: it may be over by the time the next one is given.
    private var lastBegun: (task: Int, at: Double, goal: String)?

    init(ears: Ears, brain: any ConversationBrain, mouth: any ConversationMouth, speaker: any Loudspeaker, onlyWhenSpokenTo: @escaping @Sendable () -> Bool = { Settings.onlyWhenSpokenTo }, listensFor: @escaping @Sendable () -> Double = { Settings.listensFor }, tell: @escaping @Sendable (Event) -> Void) {
        self.onlyWhenSpokenTo = onlyWhenSpokenTo; self.listensFor = listensFor; self.ears = ears; self.brain = brain; self.mouth = mouth; self.speaker = speaker; self.tell = tell
    }

    /// Seconds of microphone sound so far: the clock everything here runs on.
    private var now: Double { heardFor + rested }
    /// The same clock without waiting for the microphone's sound to be worked through, for the times in macOS's log.
    private var real: Double { began.isFinite ? max(now, Date().timeIntervalSinceReferenceDate - began) : now }
    private var began = Double.infinity
    /// The same without the time when the microphone was off, which is the clock of the ears.
    private var heardFor: Double { Double(heardSamples) / 16_000 }

    func start() async {
        await ears.record { [weak self] in await self?.write($0, $1) }
        await brain.prepare(past, several: who.several, tasks: desk != nil); tell(.listening)
    }
    func use(_ desk: TaskDesk?) async {
        self.desk = desk; if desk == nil { news = []; fileQuestion = nil; openQuestions = [] }; files = desk == nil ? nil : FileSearch.here()
        await brain.prepare(past, several: who.several, tasks: desk != nil)
    }

    /// The call is over: no more replies, but everything that was heard still gets written down.
    func stop() async {
        if let n = news.first { logTimes("Talk Back: call ended with news untold for %.1f s, last sound like a voice %.1f s ago, any sound %.1f s ago, own last words %.1f s ago", now - n.at, now - turns.lastSyllable, now - voiceEnded, now - agentEnded) }
        await quit(); await mouth.stop()
        if let c = cutOff, !c.heard.isEmpty { tell(.agent(c.whole ? c.heard : c.heard + "—", c.reply.source)) }
        if let span = await ears.span() { await keep(await ears.words(), span) }
        await ears.finish()
        for t in unfinished { await t.value }
    }
    /// From here on it only listens. Sound that is still on its way in counts too.
    func quit() async {
        ending = true
        if let r = reply {
            reply = nil; r.task?.cancel()
            // A reply that has played to its end just hasn't been noted yet.
            if r.audible { cutOff = if let heard = r.stopped { (r, heard, false) } else { (r, await mouth.heard, r.generated ? await mouth.done : false) } }
        }
        speaker.volume(0)
    }
    /// What it was saying when the call ended, for the transcript.
    private var cutOff: (reply: Reply, heard: String, whole: Bool)?

    /// One person's words, as the ears wrote them down.
    private func write(_ line: Line, _ date: Date) async {
        // The agent's own voice from the speakers isn't another person.
        if Echo.isOwn(line.text, spoken: lastSaid, asking: KeepListening.endsInQuestion(lastSaid)) { return }
        if !ending, await mouth.audible, Echo.matches(line.text, spoken: await mouth.said) { return }
        tell(.said(line, date))
    }
    /// Words the ears won't write down on their own, because the speaker tracker didn't notice anybody.
    private func keep(_ text: String, _ span: Ears.Span?) async {
        guard let span, !text.isEmpty else { return }
        unfinished.append(Task { if await ears.missed(span) { tell(.said(Line(person: who.several ? 0 : 1, text: text), await ears.date(span.start))) } })
        if unfinished.count > 50 { unfinished.removeFirst(25) }
    }

    /// Microphone sound, 16 kHz mono, in any portion size.
    func hear(_ samples: [Float]) async {
        if resting { return }
        began = min(began, Date().timeIntervalSinceReferenceDate - now - Double(leftover.count + samples.count) / 16_000)
        who = await ears.hear(samples)
        if ending || resting { return }
        leftover += samples
        var i = 0
        while leftover.count - i >= 320 {
            let isVoice = voice.isVoice(leftover[i..<i + 320]); i += 320; heardSamples += 320
            var judged = gate.judge(loud: isVoice, at: heardFor, who); judged.since = judged.since.map { $0 + rested }
            if judged.voice { voiceEnded = now } else if let since = judged.since { voiceEnded = min(voiceEnded, since) }
            turns.crowd = who.several; turns.agentSpeaking = await agentHasFloor()
            for a in turns.frame(voice: judged.voice, at: now, since: judged.since) { await act(a) }
            if turns.userIsTalking, !turns.agentSpeaking, !checking, now - doubted > 0.5, gate.isDoubtful(since: beganAt - rested, who) { doubted = now; check() }
            // They may have begun to type while it waited for something, and then nothing is left here.
            if resting { return }
        }
        leftover.removeFirst(min(i, leftover.count))
        await followReply()
    }

    /// Someone answering "yeah" to a question that is just ending means it as an answer, so the floor is already theirs then.
    private func agentHasFloor() async -> Bool {
        guard let r = reply, r.audible, r.stopped == nil else { return false }
        if r.generated, await mouth.done { return false }
        let left = await mouth.secondsLeft
        if left > 1.2 { return true }
        return !(await mouth.said.hasSuffix("?"))
    }

    nonisolated static let times = ProcessInfo.processInfo.environment["TALK_TIMES"] != nil
    private func clock(_ what: String) { if Self.times { print(String(format: "T %7.2f  %+.2f", now, now - voiceEnded), what) } }
    func act(_ action: TurnTaker.Action) async {
        clock("\(action)")
        if ending { return }
        switch action {
        case .began:
            interruptedSpeech = false
            if let desk {
                if now - warmed > 60 { warmed = now; desk.warm() }
                // So that it knows how the tasks stand by the time they have finished speaking.
                if now - looked > 2 { look() }
            }
            latest = ""; beganAt = now; maybes = 0; if !(reply?.news != nil && isOthers) { lowered = true; speaker.volume(0.25) }
            await ears.utteranceBegan(gate.noisy ? who.talkingSince.map { heardFor - Double($0) / 1000 } ?? 0.1 : 0.1)
            // A reply that is just about to be heard waits for a gap.
            if let r = reply, r.committed != nil, !r.audible { await mouth.hold() }
        case .check: check()
        case .dismissed:
            // It had taken a noise for words, and has looked again.
            if let r = reply, r.committed == nil { r.task?.cancel(); reply = nil; await mouth.stop() }
            await keep(latest, await ears.span()); await ears.forget()
            speaker.volume(1); lowered = false
            if await mouth.audible { tell(.carriedOn) }
        case .interrupt:
            if let id = reply?.id {
                interruptedSpeech = true // Even the first word may have been cut short.
                let played = await mouth.heard, said = await mouth.said
                // Something may have happened to it meanwhile.
                guard let r = reply, r.id == id else { break }
                let heard = r.stopped ?? played
                lastSaid = said; r.task?.cancel(); reply = nil; await mouth.stop(); if !heard.isEmpty { agentEnded = now; if r.news?.isDoing != true { lastSpoken = now }; toldNews = false; echoUntil = -60; justBegun = false }
                if r.ends { farewell = now }
                if let n = r.news, !heard.isEmpty {
                    // They hardly heard it, so it comes again, but not for ever.
                    cuts += 1; if let n = onceMore(n, heard, said) { news.insert(n, at: 0) }
                    let most = SpokenText.words(heard).count * 2 >= SpokenText.words(said).count
                    history.append(Said(user: [], agent: heard + "—", byHaiku: false, fromTask: true, about: most ? about(n) : nil)); hasEnded(r, heard); if most { haveHeard([n], byItself: true) }; tell(.agent(heard + "—", nil)); tell(.interrupted)
                } else if isDone(r) { settle(r, heard, said); justBegun = !r.started.isEmpty
                } else if SpokenText.words(heard).count <= SpokenText.words(r.filler).count || now - (r.committed ?? now) < 2 || !r.carriedOut && (r.acting || !r.orders.isEmpty) {
                    // They were only pausing, or haven't had an answer yet: what they say now goes with the same question. Nothing they want done gets lost.
                    takeBack(r); tell(.listening); if r.news == nil { tell(.dropped(heard, r.source)) }
                } else { leave(r, heard, said) }
            }
            speaker.volume(1); lowered = false
        case .prepare(let text):
            if errands.busy.isEmpty, SpokenText.words(text) == ["stop"] { return }
            // Somebody else already goes on, but the last question still gets its answer. Whoever calls it by name comes first.
            if let r = reply, r.committed != nil, !r.audible, someoneElse(than: r), Addressed.called(text) != true { return }
            await think(text, early: true)
        case .abandon:
            if let r = reply, r.committed == nil { r.task?.cancel(); reply = nil; await mouth.stop() }
        case .aside(let text): await setAside(text)
        case .commit(let text):
            commits += 1; speaker.volume(1); lowered = false; committing = true; defer { committing = false }
            await keep(text, await ears.span())
            // "Stop" is about what it is saying. When it hasn't been saying anything, it is about the task.
            // "Pause", when it was quiet, is about the music.
            let toIt = beganAt < agentEnded + 0.7, music = !toIt && desk != nil && errands.can.contains(.media) && QuickWords.wish(text)?.pauses == true
            if StopWord.ends(text), !music, errands.busy.isEmpty || !justBegun && toIt {
                news.removeAll { $0.again || now - $0.cut < 4 }
                for t in reply?.started ?? [] { withdraw(t) }
                let bare = SpokenText.words(text) == ["stop"]
                let question = nameQuestion != nil || fileQuestion != nil || errands.openQuestion != nil || KeepListening.endsInQuestion(history.last?.agent ?? "")
                if StopWord.drops(text), question {
                    if nameQuestion == nil { dropQuestion() }
                    fileQuestion = nil; lastSaid = ""
                    history.append(Said(user: [Line(person: who.several ? 0 : 1, text: text)], agent: "", byHaiku: false))
                }
                isGiven = false; nameQuestion = nil; lastUserWord = now
                let checkPlayer = bare && !question && !toIt && !interruptedSpeech && reply?.audible != true && errands.open.isEmpty && errands.front && errands.can.contains(.media)
                reply?.task?.cancel(); reply = nil; carried = []; await mouth.stop()
                let span = await ears.span(); await ears.forget()
                tell(.user(text)); tell(.listening)
                if checkPlayer, let desk, await brain.takesTasks {
                    // The media key toggles playback. Ask about sound now, even when the last task started music.
                    let turn = commits
                    guard (try? await desk.ask(.playing).playing) == true, !ending, !resting, commits == turn,
                          reply == nil, errands.open.isEmpty, self.desk != nil else { return }
                    lastID += 1
                    let id = lastID, lines = [Line(person: who.several ? 0 : 1, text: text)]
                    reply = Reply(id: id, words: text, span: span, user: lines, asides: 0, new: lines, source: .mac, committed: voiceEnded, began: beganAt, thought: true)
                    guard await isMine(id, owed: false) != nil, reply?.id == id else { return }
                    reply!.orders = [.start("Pause the music.", name: "the music")]
                    tell(.thinking); Task { await carryOut() }
                }
                return
            }
            let leaving = farewell.map { now - $0 < 20 } ?? false; farewell = nil
            if leaving, Goodbye.isPolite(text) {
                reply?.task?.cancel(); reply = nil; carried = []; await mouth.stop(); await ears.forget()
                tell(.user(text)); tell(.goodbye); return
            }
            if let r = reply, r.committed != nil, !r.audible, r.mine == true, givenUp > 0, someoneElse(than: r), Addressed.called(text) != true { await setAside(text); return }
            if reply == nil || reply!.committed != nil || !TurnTaker.same(reply!.words, text) { await think(text) }
            await ears.forget()
            reply?.committed = voiceEnded; reply?.decided = real
            tell(.user(reply.map { $0.sorted ? Line.render($0.user, labels: who.several) : text } ?? text)); if let p = reply?.problem { tell(.problem(p)) }
            if reply?.mine == false { await letBe(); return }
            // They began to type at that very moment. What they asked for still gets done, but nothing is said.
            if resting, let r = reply { reply!.onlyActs = true; if r.thought, r.orders.isEmpty { await dropAnswer(r.id) } else { Task { await carryOut() } }; return }
            // On its own, because it waits for Understudy, and the ears must not.
            tell(.thinking); await mouth.release(); Task { await carryOut() }
        }
    }

    /// Whoever talks now isn't the one who spoke last before this reply.
    private func someoneElse(than r: Reply) -> Bool {
        guard who.several, let span = r.span, let last = who.turns(from: span.start, to: span.end).max(by: { $0.end < $1.end }) else { return false }
        return who.stretches.first { $0.start > last.end }.map { $0.voice != last.voice } ?? false
    }

    private func setAside(_ text: String) async {
        let span = await ears.span(); await keep(text, span); await ears.forget()
        speaker.volume(1); lowered = false
        unfinished.append(Task { let lines = await ears.lines(span, words: text); let real = lines.filter { !Echo.isOwn($0.text, spoken: lastSaid, asking: KeepListening.endsInQuestion(lastSaid)) }; asides += real; remember(real) })
    }
    /// News that was cut off. Nil: they have heard it, or it was cut off often enough. "About the—" doesn't count as heard.
    private func onceMore(_ n: News, _ heard: String, _ said: String) -> News? {
        // "About the train prices:" is only how it begins.
        let lead = said.hasPrefix("About ") ? said.firstIndex(of: ":").map { SpokenText.words(String(said[..<$0])).count } ?? 0 : 0
        if case .doing = n.what { return nil }
        let words = max(0, SpokenText.words(heard).count - lead), all = SpokenText.words(said).count - lead; var n = n; n.cut = now
        clock("news cut off after \(words) of \(all) words, before that \(n.tries) times")
        // Whoever goes on to something else with it doesn't get it again, see `followReply`. Otherwise it was a noise or a video, and it comes once more, in a few words.
        if words * 2 >= all && !n.unfinished || n.brief || n.tries > 4 { return nil }
        if words > 3 { n.again = true }; n.tries += 1
        return n
    }
    /// What they want to hold or stop was over before they said so.
    private func over(_ task: Int?) -> String? {
        guard let it = errands.results.last(where: { task == nil ? !$0.told : $0.task == task }), task != nil || errands.open.isEmpty else { return nil }
        return it.state == "done" ? "That one's already done." : "That one's already over."
    }
    /// What they wanted from Understudy has been done, heard or not, so it must not be done again. When they go on about it at once, the task keeps running and gets the rest too.
    private func isDone(_ r: Reply) -> Bool { r.carriedOut && (!r.asksForFile && !r.asksForName && (r.pressed == nil || r.needs == nil) || r.audible) && (r.started.isEmpty || errands.front || now - (r.committed ?? now) > 2) }
    /// An answer that was cut off after this much, and nothing else.
    private func leave(_ r: Reply, _ heard: String, _ said: String) {
        if r.news == nil, r.mine == true { lastUserWord = max(lastUserWord, r.committed ?? now) }
        history.append(Said(user: r.user, agent: heard + "—", byHaiku: r.source == .haiku, fromTask: r.fromTask, done: r.done, marked: r.marked, note: r.note)); remember(r.new, heard + "—", r.note); hasEnded(r, heard); isOver(r, heard)
        if SpokenText.words(heard).count * 2 > SpokenText.words(said).count { hasTold(r, heard) }
        tell(.agent(heard + "—", r.source)); tell(.interrupted)
    }
    private func settle(_ r: Reply, _ heard: String, _ said: String) {
        // News it told along with that comes again if they hardly heard it.
        if heard.isEmpty { news.insert(contentsOf: r.told, at: 0) }
        else if SpokenText.words(heard).count * 2 < SpokenText.words(said).count { news.insert(contentsOf: r.told.compactMap { onceMore($0, heard, said) }, at: 0) }
        else { haveHeard(r.told) }
        let all = heard.isEmpty ? said : heard + "—"
        if r.news == nil, r.mine == true { lastUserWord = max(lastUserWord, r.committed ?? now) }
        history.append(Said(user: r.user, agent: all, byHaiku: r.source == .haiku, fromTask: r.fromTask, done: r.done, marked: r.marked, note: r.note)); remember(r.new, all, r.note); hasEnded(r, heard); isOver(r, said)
        carried = []; undecided = []; asides.removeFirst(min(r.asides, asides.count))
        if heard.isEmpty { tell(.dropped("", nil)) } else { tell(.agent(all, r.source)) }; tell(.interrupted)
    }
    /// A task that was begun too early. Nothing more is heard of it. If the line is down, it's stopped as soon as it is back.
    private func withdraw(_ t: Int) {
        errands.open.removeAll { $0.task == t }; withdrawn.insert(t); unstopped.insert(t)
        if let desk { Task { if (try? await desk.ask(.stop(t))) != nil { unstopped.remove(t) } } }
    }
    /// The question behind a reply that wasn't heard is still open.
    private func takeBack(_ r: Reply) {
        if let n = r.news { if case .doing = n.what { return }; news.insert(n, at: 0); return }
        // The question about the name comes again together with what they asked for. Unless it was asked for the second time: then only that is open.
        if r.asksForName { if nameQuestion?.spelled == true { return }; nameQuestion = nil }
        // The answer to that question goes on, so it is open again.
        if var q = r.settled { q.at = now; nameQuestion = q; confirmed.removeAll { $0 == q.doubt }; refused.removeAll { $0 == q.doubt } }
        news.insert(contentsOf: r.told, at: 0)
        // What has been changed, stopped or finished stays that way. The models see it before what they say next, so that it isn't done a second time.
        let finished = r.started.map { t in errands.results.contains { $0.task == t && $0.state == "done" } }; var begun = finished[...]
        let done = r.done.filter { !$0.hasPrefix(Self.newTask) || begun.popFirst() == true }
        if let last = history.indices.last { history[last].done += done } else if !done.isEmpty { history.append(Said(user: r.user, agent: "", byHaiku: false, done: done)) }
        // Any other wasn't the whole task yet, so what they say now starts a new one.
        for (t, isOver) in zip(r.started, finished) where !isOver { withdraw(t) }
        // If somebody else has turned up since, it may have been meant for them. What they said to each other stays marked as that.
        if r.mine == true { lastUserWord = max(lastUserWord, r.committed ?? -60) }
        if r.mine == true, !(r.alone && who.several) { if r.carried.isEmpty { carriedBy = voice(in: r.span) }; carried = Line.joined(r.carried + r.new); owes = r.sure } else { undecided += r.new }
    }

    /// The answer to the question which file they mean. It is settled here: no model decides about it, and none hears what was found.
    /// Nil: they said something else.
    private func aboutFile(_ id: Int) -> [Brain.Event]? {
        guard let q = fileQuestion, q.heard, let r = reply, r.id == id else { return nil }
        // It has asked something else since, and "the second one" is about that.
        if q.isBehind, KeepListening.endsInQuestion(lastSaid) || isOlder(q) { return nil }
        func answer(_ l: [Line]) -> Files.Answer { l.isEmpty ? .other : Files.answer(l.map(\.text).joined(separator: " "), q.found) }
        func say(_ text: String) -> [Brain.Event] { reply!.asksForFile = true; reply!.note = "(You asked again which file they mean.)"; return [.source(.mac), .text(text)] }
        let all = r.carried + r.new, theirs = who.several ? all.filter { $0.person == q.person && q.person != 0 } : all, got = answer(theirs)
        if got == .other {
            // Somebody else can't say it for them.
            guard who.several, theirs.isEmpty, case .this = answer(r.new), q.bare else { return nil }
            return say(r.new.allSatisfy { $0.person == 0 } ? "I didn't catch who said that. Please say it once more, with the name of the file." : "I need to hear that from the person who asked for it.")
        }
        // "Okay", "no" or "yes, and …" is about what has been said in between.
        if q.isBehind {
            if got == .no ? q.since > 0 : Files.isMere(theirs.map(\.text).joined(separator: " ")) { return nil }
            if case .this(_, let more) = got, !more.isEmpty { return nil }
        }
        else if case .this(_, let more) = got, more.isEmpty, !q.bare || now - q.at > 60, SpokenText.words(theirs.map(\.text).joined(separator: " ")).count < 3 { return nil }
        switch got {
        case .this(let n, let more): return [.source(.mac), .order(.confirm(n, more: more))] + q.rest.map { .order($0) }
        case .which: return say("Which one, the first or the second?")
        case .no: reply!.dropsFile = true; reply!.note = "(You asked them what else the file could be called.)"; return [.source(.mac), .text("Okay. What else could it be called?")]
        case .other: return nil
        }
    }
    /// Remembers what they asked for, for its names.
    private func asked(_ task: Int, for goal: String) { if requestsOf.insert(task).inserted, !requests.contains(goal) { requests = Array(([goal] + requests).prefix(20)) } }
    private static func edited(_ o: Brain.Errand, _ f: (String) -> String) -> Brain.Errand {
        guard case .start(let goal, let name, let after, let previous, let later, let file, let hidden) = o else { return o }
        return .start(f(goal), name: f(name), after: after, previous: previous, later: later, file: file, background: hidden)
    }
    private static func named(_ orders: [Brain.Errand]) -> String { orders.compactMap { if case .start(let g, _, _, _, _, _, _) = $0 { "“\(g.prefix(300))”" } else { nil } }.joined(separator: ", ") }
    /// One that waits for an answer, with the numbers of those it comes after that have gone out already.
    private static func waiting(_ o: Brain.Errand, behind before: [Int?]) -> Brain.Errand {
        guard case .start(let goal, let name, let after, let previous, let later, let file, let hidden) = o else { return o }
        let b = Understudy.behind(previous, of: before); return .start(goal, name: name, after: after + b.tasks, previous: b.waiting, later: later, file: file, background: hidden)
    }
    /// The name to ask about before this can go out, if there is one.
    private func doubt(_ goal: String) -> SoundsAlike? {
        guard QuickWords.wish(goal) == nil, let d = SoundsAlike.doubt(goal, recent: requests) else { return nil }
        return refused.contains { $0.heard.lowercased() == d.heard.lowercased() } || confirmed.contains(d) && d.fits(goal, requests) ? nil : d
    }
    /// With the names in it that they have confirmed before, where it is about the same thing. `name`: the one that was put right.
    private func putRight(_ o: Brain.Errand) -> (order: Brain.Errand, name: String?) {
        guard case .start(let goal, _, _, _, _, _, _) = o else { return (o, nil) }
        var order = o, name: String?
        for c in confirmed where c.fits(goal, requests) { let new = Self.edited(order, c.corrected); if new != order { order = new; name = c.name } }
        return (order, name)
    }
    /// A name in one of these tasks may have been misheard. What they have confirmed before is put right without asking where it is about the same thing, and it says so.
    /// `held`: those that wait for their answer. The others needn't.
    private func aboutNames(_ orders: inout [Brain.Errand]) -> (put: String?, doubt: SoundsAlike?, held: Set<Int>) {
        var put: String?, found: SoundsAlike?, held: Set<Int> = []; let heard = reply?.words ?? ""
        for i in orders.indices {
            guard case .start(let goal, _, _, _, _, _, _) = orders[i] else { continue }
            let right = putRight(orders[i]); orders[i] = right.order; put = right.name ?? put
            // Claude knows the conversation and may have put it right by itself. They should hear that too.
            for c in confirmed where c.corrected(heard) != heard && c.corrected(goal) == goal && SpokenText.words(goal).contains(c.name.lowercased()) { put = c.name }
            if case .start(let now, _, _, _, _, _, _) = orders[i], let d = doubt(now) { found = found ?? d; held.insert(i) }
        }
        guard found != nil else { return (put, nil, []) }
        // One question at a time, so what may need one about a file waits too, and so does whatever comes after something that waits.
        for i in orders.indices { if case .start(_, _, _, let previous, _, let file, _) = orders[i], file != nil || (max(0, i - previous)..<i).contains(where: held.contains) { held.insert(i) } }
        return (put, found, held)
    }
    /// The answer to "Garmin?". It is settled here. Nil: they said something else.
    private func aboutName(_ id: Int) -> [Brain.Event]? {
        guard let q = nameQuestion, let r = reply, r.id == id else { return nil }
        let all = r.carried + r.new, theirs = who.several && q.person != 0 ? all.filter { $0.person == q.person } : all
        guard !theirs.isEmpty else { return nil }
        let said = theirs.map(\.text).joined(separator: " "); var got = q.doubt.answer(said)
        // When only the second reading has a no or a stop, the task goes out neither way. (Among several people it isn't known here what the first one was for each of them.)
        if !who.several, got != q.doubt.answer((r.carried.map(\.text) + [r.words]).joined(separator: " ")) { switch got { case .yes, .no: got = .drop; default: break } }
        // Nobody can say yes to a name they haven't heard. A mere no is about all of it then.
        if !q.heard { switch got { case .yes, .unclear: return nil; case .no where !SpokenText.words(said).contains(q.doubt.heard.lowercased()): got = .drop; default: break } }
        switch got {
        case .yes(let more):
            reply!.name = NameEnd(confirmed: q.doubt); reply!.behind = q.behind
            var orders = q.orders.map { Self.edited($0, q.doubt.corrected) }; let asked = orders.indices.first { orders[$0] != q.orders[$0] } ?? 0
            if !more.isEmpty, case .start(let goal, let name, let after, let previous, let later, let file, let hidden) = orders[asked] { orders[asked] = .start(SpokenText.followed(goal, more), name: name, after: after, previous: previous, later: later, file: file, background: hidden) }
            return [.source(.mac)] + orders.map { .order($0) }
        case .no: reply!.name = NameEnd(refused: q.doubt); reply!.behind = q.behind; return [.source(.mac)] + q.orders.map { .order($0) }
        case .unclear where !q.spelled:
            var again = q; again.spelled = true; again.at = now; reply!.name = NameEnd(open: again); reply!.asksForName = true; reply!.note = "(You asked once more whether they meant \(q.doubt.name).)"; return [.source(.mac), .text(q.doubt.spelled)]
        // They insist on it.
        case .unclear: reply!.name = NameEnd(refused: q.doubt); reply!.behind = q.behind; return [.source(.mac)] + q.orders.map { .order($0) }
        case .drop: reply!.name = NameEnd(); reply!.behind = q.behind; let left = others(q); return [.source(.mac)] + (left.isEmpty ? [.text("Okay, I'll leave it.")] : left.map { .order($0) })
        case .other: return nil
        }
    }
    /// They said something else to it instead. "No, Polar" is for the models, who see the whole of it; otherwise what they asked for goes out as it was heard.
    /// Returns what the models should know instead of the question, if it goes out.
    private func leaveName(_ id: Int) -> String? {
        guard let q = nameQuestion, let r = reply, r.id == id else { return nil }
        if case .other(not: true) = q.doubt.answer((r.carried + r.new).map(\.text).joined(separator: " ")) { reply!.name = NameEnd(); reply!.behind = q.behind; reply!.orders = others(q) + r.orders; return nil }
        reply!.name = NameEnd(refused: q.doubt, sent: true); reply!.behind = q.behind; reply!.orders = q.orders + r.orders
        return Self.goesOut(q)
    }
    /// Nobody has answered it. Then the task goes out as it was heard, rather than not at all. If they have confirmed that name before, it goes out with that.
    private func sendAsHeard() async {
        guard let q = nameQuestion, reply == nil, !checking, now - max(q.at, agentEnded) > (turns.userIsSpeaking ? 20 : 8) else { return }
        let known = confirmed.contains(q.doubt); if !known { refused.append(q.doubt) }
        lastID += 1; let id = lastID, none = Line(person: 0, text: "…")
        reply = Reply(id: id, words: "", span: nil, user: [none], asides: 0, sorted: true, marked: "(They didn't answer that, so what they had asked for went out \(known ? "with \(q.doubt.name), as before" : "the way you had heard it").)", new: [], mine: true, alone: true, committed: now, orders: known ? q.orders.map { Self.edited($0, q.doubt.corrected) } : q.orders, thought: true); reply!.behind = q.behind; reply!.settled = q; reply!.puts = known ? q.doubt.name : nil; nameQuestion = nil
        await mouth.begin(held: false); Task { await carryOut() }
    }
    /// Whoever is one of these keeps the microphone open by talking. A new voice comes in only with something that was found to be meant for it (`isMine`), and never with a mere greeting.
    private func noteTalker(_ r: Reply) {
        if let v = r.carried.isEmpty ? voice(in: r.span) : carriedBy, talkers.isEmpty || !r.done.isEmpty || !Goodbye.isPolite(r.words) && !Addressed.isGreeting(r.words) { talkers.insert(v) }
    }
    /// Said by a voice that hasn't talked with it yet, however short: a video, somebody else in the room, or its own voice from the loudspeaker. Now and then it is one of them after all, whom the tracker takes for new,
    /// so it is looked at and not dropped. (Of 52 short answers in public recordings none got a new voice.)
    private func isStranger(_ s: Ears.Span?) -> Bool {
        guard rests, !talkers.isEmpty, let s else { return false }
        return voice(in: s).map { !talkers.contains($0) } ?? (who.judged >= s.end - 250)
    }
    private func isStranger(_ id: Int) -> Bool { reply?.id == id && isStranger(reply?.span) }
    /// They have been answered. Whether that was something to do decides how long the microphone stays open.
    private func isOver(_ r: Reply, _ said: String) {
        guard r.news == nil, !r.user.isEmpty else { return }
        // It has asked for the answer to a task's question once more, so that one stays open. After the second time they say all of it anew.
        let open = r.asksAgain.flatMap { a in errands.results.firstIndex { $0.task == a.task } }
        for i in errands.results.indices where errands.results[i].told { if i == open ? errands.results[i].isLastTry : !r.started.isEmpty { errands.results[i].settled = true }; errands.results[i].since += 1 }
        // Next to a question about a file or a name it has told them to say all of it anew, so that one is closed.
        if let open { if r.asksForFile || r.asksForName { errands.results[open].settled = true } else { errands.results[open].askedAgain = true; errands.hasAsked(open) } }
        leftAlone = false
        if r.mine == true { noteTalker(r) }
        if r.carriedOut, !r.asksForFile, !r.done.isEmpty, !KeepListening.endsInQuestion(said) {
            // After "no, wait" they are about to say what they want instead.
            isGiven = !r.done.allSatisfy { $0.hasPrefix(Self.onHold) }; entrusted = true
            if let v = r.carried.isEmpty ? voice(in: r.span) : carriedBy { askedBy = v; noteTalker(r) }
        }
        // "Thanks" changes nothing about that.
        else if !(isGiven && Goodbye.isPolite(r.words)) { isGiven = false }
    }
    private func isTheirs(_ id: Int) { if reply?.id == id { reply!.mine = true; reply!.sure = true; reply!.alone = !who.several } }
    /// They have heard this much of a reply. A question about a file stands until something else is talked about.
    private func hasEnded(_ r: Reply, _ heard: String) {
        if r.asksForName, let q = nameQuestion, r.stopped == nil || heard.contains(q.doubt.name) { nameQuestion!.heard = true }
        if r.news == nil, r.orders.isEmpty, KeepListening.givesUp(r.words) { dropQuestion() }
        guard let q = fileQuestion else { return }
        if r.asksForFile {
            if q.found.allSatisfy({ heard.contains($0.name) }) { fileQuestion!.heard = true }
            fileQuestion!.isAsked(now, errands); return
        }
        fileQuestion!.bare = false; fileQuestion!.isBehind = true
        // They haven't said anything to it. What a task has brought only came in between.
        if r.news != nil { fileQuestion!.isDue = !q.askedAgain && q.since == 0; return }
        fileQuestion!.since += 1
        // A new task settles it, unless that comes from their answer to what another one has asked since.
        if !q.heard || r.dropsFile || !r.started.isEmpty && !isOlder(q) || fileQuestion!.since > 2 || KeepListening.givesUp(r.words) { fileQuestion = nil }
    }
    /// They want nothing of what a task has asked, unless the question about a file came after that.
    private func dropQuestion() {
        guard fileQuestion.map(isOlder) ?? true, let t = errands.openQuestion?.task, let i = errands.results.firstIndex(where: { $0.task == t }) else { return }
        errands.results[i].settled = true
    }
    /// A task has asked something after it, and that is still open.
    private func isOlder(_ q: FileQuestion) -> Bool { errands.openQuestion.map { $0.asked > q.asked } ?? false }
    /// A result came between the question about a file and their answer: it asks once more, in a few words, when nothing else is open.
    private func askForFileAgain() async {
        guard let q = fileQuestion, reply == nil else { return }
        if now - q.at > Self.unanswered { fileQuestion = nil; return }
        guard q.isDue, !resting, news.isEmpty, nameQuestion == nil, !isOlder(q), !checking, !turns.userIsTalking, now - wokeAt >= 4, now - max(agentEnded, turns.lastSyllable) > Self.breath else { return }
        fileQuestion!.isDue = false; fileQuestion!.askedAgain = true; fileQuestion!.isAsked(now, errands)
        lastID += 1; let id = lastID
        reply = Reply(id: id, words: "", span: nil, user: [], asides: 0, sorted: true, new: [], mine: true, alone: true, committed: now, asksForFile: true, note: "(You asked again which file they mean.)")
        await mouth.begin(held: false); await say(q.heard ? Files.again(q.found) : Files.question(q.found, home: files?.home ?? ""), id)
        if reply?.id == id { reply!.generated = true }
    }

    /// With several people it only answers what was said to it. False: it has nothing to say.
    /// Nil: it isn't, or there is nothing to answer any more. `sure`: it needs no second look.
    private func isMine(_ id: Int, owed: Bool) async -> (Bool, sure: Bool)? {
        guard let r = reply, r.id == id else { return nil }
        let stranger = isStranger(r.span)
        // Its own voice, from the loudspeaker. Or a video that begins: "Welcome back."
        if stranger, r.began < agentEnded + 0.5 && Echo.matches(r.words, spoken: lastSaid) || isKept && Addressed.isGreeting(r.words) && Addressed.called(r.words) != true { reply!.mine = false; reply!.sure = true; if reply!.committed != nil { await letBe() }; return nil }
        if stranger, !who.several { reply!.new = r.new.map { Line(person: 0, text: $0.text, start: $0.start) } }
        // In a call with somebody else, too, not everything they say is meant for it.
        var mine = !who.several && !stranger && !r.cutShort && !(elsewhere && isKept && lastUserWord > wokeAt) || owed || !onlyWhenSpokenTo(), sure = owed && owes
        if !mine, let r = reply {
            let said = (undecided + r.new).map { Addressed.Said(who: Line.render([Line(person: $0.person, text: "")], labels: true).replacingOccurrences(of: ": ", with: ""), text: $0.text) }, before = recent
            mine = said.contains { Addressed.called($0.text) == true }; sure = mine
            // Several people can have spoken in one go. One of the last three things said will do.
            if !mine {
                (mine, sure) = await withTaskGroup(of: (Bool, sure: Bool).self) { [brain] g in
                    for n in said.indices.suffix(3) { g.addTask { await brain.isMeant(before + said[...n]) } }
                    for await a in g where a.0 { g.cancelAll(); return a }
                    return (false, true)
                }
                guard reply?.id == id, !Task.isCancelled else { return nil }
            }
        }
        reply!.mine = mine; reply!.sure = sure; reply!.alone = !who.several
        if !mine, reply!.committed != nil { await letBe() }
        return mine ? (mine, sure) : nil
    }

    /// Tells Understudy what the person wants, once they have finished speaking, and says what came of it.
    private func carryOut() async {
        guard let r = reply, r.committed != nil, !r.sending, let first = r.orders.first, r.thought || goesAhead(first) else { return }
        reply!.sending = true; settleName()
        if r.onlyActs { reply!.onlyActs = false; await mouth.release(); guard reply?.id == r.id else { return } }
        var kept: [Brain.Errand] = [], answers: [String] = [], begun: [Understudy.Reply] = [], sent: [Int?] = [], unsent: [Brain.Errand] = [], after = false, late = false, ask = "", lost = false
        func job(_ task: Int, _ goal: String, _ got: Understudy.Reply, _ name: String) -> Understudy.Job { signs[task] = (now, nil); var j = Understudy.Job(task: task, goal: goal, state: got.state ?? .working, line: got.line, name: name); if got.background { j.background = true }; if got.state == .paused { j.later = true }; return j }
        func did(_ what: String) { tell(.task(what)); if reply?.id == r.id { reply!.done.append(what) } else if let last = history.indices.last { history[last].done.append(what) } }
        func name(_ t: Int?) -> String { t.map { t in errands.open.first { $0.task == t }.map(Understudy.called) ?? "task \(t)" } ?? "everything" }
        // "There is no such task" is an answer. Anything else means that nothing has changed.
        func done(_ r: Understudy.Reply) throws -> [Int] { if let e = r.error, !e.contains("no such task") { throw TalkError("That didn't work, so nothing has changed. Please have a look at the screen.") }; return r.which }
        /// False: they went on speaking meanwhile, so that wasn't all of it.
        func begin(_ goal: String, _ called: String, after behind: [Int], later: Bool, background: Bool, _ found: Files.Found?, answer: (task: Int, words: String)? = nil) async throws -> Bool {
            guard let desk, await brain.takesTasks else { throw TalkError("Tasks are switched off.") }
            // An answer to a task about a file goes on with that file. Where it is stays hidden there, too.
            let file = found ?? answer.flatMap { filed[$0.task]?.file }
            let whole = file.map { goal + " The file they mean is: " + Files.path($0, home: files?.home ?? "") } ?? goal
            // The second thing they said in one go comes behind the first, and doesn't push it away.
            // So does one they add right after: "…and also…".
            let joined = r.behind ?? lastBegun.flatMap { l in now - l.at < 8 && errands.open.contains { $0.task == l.task } && Understudy.goesOn(r.new.last?.text ?? "") ? l.task : nil }
            let first = behind.isEmpty && !later ? begun.last?.task ?? joined : nil
            // "Bring back the tab I just closed and print it": that has to wait until it is there. Also when it has just come up, or didn't: otherwise it would be about the page from before.
            let waits = first.flatMap { t in lastBegun?.task == t ? lastBegun?.goal : errands.open.first { $0.task == t }?.goal }.map { Understudy.isAboutWhatComes(goal, after: $0) } ?? false
            clock("HANDED OVER"); let handed = real, times = reply?.id == r.id ? reply : nil; var got = Understudy.Reply(error: "")
            // In their own words to the one that asked, which knows what they could choose from.
            if let answer { got = try await desk.ask(.task(answer.words, with: first, later: later, background: background, answers: answer.task)) }
            // That was too long ago. Then it takes the whole of it, and "the second one" says nothing there. With any other reason that would be refused, too.
            if answer == nil || got.error.map(Understudy.isTooLate) == true {
                if let answer, KeepListening.isOnlyAPlace(answer.words) { ask = "That was a while ago. Which one was it, by name?"; return true }
                got = try await desk.ask(.task(whole, after: waits ? [first].compactMap(\.self) : behind, with: waits ? nil : first, later: later, background: background))
            }
            guard got.error == nil, let task = got.task else { throw TalkError(got.error.map(Understudy.isFull) == true ? "There's too much in line already, so I can't take that right now." : "The task wasn't taken.") }
            // Only numbers, so that a real call shows how long it took.
            if let t = times, let spoken = t.committed, let ordered = t.ordered, let decided = t.decided {
                logTimes("Talk Back: a task, in seconds after the last sound: order complete %.2f, certain that they had finished %.2f, handed over %.2f, taken %.2f; %@ Claude, number %d of this sentence", ordered - spoken, decided - spoken, handed - spoken, real - spoken, t.source == .haiku ? "with" : "without", t.started.count + 1)
            }
            guard reply?.id == r.id else { withdraw(task); return false }
            if let file { filed[task] = (goal, file) } else if Understudy.isGoOn(goal), let old = errands.results.last.flatMap({ filed[$0.task] }) { filed[task] = old }
            asked(task, for: goal); lastBegun = (task, now, goal); reply!.started.append(task); begun.append(got); sent.append(task); after = after || !behind.isEmpty; late = late || later; given[task] = history.count; names[task] = called
            errands.open.removeAll { $0.task == task }; errands.open.append(job(task, goal, got, called)); did(Self.newTask + goal)
            return true
        }
        var put = r.puts, doubt: SoundsAlike?
        do {
            // While the rest of the answer is still being written: whatever stands by itself goes out at once.
            var n = 0
            while reply?.id == r.id, !reply!.thought {
                if n < reply!.orders.count {
                    guard goesAhead(reply!.orders[n]) else { break }
                    var one = [reply!.orders[n]]; let names = aboutNames(&one); if !names.held.isEmpty { break }; put = names.put ?? put; n += 1; changes += 1
                    if case .start(let goal, let called, _, _, _, _, _) = one[0] { guard try await begin(goal, called, after: [], later: false, background: false, nil) else { return }; dropHalfHeard() }
                } else { try? await Task.sleep(for: .milliseconds(10)) }
            }
            while reply?.id == r.id, !reply!.thought { try? await Task.sleep(for: .milliseconds(10)) }
            guard reply?.id == r.id else { return }
            var orders = Array(reply!.orders.dropFirst(n)), held: Set<Int>, right: String?; (right, doubt, held) = aboutNames(&orders); put = right ?? put
            for (i, order) in orders.enumerated() {
                guard reply?.id == r.id else { return }
                // It waits for their answer. If it was to come after one that goes out now, that stays so.
                if held.contains(i) { kept.append(Self.waiting(order, behind: sent)); sent.append(nil); continue }
                guard let desk else { throw TalkError("Tasks are switched off.") }
                if !errands.full, let no = Self.notYet(order) { answers.append(no); continue }
                changes += 1
                switch order {
                case .start(let goal, let called, let wait, let previous, let later, let file, let hidden):
                    let was = sent.count; defer { if sent.count == was { sent.append(nil) } }
                    let before = Understudy.behind(previous, of: sent), behind = wait + before.tasks
                    // It comes after one with a file that they have to name first.
                    if before.waiting > 0 { unsent.append(Self.waiting(order, behind: sent)); continue }
                    var theirs: Files.Found?
                    if let file, let files {
                        if reply!.asksForFile { ask += " One file at a time, so ask me for the other one after that."; continue }
                        let (found, sure) = await files.find(file), person = (r.carried + r.new).last { $0.person != 0 }?.person ?? 0
                        guard reply?.id == r.id else { return }
                        if found.isEmpty, Files.isSurely(file) { ask = Files.missing(file); reply!.note = "(You told them that there is no file with that name on this Mac, and asked what else it could be called.)"; continue }
                        if sure, Files.isClear(file, found, home: files.home) { theirs = found[0] } else if !found.isEmpty {
                            fileQuestion = FileQuestion(goal: goal, called: called, after: behind, later: later, background: hidden, found: found, person: person, at: now)
                            ask = Files.question(found, home: files.home); reply!.asksForFile = true; reply!.note = "(You told them which file you found, and asked whether that's the one they mean.)"; continue
                        }
                    }
                    guard try await begin(goal, called, after: behind, later: later, background: hidden, theirs) else { return }
                    dropHalfHeard()
                case .answer(let task, let words, let whole, let later, let hidden):
                    guard try await begin(whole, names[task] ?? "", after: [], later: later, background: hidden, nil, answer: (task, words)) else { return }
                    dropHalfHeard()
                case .confirm(let n, let more):
                    guard let q = fileQuestion, q.found.indices.contains(n) else { answers.append("Please tell me once more what you'd like me to do with that file."); continue }
                    let goal = more.isEmpty ? q.goal : SpokenText.followed(q.goal, more)
                    guard try await begin(goal, q.called, after: q.after, later: q.later, background: q.background, q.found[n]) else { return }
                case .change(let task, let change):
                    // Over in the meantime: then it takes a new one, but only if they want that.
                    if try await desk.ask(.tell(task, change)).error != nil { answers.append("That one's already over. Shall I start again with that?"); lost = true; continue }
                    did("Change to \(name(task)): \(change)"); answers.append("Okay, I'll go with that.")
                    // "No, wait." "Make it Berlin.": that was what they wanted to say, so it goes on.
                    if let at = heldAt[task], now - at < 120, !orders.contains(where: { if case .resume = $0 { true } else if case .pause = $0 { true } else { false } }), try await desk.ask(.resume(task)).error == nil {
                        heldAt[task] = nil; if let i = errands.open.firstIndex(where: { $0.task == task }) { errands.open[i].state = .working; signs[task] = (now, nil) }
                    }
                    if let i = errands.open.firstIndex(where: { $0.task == task }) { errands.open[i].goal += " " + change }
                case .pause(let task):
                    let n = try done(await desk.ask(.pause(task))); if !n.isEmpty { did(Self.onHold + name(task)) }; answers.append(n.isEmpty ? over(task) ?? "There's nothing to put on hold right now." : n.count > 1 ? "Okay, they're on hold." : "Okay, it's on hold.")
                    for i in errands.open.indices where n.contains(errands.open[i].task) { errands.open[i].state = .paused; heldAt[errands.open[i].task] = now }
                case .resume(var task):
                    // "Go", without saying what: whatever they put on hold, and otherwise what they kept for later.
                    let kept = errands.open.filter { $0.later == true }.map(\.task), all = task == nil && !kept.isEmpty && !errands.busy.contains { $0.state == .paused }
                    if all, kept.count == 1 { task = kept[0] }
                    heldAt = [:]; let n = try done(await desk.ask(all && kept.count > 1 ? .go : .resume(task))); if !n.isEmpty { did("Going on: \(name(task))") }
                    answers.append(n.isEmpty ? "Nothing's on hold right now." : all || task.map(kept.contains) == true ? "Okay, on it." : "Okay, I'm going on with \(n.count > 1 ? "them" : "it").")
                    for i in errands.open.indices where n.contains(errands.open[i].task) && (errands.open[i].later != true || all || errands.open[i].task == task) { errands.open[i].state = .working; errands.open[i].later = nil; signs[errands.open[i].task] = (now, nil) }
                case .first(let task):
                    let kept = errands.open.contains { $0.task == task && $0.state == .paused }
                    let moved = try kept ? done(await desk.ask(.resume(task))) == [task] : await desk.ask(.move(task, line: 1)).error == nil; if moved { did("Now first: \(name(task))") }
                    if moved, let i = errands.open.firstIndex(where: { $0.task == task }) { errands.open[i].state = .working; errands.open[i].later = nil; signs[task] = (now, nil) }
                    answers.append(moved ? "Okay, that one first." : "That one isn't waiting any more.")
                case .stop(let task):
                    let called = name(task), n = try done(await desk.ask(.stop(task))); if !n.isEmpty { did("Stop: \(called)") }
                    errands.open.removeAll { n.contains($0.task) }; news.removeAll { $0.job.map { n.contains($0.task) } ?? false }
                    answers.append(n.isEmpty ? task.flatMap(over) ?? "There's nothing running right now." : n.count > 1 ? "Okay, I've stopped them." : "Okay, I've stopped it.")
                case .open(let task):
                    let it = errands.results.first { $0.task == task }, got = try await desk.ask(.open(task)); if got.error == nil { did("Open the page of: \(it?.goal ?? "task \(task)")") }
                    answers.append(Understudy.opened(got))
                case .settings:
                    let opened = if let m = missing { try await desk.ask(.settings(m.q)).error == nil } else { false }
                    answers.append(opened ? "Okay, \(Understudy.isInSafari(errands.missing) ? "Safari's in front" : "it's open"). I'll go on as soon as the switch is on." : missing == nil ? "That's settled already." : "I can't open that one. It says on the screen where it is.")
                case .status:
                    for j in errands.open { signs[j.task] = (now, j.doing) }
                    if errands.full { let s = try await desk.ask(.status); if s.error == nil { take(s.jobs) } }
                    // A result that is just being put into a few words is worth a moment.
                    for _ in 0..<30 where news.contains(where: { $0.waits || $0.unfinished }) { try? await Task.sleep(for: .milliseconds(100)) }
                    guard reply?.id == r.id else { return }
                    // What they don't know yet comes first.
                    let untold = news.filter { if case .done = $0.what { true } else { false } }, one = untold.count == 1 && errands.busy.isEmpty; news.removeAll { if case .done = $0.what { true } else { false } }
                    answers += untold.compactMap { Understudy.spoken($0.what, $0.job, clear: one) } + (untold.isEmpty || !errands.open.isEmpty ? [Understudy.status(errands.open, named: !untold.isEmpty)] : []); reply!.fromTask = true; reply!.told = untold
                }
            }
        } catch { NSLog("Talk Back: no task: \(error)"); answers.append((error as? TalkError)?.message ?? "I can't reach Understudy right now, so I can't do that."); kept = []; lost = true }
        // After a mistake the rest of the answer may still be on its way.
        while reply?.id == r.id, !reply!.thought { try? await Task.sleep(for: .milliseconds(10)) }
        guard reply?.id == r.id else { return }
        // They see it happen at once, and then hear how it went. "Okay" would only be in the way of that.
        let instant = answers.isEmpty && !begun.isEmpty && ask.isEmpty && put == nil && doubt == nil && errands.front && begun.allSatisfy { g in g.state != .waiting && g.state != .paused && !g.background && errands.open.first { $0.task == g.task }.map { Self.isInstant($0.goal) } ?? false }
        // Nor would "On it." to somebody who pressed the key after "Okay.". Only what waits for a word from them they have to know.
        if !begun.isEmpty, !instant, !reply!.okayed || begun.contains(where: { $0.state == .paused }) { answers.insert(Understudy.taken(begun, after: after, later: late, front: errands.front, r.id), at: 0) }
        // One question at a time.
        if reply!.asksAgain != nil, reply!.asksForFile || doubt != nil && !kept.isEmpty { answers.append("I didn't get your answer to my other question, so please tell me the whole thing again afterwards.") }
        if !ask.isEmpty { answers.append(ask) }
        if let put, !begun.isEmpty { if answers.first == "Okay." { answers[0] = "Okay, \(put)." } else { answers.insert(put + ".", at: 0) } }
        if !unsent.isEmpty, let n = reply!.note { if reply!.asksForFile { fileQuestion?.rest = unsent }; reply!.note = n.dropLast() + " Waiting for that and not started: \(Self.named(unsent)).)" }
        if let doubt, !kept.isEmpty {
            nameQuestion = NameQuestion(doubt: doubt, orders: kept, person: (r.carried + r.new).last { $0.person != 0 }?.person ?? 0, behind: begun.last?.task, at: now)
            reply!.asksForName = true; answers.append(doubt.name + "?")
            reply!.note = "(You asked them whether they meant \(doubt.name). \(begun.isEmpty ? "Nothing has been started yet" : "Still waiting for that and not started: \(Self.named(kept)). The rest has been started").)"
        }
        reply!.orders = []; reply!.carriedOut = kept.isEmpty || !begun.isEmpty
        if instant, await mouth.said.isEmpty, reply?.id == r.id { reply!.silent = true }
        guard reply?.id == r.id else { return }
        // It needs an answer first.
        if reply!.asksForFile || reply!.asksForName { reply!.ends = false }
        if lost || !ask.isEmpty || !kept.isEmpty { reply!.needs = answers.filter { $0 != "Okay." }.joined(separator: " "); await stillComes(r.id); guard reply?.id == r.id else { return } }
        // The first word may have been said already. What they see happen at once needs none.
        let before = await mouth.said, okay = reply?.okayed == true || before.hasSuffix("Okay.")
        for (i, a) in answers.enumerated() where !(okay && i == 0 && a == "Okay.") { await say(okay && i == 0 && a.hasPrefix("Okay, ") ? a.dropFirst(6).prefix(1).uppercased() + a.dropFirst(7) : a, r.id) }
        if reply?.id == r.id, reply!.okayed, reply!.asksAgain == nil, await mouth.said.isEmpty { reply?.silent = true; await mouth.release() }
        await finished(r.id)
    }

    /// Done in about a second, right in front of them: "open YouTube", "pause the music".
    private static func isInstant(_ goal: String) -> Bool { QuickWords.wish(goal) != nil || PlainTask(goal)?.opens == true }
    /// It doesn't depend on anything else in the same answer: one thing to do, now, in front of them, with a name that is in no doubt.
    private func goesAhead(_ o: Brain.Errand) -> Bool {
        guard case .start(let goal, _, [], 0, false, nil, false) = o, errands.full, errands.front, !who.several, reply?.name == nil, reply?.asksForName == false else { return false }
        return doubt(goal) == nil
    }
    /// While it isn't certain yet that they are done, Understudy can already get ready for what it will probably be. It has to be the same text as in the task, letter for letter.
    private func getReady(_ o: Brain.Errand) {
        guard let desk, errands.can.contains(.maybe), let r = reply, r.committed == nil, r.maybe == nil, r.orders.isEmpty, maybes < 3, goesAhead(o), case .start(let goal, _, _, _, _, _, _) = putRight(o).order else { return }
        reply!.maybe = goal; maybes += 1; clock("GETS READY"); Task { _ = try? await desk.ask(.maybe(goal)) }
    }

    /// An older Understudy (version 1) can only start and stop tasks. It would take anything else for something it doesn't know, or do it right away.
    private static func notYet(_ order: Brain.Errand) -> String? {
        switch order {
        case .start(_, _, let after, let previous, _, _, _): !after.isEmpty || previous > 0 ? "I can't line tasks up yet, so ask me for that one once the other is done." : nil
        case .change: "I can't change a task that's already running yet. You can stop it and tell me the whole thing again."
        case .pause: "I can't put tasks on hold yet, so it's still running. I can only stop it."
        case .resume: "I can't put tasks on hold yet, so there's nothing to go on with."
        case .first: "I can't change the order of tasks yet."
        case .stop, .status, .confirm, .open, .settings, .answer: nil
        }
    }

    /// Asks how the tasks stand, without a word about it. Again when they have changed something meanwhile.
    private func look() {
        guard let desk, errands.full, !ending else { return }
        looked = now
        Task { [changes] in if let r = try? await desk.ask(.status), r.error == nil { if changes == self.changes { take(r.jobs) } else { look() } } }
    }
    /// The tasks as Understudy has them now. News that they are over may have overtaken this.
    private func take(_ raw: [Understudy.Job]) {
        let jobs = raw.map(hidden), were = Set(errands.open.map(\.task))
        errands.open = jobs.filter { !$0.state.over && !withdrawn.contains($0.task) && !ended.contains($0.task) }.map { var j = $0; j.name = names[j.task]; return j }
        // Typed ones end without a word, but can be asked about.
        for j in jobs.reversed() { asked(j.task, for: j.goal) }
        for j in jobs where j.state.over && !j.spoken { note(j.task, j.goal, j.state.rawValue, j.answer, isOld: !were.contains(j.task)) }
    }
    /// A task that goes on with one about a file ("go on", or the button for that on the screen) is about the same file: where it is stands in its wish.
    private func sameFile(_ task: Int, _ goal: String) {
        let own = filed[task]?.file, f = Files.named(in: goal, [own].compactMap(\.self) + filed.values.map(\.file))
        if let f, f.path != own?.path, let a = filed.values.first(where: { $0.file.path == f.path }) { filed[task] = a }
    }
    /// Where a file is isn't for the models, nor nice to listen to.
    private func hidden(_ job: Understudy.Job) -> Understudy.Job {
        sameFile(job.task, job.goal); guard let a = filed[job.task] else { return job }
        var j = job; j.goal = a.goal; j.doing = j.doing.map { Files.without(a.file, $0) }; j.answer = Files.without(a.file, j.answer); return j
    }
    private func note(_ task: Int, _ goal: String, _ state: String, _ answer: String, isOld: Bool = false) {
        errands.add(.init(task: task, goal: goal, state: state, answer: String(answer.prefix(4_000)), asks: KeepListening.closingQuestion(answer) != nil), isOld: isOld)
    }
    private func asks(_ task: Int?) -> Bool { errands.results.contains { $0.task == task && $0.asks } }

    func limited(_ l: String?) async { await brain.limited(l) }
    /// Understudy has something to tell. It is said at the next good moment.
    func heard(_ raw: Understudy.News) {
        guard desk != nil else { return }
        if case .done(let t, _, let goal, _, _) = raw { sameFile(t, goal) }
        let n: Understudy.News = switch raw {
        case .doing(let t, let text): filed[t].map { .doing(t, Files.without($0.file, text)) } ?? raw
        case .question(let q, let t?, let need, let who, let text): filed[t].map { .question(q, task: t, need, who: who, text: Files.without($0.file, text)) } ?? raw
        case .done(let t, let state, _, let answer, let shown): filed[t].map { .done(task: t, state: state, goal: $0.goal, answer: Files.without($0.file, answer), shown: shown) } ?? raw
        case .typed(let j): .typed(hidden(j))
        default: raw
        }
        func edit(_ t: Int?, _ f: (inout Understudy.Job) -> Void) { if let i = errands.open.firstIndex(where: { $0.task == t }) { f(&errands.open[i]) } }
        switch n {
        case .here(let version, let jobs, let can, let recent):
            errands.full = version > 1; errands.opens = version > 1; errands.can = can; openQuestions = []
            requests = recent + requests.filter { !recent.contains($0) }; if !recent.isEmpty { requestsOf.formUnion(jobs.map(\.task)) }
            // Entered while the line wasn't there yet.
            if jobs.contains(where: { !$0.state.over && !$0.spoken }) { isTyping = false }
            for t in unstopped { withdraw(t) }
            take(jobs)
            // Over while the line was down.
            for j in jobs where j.state.over && j.spoken { heard(.done(task: j.task, state: j.state.rawValue, goal: j.goal, answer: j.answer, shown: j.opened == true ? .opened : j.background == true ? .background : nil)) }
        case .typed(let j):
            // Like one they have just asked for, but there is nothing to say yet: they see it on the screen. The microphone isn't needed any more either.
            isTyping = false; isGiven = true; entrusted = true; leftAlone = false; asked(j.task, for: j.goal); if rests { Task { await rest() } }
            if ended.contains(j.task) || errands.open.contains(where: { $0.task == j.task }) { return }
            errands.open.append(j); given[j.task] = history.count; signs[j.task] = (now, nil)
        case .listen, .hush, .quiet, .micOff, .typing, .limit: break
        case .started(let t):
            edit(t) { $0.state = .working; $0.later = nil }; signs[t] = (now, nil)
            // The next one of a chain that goes on: only the first of them came with a reply.
            if !errands.open.contains(where: { $0.task == t }), !ended.contains(t), !withdrawn.contains(t) { look() }
        // For a newer one of theirs. It goes on by itself, so there is nothing to say about it.
        case .aside(let t): edit(t) { $0.state = .waiting; $0.doing = nil }
        case .doing(let t, let text): edit(t) { $0.doing = text }
        case .unopened(let t): news.append(News(what: n, job: errands.results.first { $0.task == t }.map { .init(task: t, goal: $0.goal, state: .done, name: names[t]) }, at: now))
        case .question(let q, let t, let need, let who, let text):
            edit(t) { $0.state = .asking }
            if let q { openQuestions.insert(q) }
            if need == .switch, let q { missing = (q, t); errands.missing = Understudy.knownSwitch(text) }
            if let q, !asked.insert("\(q) \(need) \(who) \(text)").inserted { return }
            // A program that asks again and again is announced once.
            if t == nil { let key = who + need.rawValue; if now - (announced[key] ?? -1000) < 120 { return }; announced[key] = now }
            // Something waits for them, so it comes before results that are still to be told. Not "Shall I open that page?": a yes to it counts only for what was said last.
            news.insert(News(what: n, job: errands.open.first { $0.task == t }, at: now), at: need == .switch ? news.endIndex : news.firstIndex { $0.result != nil } ?? news.endIndex)
        case .answered(let q, let t):
            if let q { openQuestions.remove(q) }
            if let m = missing, q != nil ? q == m.q : t == m.task { missing = nil; errands.missing = nil }; if let t { signs[t] = (now, nil) }
            edit(t) { if $0.state == .asking { $0.state = .working } }
            news.removeAll { if case .question(let other, let task, _, _, _) = $0.what { q != nil ? other == q : task == t } else { false } }
        case .done(let t, let state, let goal, let answer, var shown):
            taskEnded = now; if let m = missing, m.task == t { missing = nil; errands.missing = nil }
            if !ended.insert(t).inserted || withdrawn.contains(t) { return }
            let job = errands.open.first { $0.task == t }
            errands.open.removeAll { $0.task == t }; news.removeAll { $0.job?.task == t }
            // Stopped by themselves, here or on the screen: they know.
            if state == "stopped", ["", "Stopped."].contains(answer) { return }
            let wanted = job?.goal ?? goal
            if errands.front, shown == .opened, !Understudy.wantsToSee(wanted) { shown = nil }
            let long = (shown != .background || state != "done") && (answer.count > 200 || answer.contains("\n"))
            // "The same with Berlin": the first list needn't be read out any more. What that one asks nobody has heard, so it isn't open. That one of them didn't work is always told, unless it only had a question.
            if state == "done" { news.removeAll { if case .done(let old, let was, let goal, let said, _) = $0.what, was == "done" || was == "failed" && KeepListening.closingQuestion(said) != nil, Understudy.includes(wanted, $0.job?.goal ?? goal) { if let i = errands.results.firstIndex(where: { $0.task == old }) { errands.results[i].told = true; errands.results[i].settled = true }; return true } else { return false } } }
            note(t, wanted, state, answer)
            // It is in front of them, and there is nothing more to say about it.
            if state == "done", shown == .opened, errands.front, Understudy.isOnlyOpen(answer) { haveHeard(t, byItself: true); return }
            news.append(News(what: .done(task: t, state: state, goal: goal, answer: answer, shown: shown), job: job ?? .init(task: t, goal: goal, state: .done, name: names[t]), at: now, waits: long, came: real))
            if long {
                Task {
                    // What has gone wrong is told differently when it ends with a question, so that waits for all of it.
                    let few = await brain.retell(wanted, answer) { [weak self] first in if state == "done" || KeepListening.closingQuestion(answer) == nil { await self?.begins(t, .done(task: t, state: state, goal: goal, answer: first)) } }
                    await whole(t, few.map { .done(task: t, state: state, goal: goal, answer: $0) })
                }
            }
        }
    }
    /// The first sentence of a long result is there, so it can be told from now on.
    private func begins(_ task: Int, _ what: Understudy.News) {
        if let i = news.firstIndex(where: { $0.result == task }), news[i].waits { news[i].waits = false; news[i].unfinished = true; news[i].what = what }
    }
    /// All of it is there. Nil: it has to be read out as it came.
    private func whole(_ task: Int, _ what: Understudy.News?) async {
        // It may be on its way back from a reply that was broken off just now.
        if let what { complete[task] = what }
        if let i = news.firstIndex(where: { $0.result == task }) { news[i].waits = false; news[i].unfinished = false; if let what { news[i].what = what }; return }
        guard let r = reply, let n = r.news, n.result == task, n.unfinished, case .done(_, _, _, let begun, _) = n.what else { return }
        reply!.news!.unfinished = false; if let what { reply!.news!.what = what }
        guard case .done(_, _, _, let all, _)? = what, all.hasPrefix(begun) else { reply!.rest = ""; await sayRest(r.id); return }
        reply!.rest = String(all.dropFirst(begun.count)); await sayRest(r.id)
    }
    /// What comes after the first sentence, once that is on its way.
    private func sayRest(_ id: Int) async {
        guard reply?.id == id, reply!.hasBegun, let rest = reply!.rest else { return }
        reply!.rest = nil
        var cutter = SpokenText(); for piece in cutter.add(rest) { await say(piece, id) }
        if let last = cutter.finish() { await say(last, id) }
        if reply?.id == id { reply!.generated = true }
    }
    /// Whoever is talking right now isn't one of those who talk with it: a video, or others in the room.
    private var isOthers: Bool {
        let now = who.stretches.filter { $0.end > who.judged - 1_000 }
        return rests && !talkers.isEmpty && !now.isEmpty && !now.contains { talkers.contains($0.voice) }
    }
    /// The same for some time already.
    private var onlyOthers: Bool { rests && !talkers.isEmpty && who.onlyOthers(than: talkers, since: max(0, Int((max(lastUserWord, agentEnded, wokeAt, now - 10) - rested) * 1000))) }
    /// A good moment: nobody is talking, and they had time to react to what it said last, more so if that was a question.
    private var goodMoment: Bool {
        let others = onlyOthers
        guard let n = news.first, others || !turns.userIsSpeaking && !checking, !n.waits || now - n.at > 5 else { return false }
        // Nobody can answer, so there is nothing to wait for.
        if resting { return now - agentEnded > 0.6 && now - restBegan > 0.4 }
        // One person who has given a task and said nothing more: they are waiting for just this. Tell it right away with the microphone on, also long ones and questions.
        if rests, isGiven, now - wokeAt >= 4 || turns.lastSyllable > wokeAt, nameQuestion == nil, cuts == 0, !who.several, case .done = n.what, now - turns.lastSyllable > Self.breath, now - agentEnded > 0.6 { return true }
        // They have just pressed the key to say something.
        if now - wokeAt < 4 { return false }
        // "Garmin?" is still open, for 8 seconds at most when they are quiet. News in between would hold up that task, and a "yes" after it could mean either.
        if nameQuestion != nil { return false }
        // A video may never pause, and with others in the room it can take long. They have said nothing more themselves.
        if others { return now - agentEnded > (KeepListening.endsInQuestion(lastSaid) ? 6 : 1.2) }
        if cuts > 1 { return now - turns.lastSyllable > Self.realPause && now - agentEnded > 1.2 }
        let urgent = if case .question = n.what { true } else { false }, long = now - n.at > 5
        return now - turns.lastSyllable > (long ? 0.7 : who.several ? 1.5 : 1) && now - agentEnded > (toldNews || justBegun ? 0.6 : KeepListening.endsInQuestion(lastSaid) ? 6 : urgent || long ? 1.2 : 2.5)
    }
    private func tellNews() async {
        // A task that takes long: after 45 seconds it says what it is doing, and later at most every three minutes, if that has changed.
        // With the microphone off they aren't in a conversation any more, and see on the screen that it goes on.
        if !resting, news.isEmpty, reply == nil, !turns.userIsTalking, fileQuestion == nil, now - max(voiceEnded, agentEnded) > (KeepListening.endsInQuestion(lastSaid) ? 60 : 10),
           let j = errands.open.first(where: { j in j.state == .working && j.background != true && j.doing != nil && signs[j.task].map { now - $0.at > ($0.doing == nil ? 45 : 180) && $0.doing != j.doing } ?? false }) {
            signs[j.task] = (now, j.doing); news.append(News(what: .doing(j.task, j.doing!), job: j, at: now))
        }
        for i in news.indices where news[i].unfinished { if let t = news[i].result, let all = complete[t] { news[i].what = all; news[i].unfinished = false } }
        guard reply == nil, goodMoment, !(news[0].unfinished && (cuts > 1 || news[0].brief)) else { return }
        var n = news.removeFirst(); if cuts > 1 { n.brief = true }
        // Clear without a name if it is the only one, and nothing else has been talked about since.
        let clear = errands.busy.allSatisfy { $0.task == n.job?.task } && !news.contains { $0.job?.task != n.job?.task } && n.job.map { given[$0.task].map { history.count <= $0 + 1 } ?? false } ?? true
        // It came up behind what they are looking at.
        let behind = errands.front && !clear && !asks(n.result) && Understudy.isBehind(n.what, n.job)
        guard let text = behind ? "\(Understudy.about(n.job!))That's ready too." : n.brief ? Understudy.brief(n.what, n.job, clear: clear) : Understudy.spoken(n.what, n.job, clear: clear, deaf: resting) else { return }
        if now - n.at > 5 { logTimes("Talk Back: news waited %.1f s, %.1f s of them after its own last words", now - n.at, now - max(n.at, agentEnded)) }
        // Somebody may be typing.
        speaker.volume(1); lowered = false
        lastID += 1; let id = lastID
        reply = Reply(id: id, words: "", span: nil, user: [], asides: 0, sorted: true, new: [], mine: true, alone: true, committed: now, fromTask: true, news: n)
        await mouth.begin(held: false)
        var cutter = SpokenText(); for piece in cutter.add(text) { await say(piece, id) }
        if let last = cutter.finish() { await say(last, id) }
        guard reply?.id == id else { return }
        // "That's ready too" is all there is to say about it.
        if n.unfinished, !behind { reply!.hasBegun = true; await sayRest(id) } else { reply!.news?.unfinished = false; reply!.generated = true }
    }
    /// They asked and were told before the news came up by itself. Which one it was about shows in the words.
    private func hasTold(_ r: Reply, _ said: String) {
        guard r.fromTask, r.news == nil, !r.carriedOut else { return }
        let words = Set(SpokenText.words(said)); func shared(_ e: Errands.Result) -> Int { words.intersection(SpokenText.words(e.answer)).count }
        let known = errands.results.filter { r.knew.contains($0.task) }
        for it in known where known.max(by: { shared($0) < shared($1) }) == it && shared(it) > 0 || Understudy.isIn(said, it.answer) { news.removeAll { if case .done(it.task, _, _, _, _) = $0.what { true } else { false } }; haveHeard(it.task, inOtherWords: true) }
    }
    /// `byItself`: it came up by itself. Otherwise it was a part of an answer, and that one isn't over yet.
    /// `inOtherWords`: a model told it, maybe without its question. So the open question of a newer task stays the open one.
    private func haveHeard(_ task: Int, byItself: Bool = false, inOtherWords: Bool = false) {
        guard let i = errands.results.firstIndex(where: { $0.task == task }), !errands.results[i].told else { return }
        errands.results[i].told = true; errands.results[i].since = byItself ? 0 : -1
        if !inOtherWords || !errands.results[(i + 1)...].contains(where: \.isOpen) { errands.hasAsked(i) }
    }
    private func haveHeard(_ told: [News], byItself: Bool = false) { for n in told { if case .done(let t, _, _, _, _) = n.what { haveHeard(t, byItself: byItself) } } }
    /// They heard a part of an older result and went on to something new, which may well have changed what the rest of it says. What it asks at its end nobody has heard, so that isn't open.
    /// `last`: these too, because they didn't want to hear any more of them.
    private func dropHalfHeard(_ last: [News] = []) {
        func isIt(_ n: News) -> Bool { n.again || last.contains { n.at == $0.at && n.job?.task == $0.job?.task } }
        for n in news.filter(isIt) + last { if case .done(let t, _, _, _, _) = n.what, let i = errands.results.firstIndex(where: { $0.task == t && !$0.told }) { errands.results[i].told = true; errands.results[i].settled = true } }
        news.removeAll(where: isIt)
    }
    /// Results that they stopped with the key. Only a question they have heard the beginning of stays open, and what they answer next is the last one of those.
    private func dropUnheard(_ told: [News], _ heard: String, _ said: String, byItself: Bool = false) {
        let all = SpokenText.words(said), much = SpokenText.words(heard).count; var from = 0
        for n in told {
            if case .done(_, _, _, let answer, _) = n.what, !n.unfinished, let q = KeepListening.closingQuestion(answer).map(SpokenText.words), !q.isEmpty,
               let at = all.indices.dropFirst(from).first(where: { all[$0...].starts(with: q) }) { from = at + q.count; if much >= at + 2 { haveHeard([n], byItself: byItself); continue } }
            dropHalfHeard([n])
        }
    }
    private func about(_ n: News) -> String? { if case .done = n.what { n.job.map(Understudy.called) } else { nil } }
    /// They talk with each other. It remembers what was said, for when somebody asks it something.
    private func letBe() async {
        guard let r = reply else { return }
        // Taken for a question before, and now it turns out that it wasn't one.
        let said = (owes ? [] : carried) + undecided + r.new; if !owes { carried = [] }
        // Whoever talked until the time was up told somebody a story, or it was a video. That much would drown what they want next.
        reply = nil; remember(said); asides = (asides + (r.cutShort ? said.dropLast(r.new.count) : said[...])).suffix(40); undecided = []; fileQuestion?.bare = false; leftAlone = isGiven; notMeantAt = now
        await mouth.stop(); tell(.notMeant); tell(.listening)
    }
    private func remember(_ lines: [Line], _ agent: String? = nil, _ note: String? = nil) {
        recent += lines.map { Addressed.Said(who: $0.person == 0 ? "Someone" : "Person \($0.person)", text: $0.text) }
        // An answer cut off after a word or two was hardly noticed: nobody replies to that.
        if let agent, SpokenText.words(agent).count > 3 { recent.append(Addressed.Said(who: Addressed.agent, text: note == nil ? agent : "Which file do you mean?")) }
        recent = recent.suffix(12)
    }

    /// Asks the ears for the words so far. One at a time, and once more if asked in between.
    private func check() {
        if checking { checkAgain = true; return }
        checking = true
        Task {
            repeat {
                checkAgain = false
                let asked = now, doubtful = gate.isDoubtful(since: beganAt - rested, who), began = beganAt, text = await ears.words(pause: turns.isPausing)
                if ending { break }
                // The agent's own voice coming back through the microphone isn't the person talking.
                // Also when it has just finished: what is heard then began while it was talking.
                let said = await mouth.audible ? mouth.said : nil, own = await agentHasFloor()
                let echo = if let said { Echo.isOwn(text, spoken: said, asking: !own && said.hasSuffix("?")) } else { beganAt < echoUntil && Echo.isOwn(text, spoken: lastSaid, asking: KeepListening.endsInQuestion(lastSaid)) }
                if !text.isEmpty, !echo { latest = text; tell(.hearing(text)) }
                if doubtful, !echo, !own, began == beganAt, gate.isNoise(text, at: asked, since: began - rested, who) { clock("ONLY A NOISE") }
                turns.agentSpeaking = await agentHasFloor(); clock("heard “\(text)”" + (echo ? ", an echo" : "") + (turns.agentSpeaking ? ", over its own voice" : ""))
                for a in turns.heard(echo ? "" : text, at: now, upTo: asked) {
                    // A video or others in the room don't cut off what a task has brought. Whoever says "stop" or calls it by name does.
                    if a == .interrupt, reply?.news != nil, isOthers, !StopWord.ends(text), Addressed.called(text) != true { clock("goes on, it's only others"); turns.goesOn(); speaker.volume(1); lowered = false; continue }
                    await act(a)
                }
                // Only a noise: whatever is being said goes on as loud as before.
                if lowered, turns.userIsTalking, !turns.userIsSpeaking { speaker.volume(1); lowered = false }
            } while checkAgain
            checking = false
        }
    }

    /// `early`: they may not have finished yet.
    private func think(_ text: String, early: Bool = false) async {
        let before = commits, said = await mouth.said, span = await ears.span()
        if early, before != commits || resting { return }        // they have, and that already has its reply; or they are typing now
        // From here to the new reply nothing may wait, or the old one could still act.
        if let r = reply, let heard = r.stopped {
            // What Claude hasn't finished may still have been something to do. So it goes along with what they say now. A mere answer doesn't come again.
            if !isDone(r), r.acting || !r.orders.isEmpty || !r.thought && Understudy.mayMeanATask((r.carried + r.new).map(\.text).joined(separator: " ")) { takeBack(r); tell(.dropped(heard, r.source)) } else { endStopped(r, heard, said) }
        } else if let r = reply, r.committed != nil, !r.audible {
            if isDone(r) { settle(r, "", said) } else { takeBack(r); if r.mine == true, r.news == nil { givenUp += 1; tell(.dropped("", nil)) } }
        } else if let r = reply, r.committed != nil, r.audible {
            r.task?.cancel()
            finishReply(r, said)
        }
        if carried.isEmpty { stalled = false }
        let owed = !carried.isEmpty, open = asides + carried + undecided, new = [Line(person: who.several ? 0 : 1, text: text)]
        reply?.task?.cancel()
        lastID += 1; let id = lastID
        reply = Reply(id: id, words: text, span: span, user: open + new, asides: asides.count, carried: carried, undecided: undecided, new: new, cutShort: cutting)
        await mouth.begin(held: true)
        guard reply?.id == id else { return }
        reply!.knew = Set(errands.results.map(\.task)); reply!.began = beganAt
        var known = desk == nil ? nil : errands; known?.untold = news.contains { if case .done = $0.what { true } else { false } }
        known?.hasScreenQuestion = errands.open.contains { $0.state == .asking } || !openQuestions.isEmpty || missing != nil
        // Nearly always one person is there, and then nothing has to wait until it is known who that was. If it turns out to be somebody else, this is dropped, and nobody has seen anything of it yet.
        let alone = !cutting && !who.several && !(elsewhere && isKept && lastUserWord > wokeAt) && open.isEmpty && !(fileQuestion?.heard ?? false) && nameQuestion == nil && (askedBy == nil || voice(in: span).map { $0 == askedBy } ?? true)
        let ask: @Sendable (_ user: String, _ newest: String?, _ answer: String, _ past: [Turn], _ several: Bool, _ owed: Bool, _ older: Bool, _ trial: Trial?) -> (events: AsyncStream<Brain.Event>, work: Task<Void, Never>) = { [brain, errands = known] user, newest, answer, past, several, owed, older, trial in
            let (events, feed) = AsyncStream.makeStream(of: Brain.Event.self)
            return (events, Task { defer { feed.finish() }; do { try await brain.reply(to: user, newest: newest, answer: answer, history: past, several: several, owed: owed, older: older, trial: trial, errands: errands) { feed.yield($0) } } catch is CancellationError {} catch { feed.yield(.problem(error.localizedDescription)) } })
        }
        let ahead = alone ? ask(text, text, text, past, false, false, false, nil) : nil; clock(alone ? "asked" : "sorting")
        let sent = Mutex(ahead.map { [$0.work] } ?? [])
        reply!.task = Task { [ears, unsure = undecided.count, asked = awaitsYes(said)] in
            await withTaskCancellationHandler {
            let lines = await ears.lines(span, words: text, asked: asked); await self.clock("lines “\(Line.render(lines, labels: false))”")
            guard let (user, before, several) = self.sorted(open, unsure: unsure, lines, id) else { ahead?.work.cancel(); return }
            var cutter = SpokenText(), judged: (Bool, sure: Bool)?
            // In a group it first has to find out whether that was meant for it. A plain wish is worked out meanwhile, and nothing of that counts before the answer is yes.
            let trial = Trial(), along = several && !owed ? await self.isWorthTrying(id) ? ask(user, self.newest(id), self.theirs(id), before, true, true, false, trial) : nil : nil
            if let along { sent.withLock { $0.append(along.work) }; if Task.isCancelled { along.work.cancel() } }
            defer { if self.reply?.id != id || judged == nil { along?.work.cancel() } }
            // Whoever is new here doesn't answer its questions either before it is clear that they mean it.
            if await self.isStranger(id) { judged = await self.isMine(id, owed: owed); if judged == nil { return } }
            if let settled = self.aboutFile(id) ?? self.aboutName(id) {
                ahead?.work.cancel(); along?.work.cancel(); self.isTheirs(id); for e in settled { await self.got(e, &cutter, id) }
                if let last = cutter.finish() { await self.say(last, id) }
                await self.finished(id); return
            }
            if judged == nil { judged = await self.isMine(id, owed: owed) }
            guard let mine = judged else { return }
            let left = self.leaveName(id); var past = before; if let left, let i = self.asking, past.indices.contains(i) { past[i].note = left }
            let same = ahead != nil && !several && user == text && self.theirs(id) == text; if !same { ahead?.work.cancel() }
            let ready = left == nil && mine.sure && along != nil && trial.counts() ? along : nil; if ready == nil { along?.work.cancel() }
            // A video that talks until the limit ends like that too, so it gets the closer look that a group gets.
            let (events, work) = same ? ahead! : ready ?? (!several && self.isCutShort(id) ? ask(Line.render(self.reply!.user, labels: true), nil, self.theirs(id), self.past(labels: true), true, mine.sure, false, nil) : ask(user, self.newest(id), self.theirs(id), past, several, mine.sure, owed && !mine.sure, nil))
            await withTaskCancellationHandler {
                for await e in events { await self.got(e, &cutter, id) }
            } onCancel: { work.cancel() }
            if let last = cutter.finish() { await self.say(last, id) }
            await self.finished(id)
            } onCancel: { sent.withLock { $0.forEach { $0.cancel() } } }
        }
    }
    /// A yes could let something happen now: a question is open, or it has asked something since they were last answered, or something is on hold until they say go. `said`: what it is just saying.
    private func awaitsYes(_ said: String) -> Bool {
        if fileQuestion != nil || nameQuestion != nil || missing != nil || !openQuestions.isEmpty || errands.openQuestion != nil || errands.open.contains(where: { $0.state == .paused }) { return true }
        return ([said, lastSaid] + history[(history.lastIndex { !$0.user.isEmpty } ?? 0)...].map(\.agent)).contains { $0.contains("?") || $0.hasSuffix("—") && stoppedIn.contains("?") }
    }
    /// Only as much of what they say to each other goes out with it as the question whether it was meant takes along.
    private func isWorthTrying(_ id: Int) async -> Bool {
        guard let r = reply, r.id == id, onlyWhenSpokenTo(), r.user.count <= 8, fileQuestion == nil, nameQuestion == nil, let last = r.new.last else { return false }
        return await brain.isWorthTrying(recent + [Addressed.Said(who: "Person \(last.person)", text: last.text)])
    }

    private func isCutShort(_ id: Int) -> Bool { reply?.id == id && reply?.cutShort == true }
    /// What may go to a task as the answer to its question.
    private func theirs(_ id: Int) -> String { reply?.id == id ? Line.answer(reply!.carried, reply!.undecided, reply!.new, several: who.several) : "" }
    private func newest(_ id: Int) -> String? { guard let r = reply, r.id == id else { return nil }; return who.several ? r.new.last?.text : r.new.map(\.text).joined(separator: " ") }

    /// Now it's known who said what. Returns what the models need.
    /// `unsure`: how many of the lines before may or may not have been meant for it.
    private func sorted(_ before: [Line], unsure: Int, _ lines: [Line], _ id: Int) -> (String, [Turn], Bool)? {
        guard reply?.id == id else { return nil }
        // The agent's own voice from the speakers isn't another person.
        let real = lines.count > 1 ? lines.filter { !Echo.isOwn($0.text, spoken: lastSaid, asking: KeepListening.endsInQuestion(lastSaid)) } : lines
        // With one known voice nothing can mark whose words those were, and they would look like a part of what they want.
        let before = who.several ? before : Array(before.dropFirst(reply!.asides))
        reply!.new = real.isEmpty ? lines : real; reply!.user = Line.joined(before + reply!.new); reply!.sorted = true
        let user = Line.render(reply!.user, labels: who.several)
        if reply!.committed != nil { tell(.user(user)) }
        // What they said among themselves is only for following along. It must not look like something to be done.
        let among = Array(before.prefix(reply!.asides)), open = Array(before.suffix(unsure))
        if desk != nil, who.several, !among.isEmpty || !open.isEmpty {
            func part(_ title: String, _ lines: [Line]) -> String { lines.isEmpty ? "" : title + Line.render(Line.joined(lines), labels: true) + "\n" }
            let marked = part(Brain.toEachOther, among) + part(Brain.perhaps, open) + String(part(Brain.toYou, before.dropFirst(among.count).dropLast(open.count) + reply!.new).dropLast())
            reply!.marked = marked; return (marked, past, true)
        }
        return (user, past, who.several)
    }

    private func got(_ e: Brain.Event, _ cutter: inout SpokenText, _ id: Int) async {
        guard reply?.id == id else { return }
        clock("\(e)".prefix(60) + "")
        switch e {
        case .source(let s): reply!.source = s
        case .text(let t): for piece in cutter.add(t) { await say(piece, id) }
        // What they said last is shown first, and takes an older problem away.
        case .problem(let p): if reply!.committed == nil { reply!.problem = p } else { tell(.problem(p)) }
        case .order(let o):
            getReady(o); reply!.orders.append(o); if reply!.ordered == nil { reply!.ordered = real }
            if reply!.committed != nil, !reply!.sending { Task { await carryOut() } }
        // "Okay" only if there is nothing to ask first.
        case .acting: reply!.acting = true; if !reply!.okayed, doubt(reply!.words) == nil, await mouth.said.isEmpty { reply?.filler = "Okay."; await say("Okay.", id) }
        case .notMeant: reply!.mine = false; reply!.orders = []; if reply!.committed != nil { await letBe() }
        case .fromTask: reply!.fromTask = true
        case .ends(let said): if reply!.asksAgain == nil, reply!.pressed == nil { reply!.ends = true; reply!.bye = said }
        case .asksAgain(let q, let task): reply!.asksAgain = (q, task); reply!.ends = false
        }
    }

    private func say(_ piece: String, _ id: Int) async { let p = Line.withoutLabels(piece); if reply?.id == id, !p.isEmpty { await mouth.say(p) } }
    private func finished(_ id: Int) async {
        guard let r = reply, r.id == id else { return }
        reply!.thought = true
        if !r.orders.isEmpty { await carryOut(); return }
        if r.onlyActs { await dropAnswer(id); return }
        // Without an answer to this nothing is done, so they have to hear it. Only this: an answer in front of it isn't given again.
        if r.acting, !r.carriedOut, r.needs == nil { let said = await mouth.said, q = "Which one do you mean?"; guard reply?.id == id else { return }; reply!.needs = said.hasSuffix(q) ? q : nil }
        // Behind "Okay" for the rest of what they said.
        if let q = r.asksAgain, !r.asksForFile, !r.asksForName { reply!.silent = false; reply!.needs = [r.needs, q.words].compactMap(\.self).joined(separator: " "); await stillComes(id); await say(q.words, id) }
        if r.ends, !r.bye { reply!.bye = true; await say(Goodbye.words(errands.open, id), id) }
        if await mouth.said.isEmpty, reply?.silent != true { await say("Sorry, I couldn't come up with an answer.", id) }
        if reply?.id == id { reply!.generated = true }
    }

    // MARK: With the microphone off

    /// Whoever says nothing for so long has finished with what they were saying.
    private static let breath = 1.0
    /// With the microphone off, how long after the last result the call ends, how long a question on the screen keeps it, and a task.
    private static let after = 8.0, unanswered = 600.0, longest = 1800.0
    /// Understudy shows that the microphone is off, and opens it again when they press the key.
    private var rests: Bool { desk != nil && errands.can.contains(.rest) }

    /// A task was given in this call, so how long it goes on is decided here.
    private var isKept: Bool { rests && (entrusted || rested > 0 || !errands.busy.isEmpty) }

    private func restIfGiven() async {
        guard isKept, !ending, !toldOver, nameQuestion == nil else { return }
        let baseLastWord = max(lastUserWord, lastSpoken, taskEnded, wokeAt)
        // While others talk, or a video, what counts is the last word of those who talk with it, and not any sound.
        let theirs = who.stretches.filter { talkers.contains($0.voice) }.map(\.end).max().map { Double($0) / 1000 + rested } ?? -60
        let onlyOthers = !talkers.isEmpty && who.onlyOthers(than: talkers, since: max(0, Int((max(baseLastWord, theirs) - rested) * 1000)))
        let last = onlyOthers ? theirs : turns.lastSyllable, lastWord = !leftAlone && last > notMeantAt ? max(baseLastWord, last) : baseLastWord
        let replyActive = reply.map { r in !(onlyOthers && r.news == nil && r.mine != true) } ?? false
        makeSure(lastWord + KeepListening.wait(listensFor: listensFor(), questionOpen: false))
        let states = Set(errands.open.map(\.state))
        var state = KeepListening.State(
            now: now,
            lastWord: lastWord,
            // Or it isn't known yet whether that was meant for it.
            userSpeaking: turns.userIsSpeaking || checking || reply.map { $0.mine == nil } ?? false,
            replyActive: replyActive,
            newsPending: !news.isEmpty,
            hasRunningTask: states.contains(.working) || states.contains(.waiting),
            hasScreenQuestion: states.contains(.asking) || !openQuestions.isEmpty || missing != nil,
            lastAskedQuestion: KeepListening.endsInQuestion(lastSaid) || errands.justAsked || fileQuestion != nil,
            onlyOthers: onlyOthers,
            listensFor: listensFor(),
            runningLimit: KeepListening.runningSeconds
        )
        state.lastMeant = max(baseLastWord, reply.flatMap { $0.mine == true || $0.news != nil ? $0.audible ? now : $0.committed : nil } ?? -60); state.elsewhere = elsewhere; state.justGiven = isGiven
        let what = KeepListening.action(for: state)
        // The time is up in the middle of what one of them is saying. In a call with somebody else that isn't for this.
        if what != .stay, KeepListening.isAtLimit(state), !elsewhere, !onlyOthers, turns.userIsSpeaking, let v = voice(in: await ears.span()), talkers.contains(v), await cutShort() { return }
        switch what {
        case .stay: return
        case .rest: await rest()
        case .end:
            if let r = reply, r.news == nil, r.mine != true { r.task?.cancel(); reply = nil; await mouth.stop() }
            toldOver = true; clock("NOTHING LEFT"); tell(.over)
        }
    }
    /// Somebody who never pauses isn't left with nothing: what they have said so far counts, if it was meant for it. The microphone goes off all the same, and then it does that or answers.
    /// False: there were no words.
    private func cutShort() async -> Bool {
        let text = await ears.words()
        guard !resting, !ending, turns.userIsTalking, !text.isEmpty else { return resting || ending }
        // Whatever it has begun to think up was never looked at.
        if let r = reply, r.committed == nil { r.task?.cancel(); reply = nil; await mouth.stop() }
        clock("TIME IS UP"); tell(.hearing(text)); cutting = true
        for a in turns.cut(text) { await act(a) }
        cutting = false; await rest(keepsReply: true)
        return true
    }
    /// Another program has begun to use a microphone: they are dictating there or in a call, and that isn't meant for this. Only while it goes on listening after a task;
    /// alone with it, everything they say counts as said to it.
    func talkingElsewhere() async { if isKept, !resting { clock("ANOTHER APP LISTENS"); await rest() } }
    /// Another app uses a microphone, perhaps since before this call: then the microphone goes off soon after a task, as they talk to somebody there.
    func others(listen: Bool) { elsewhere = listen }
    private var elsewhere = false
    /// They have begun to type, so they don't want to talk: the microphone goes off, whatever is being said in the room.
    func typing() async { isTyping = true; await rest() }
    /// The microphone goes off now. What was only half said is nothing to act on.
    func rest(keepsReply: Bool = false) async {
        guard !resting, !ending else { return }
        resting = true; restBegan = now; toldOver = false; turns.reset(); latest = ""; leftover = []; speaker.volume(1); lowered = false
        clock("MICROPHONE OFF"); tell(.rest); await ears.forget()
        guard let r = reply else { return }
        if keepsReply, r.cutShort || r.committed != nil && !r.audible { await mouth.release(); return }
        if r.committed == nil { if committing { reply!.onlyActs = true } else { r.task?.cancel(); reply = nil; await mouth.stop() } }
        // The loudspeaker is opened anew, so what it is saying ends here. News comes again. What they asked it to do still gets done.
        else if r.news != nil || r.audible && !r.carriedOut && !r.acting && r.orders.isEmpty && !r.asksForName { await act(.interrupt); cuts = 0 }
        else if r.audible || r.carriedOut || r.sending { await mouth.release() }
        else if r.thought, r.orders.isEmpty { await dropAnswer(r.id) } else { reply!.onlyActs = true }
    }
    /// They have turned to something else before they could hear it.
    private func dropAnswer(_ id: Int) async { guard reply?.id == id else { return }; settleName(); reply!.task?.cancel(); reply = nil; await mouth.stop(); tell(.dropped("", nil)); tell(.listening) }
    var isResting: Bool { resting }
    /// The microphone is off, and so much time has gone by.
    func idle(_ seconds: Double) async { guard resting, !ending else { return }; rested += seconds; await followReply() }
    /// They have opened the microphone again. What it's just saying can wait, because they want to say something.
    func wake() async {
        isGiven = false; leftAlone = false; isTyping = false; toldOver = false; wokeAt = now; guard resting else { return }
        began = .infinity
        resting = false; voice = VoiceActivity(); gate = VoiceGate(); clock("MICROPHONE ON"); await ears.missed(now - restBegan)
        if reply != nil { await act(.interrupt); cuts = 0 }
    }
    /// They pressed the key while it was talking, because they want to say something: it is quiet at once and listens. What it was saying doesn't come again,
    /// but what they have asked it to do still gets done. If it has finished meanwhile, the press came too late for that, and it just goes on listening.
    func quiet() async {
        guard !resting, !ending, let id = reply?.id, reply!.audible, reply!.stopped == nil else { return }
        let done = await mouth.done, heard = await mouth.heard, said = await mouth.said
        guard !resting, !ending, let r = reply, r.id == id, !(r.generated && done) else { return }
        clock("KEY PRESSED"); isGiven = false; leftAlone = false; wokeAt = now
        if r.news == nil { reply!.pressed = now }
        if let n = r.news { dropUnheard([n], heard, said, byItself: true); await act(.interrupt); dropHalfHeard([n]) }
        // It was only saying "Okay", or that it is still working on it. What comes of it still comes.
        else if !r.filler.isEmpty, !r.thought || r.acting && !r.carriedOut, await dropFiller(r) {}
        else if let r = reply, r.id == id, let needs = r.needs, !r.again, !hasHeard(needs, r, heard, said) { reply!.again = true; await mouth.begin(held: true); if reply?.id == id { waitsForThem(); await say(needs, id) } }
        else if reply?.id == id { reply!.stopped = heard; agentEnded = now; lastSpoken = now; lastSaid = heard; toldNews = false; justBegun = false; await mouth.mute() }
        cuts = 0; echoUntil = now + 0.3; tell(.listening)
    }
    private func dropFiller(_ r: Reply) async -> Bool {
        reply!.okayed = r.filler == "Okay."
        guard await mouth.drop(r.filler) else { return false }
        if reply?.id == r.id { waitsForThem() }
        return true
    }
    /// They have 4 seconds to say something. If they do, what they had asked for goes along with that. Otherwise it goes on.
    private func waitsForThem() { reply!.stopped = nil; reply!.audible = false; reply!.filler = ""; reply!.ends = false }
    /// They pressed the key in what it said before this. Without it something they want wouldn't get done, so they still hear it.
    private func stillComes(_ id: Int) async {
        guard let r = reply, r.id == id, let heard = r.stopped else { return }
        await mouth.begin(held: true); if reply?.id == id { waitsForThem(); if !heard.isEmpty { tell(.agent(heard + "—", r.source)) } }
    }
    /// `needs` comes last in it.
    private func hasHeard(_ needs: String, _ r: Reply, _ heard: String, _ said: String) -> Bool {
        if r.asksForName, let q = nameQuestion { return heard.contains(q.doubt.name) }
        if r.asksForFile, let q = fileQuestion { return q.found.allSatisfy { heard.contains($0.name) } }
        let n = SpokenText.words(needs).count, h = SpokenText.words(heard).count; return min(h, h + n - SpokenText.words(said).count) * 2 >= n
    }
    /// A reply that they stopped with the key, and nothing is left to do. It counts as far as they have heard it, and a goodbye at its end doesn't.
    private func endStopped(_ r: Reply, _ heard: String, _ said: String) {
        stoppedIn = said
        dropUnheard(r.told, heard, said)
        if r.carriedOut || r.asksForFile || r.asksForName || r.asksAgain != nil { settle(r, heard, said); justBegun = !r.started.isEmpty } else { leave(r, heard, said) }
        dropHalfHeard(r.told)
    }
    /// Without work the call would be over at this time. What they have typed before the call ends without a word, so it looks whether anything is still open, and then every half a minute.
    private func makeSure(_ due: Double) {
        if now >= due, looked < due || now - looked >= 30, errands.open.contains(where: { [.working, .waiting].contains($0.state) }) { look() }
    }
    private func endIfDone() {
        guard !toldOver, reply == nil, news.isEmpty, nameQuestion == nil else { return }
        let since = max(agentEnded, taskEnded, restBegan), states = Set(errands.open.map(\.state)), quiet = now - since
        makeSure(since + Self.after)
        if quiet > (states.contains(.working) || states.contains(.waiting) ? Self.longest : states.contains(.asking) || isTyping ? Self.unanswered : Self.after) { toldOver = true; clock("NOTHING LEFT"); tell(.over) }
    }

    /// What was said and found so far, for when they go on after a while. It stays in the app's memory, and never gets into a file.
    struct Memory: Codable, Sendable { var history: [Said], results: [Errands.Result], names: [Int: String], recent: [Addressed.Said], ended: Set<Int>, filed: [Int: Filed], confirmed: [SoundsAlike], refused: [SoundsAlike] }
    struct Filed: Codable, Sendable { let goal: String, file: Files.Found }
    var memory: Memory? {
        var left = 12_000, from = history.endIndex
        while from > 0, left > 0 { from -= 1; left -= history[from].agent.count + history[from].user.reduce(0) { $0 + $1.text.count } + (history[from].marked?.count ?? 0) }
        return history.isEmpty ? nil : Memory(history: history[from...].suffix(40), results: errands.results, names: names, recent: recent, ended: ended, filed: filed.mapValues { Filed(goal: $0.goal, file: $0.file) }, confirmed: confirmed, refused: refused)
    }
    /// They go on with an earlier conversation.
    func remember(_ m: Memory) async {
        // Whatever was asked in this call came later.
        let before = m.results.map(\.asked).max() ?? 0; for i in errands.results.indices { errands.results[i].asked += before }
        history = m.history + history; let new = errands.results; errands.results = m.results; for r in new { errands.add(r, isOld: !r.told) }; names.merge(m.names) { $1 }; recent = (m.recent + recent).suffix(12); ended.formUnion(m.ended)
        filed.merge(m.filed.mapValues { ($0.goal, $0.file) }) { $1 }; given = given.mapValues { $0 + m.history.count }; confirmed = m.confirmed + confirmed; refused = m.refused + refused
        for i in errands.open.indices { let t = errands.open[i].task; errands.open[i].name = names[t]; if let f = filed[t] { errands.open[i].goal = f.goal } }
        if lastSaid.isEmpty { await brain.prepare(past, several: who.several, tasks: desk != nil) }
    }

    /// It stays quiet while it thinks, and the screen shows that it's working. Only after this many seconds it says so, once for each question.
    private static let patience = 2.6, stalling = "Still working on it."

    /// Runs with every bit of microphone sound: notices when a reply starts, takes long or ends.
    /// Whenever it waits for something, the reply may be gone afterwards, so it looks again each time.
    private func followReply() async {
        await sendAsHeard(); await tellNews(); await askForFileAgain()
        if resting { endIfDone() } else { await restIfGiven() }
        if resting || isKept || reply != nil || !news.isEmpty || errands.open.contains(where: { [.working, .waiting, .asking].contains($0.state) }) || now - max(voiceEnded, agentEnded, taskEnded) < 120 { toldNobody = 0 } else if now - toldNobody > 10 { toldNobody = now; tell(.nobody) }
        guard let r = reply, let asked = r.committed else { return }
        func gone() -> Bool { reply?.id != r.id }
        let held = await mouth.isHeld, sound = await mouth.hasSound, audible = await mouth.audible; if gone() { return }
        if r.onlyActs { return }
        if !r.audible, held {
            if let p = r.pressed, !resting, now - p < 4 { return }
            // It waits for a gap. In a group that goes on and on it doesn't wait for ever, but it gives the one it answers more time to go on.
            if !turns.userIsTalking || !turns.userIsSpeaking && now - turns.lastSyllable > 0.5 { await mouth.release() } else if who.several, sound {
                let waited = now - (r.waiting ?? now), other = someoneElse(than: r); reply!.waiting = r.waiting ?? now
                if other ? now - voiceEnded > 0.3 || waited > 2 : waited > 4 { speaker.volume(1); lowered = false; await mouth.release() }
            }
            if gone() { return }
        }
        if !r.audible, audible {
            clock("SOUND"); if let n = r.news, n.result != nil { logTimes("Talk Back: a result, first word %.2f s after it came, microphone %@", real - n.came, resting ? "off" : "on") }
            reply!.audible = true; settleName(); carried = []; undecided = []; asides.removeFirst(min(r.asides, asides.count)); reply!.asides = 0; givenUp = 0
            // They have said something to it, so it wasn't a video that cut it off, and what they had heard of the news is enough for them.
            if r.news == nil { cuts = 0; news.removeAll { $0.again && $0.tries > 1 }; tell(.answered(after: now - asked)) }; tell(.speaking(r.source)); telling = ""
        } else if !r.audible, r.mine == true, r.spokeUp == 0, !stalled, now - asked > Self.patience, !turns.userIsTalking, await mouth.said.isEmpty {
            if gone() { return }
            stalled = true; reply!.spokeUp = 1; reply!.filler = Self.stalling; await mouth.say(Self.stalling)
        }
        if reply?.audible == true, r.stopped == nil { let all = await mouth.said; if gone() { return }; if all != telling { telling = all; tell(.saying(all)) } }
        if r.generated, await mouth.done {
            // They may have pressed the key just now.
            let said = await mouth.said; if gone() || reply!.pressed != r.pressed { return }
            if let heard = r.stopped { reply = nil; stalled = false; endStopped(r, heard, said); await mouth.stop(); await brain.prepare(past, several: who.several, tasks: desk != nil); tell(.listening); return }
            if r.silent, !r.audible { settleName(); carried = []; undecided = []; asides.removeFirst(min(r.asides, asides.count)); givenUp = 0; cuts = 0; news.removeAll { $0.again && $0.tries > 1 }; clock("NOTHING TO SAY") }
            finishReply(r, said)
            await mouth.stop()
            if r.ends { tell(.goodbye); return }
            await brain.prepare(past, several: who.several, tasks: desk != nil)
            tell(.listening)
        }
    }

    /// They can answer in the last second of a question, before playback has quite finished.
    private func finishReply(_ r: Reply, _ said: String) {
        reply = nil; stalled = false; cuts = 0; lastSaid = said; agentEnded = now; if r.news?.isDoing != true { lastSpoken = now }; toldNews = r.news != nil; echoUntil = now + (KeepListening.endsInQuestion(said) ? 0 : 0.3);        // the room and the microphone take a moment
        if r.news == nil, r.mine == true { lastUserWord = max(lastUserWord, r.committed ?? now); noteTalker(r) }
        justBegun = !r.started.isEmpty; hasTold(r, said)
        haveHeard(r.told); haveHeard([r.news].compactMap(\.self), byItself: true)
        if !said.isEmpty || r.silent { history.append(Said(user: r.user, agent: said, byHaiku: r.source == .haiku, fromTask: r.fromTask, done: r.done, about: r.news.flatMap(about), marked: r.marked, note: r.note)); remember(r.new, said, r.note); hasEnded(r, said); isOver(r, said) }
        if !said.isEmpty { tell(.agent(said, r.source)) }
    }
}
