import Foundation

/// The connection to Understudy, the app that works for the user out of sight: what is sent, what comes back, and how that sounds.
/// One JSON object a line; mac/app/VOICE.md describes it (version 5 works in front of the user, 4 is the voice inside Understudy, with the messages of version 3; version 2 has no calls from the key, version 1 only knows `task` and `stop`).
public enum Understudy {
    /// One of the user's tasks, spoken or typed.
    public struct Job: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable { case waiting, working, asking, paused, done, failed, stopped
            public var over: Bool { [.done, .failed, .stopped].contains(self) }
        }
        public var task: Int, goal: String, state: State
        /// While it waits: its place in line, 1 is next, and what it waits for.
        public var line: Int?, why: String?
        /// What it does right now. Can have words from web pages in it, like `why` and `answer`: for saying out loud, never for deciding anything.
        public var doing: String?
        public var seconds = 0, answer = "", spoken = true
        /// What it is called when talking about it: "the train prices". Only tasks from this call have one.
        public var name: String?
        /// Its page is on the screen now, because that is what they asked for.
        public var opened: Bool?
        /// They want it to stay out of sight: nothing comes up when it ends, and nothing is read out.
        public var background: Bool?
        /// They want it later and nothing was running, so it hasn't begun and waits until they say go. It counts as `paused`, but nobody has put it on hold.
        public var later: Bool?
        public init(task: Int, goal: String, state: State = .working, line: Int? = nil, why: String? = nil, doing: String? = nil, seconds: Int = 0, answer: String = "", spoken: Bool = true, name: String? = nil) {
            (self.task, self.goal, self.state, self.line, self.why, self.doing, self.seconds, self.answer, self.spoken, self.name) = (task, goal, state, line, why, doing, seconds, answer, spoken, name)
        }
        init?(_ d: Any) {
            guard let d = d as? [String: Any], let task = d["task"] as? Int else { return nil }
            self.init(task: task, goal: d["goal"] as? String ?? "", state: (d["state"] as? String).flatMap(State.init) ?? .working, line: d["line"] as? Int, why: d["why"] as? String, doing: d["doing"] as? String,
                      seconds: d["seconds"] as? Int ?? 0, answer: d["answer"] as? String ?? "", spoken: d["spoken"] as? Bool ?? true)
            opened = d["opened"] as? Bool; background = d["background"] as? Bool
            // One that is only at the end of the line starts by itself, and is like any other that waits.
            later = state == .paused ? d["later"] as? Bool : nil
        }
    }
    /// What the pill on the screen asks the user for. `signin`: they have to sign in somewhere themselves; `switch`: a switch in System Settings is off.
    public enum Need: String, Codable, Sendable { case approve, login, screen, help, signin, `switch` }
    /// What the other side can do in this build. Nothing else is ever promised.
    /// `front`: the user's tasks run on their own screen, where they can watch; `tabs` and `media`: their own Safari's tabs and what is playing; `apps`: clicking and typing in any app.
    public enum Can: String, Codable, Sendable { case front, tabs, media, apps
        /// It knows a call whose microphone is off while the work goes on, and can open the microphone again for the user's key.
        case rest
        /// It counts what this app spends on Claude, for its limit and for "What it costs".
        case spent
        /// The sound's volume and mute, the screen's brightness, dark mode.
        case volume, brightness, dark
        /// It can get ready for a task that may come in a moment, without anything to be seen of it.
        case maybe
        /// It takes the answer to a question that a task ended with, in the user's own words, and knows itself what was asked.
        case answers
    }
    /// How a result is there already, so that it isn't read out: its page is on their screen, or they wanted it to stay in the background.
    public enum Shown: String, Codable, Sendable { case opened, background
        init?(_ d: [String: Any]) { if d["opened"] as? Bool == true { self = .opened } else if d["background"] as? Bool == true { self = .background } else { return nil } }
    }
    public enum News: Codable, Equatable, Sendable {
        /// Connected: what the other side can do, and the tasks it has.
        /// `recent`: what they asked for in their last tasks, in their own words, newest first.
        case here(version: Int, [Job], can: Set<Can> = [], recent: [String] = [])
        /// `task` is missing when another program asks, `who` then says which one.
        case question(Int?, task: Int?, Need, who: String, text: String), answered(Int?, task: Int?)
        /// `aside`: it makes room for a newer one of theirs, and goes on by itself afterwards (`started`).
        case started(Int), aside(Int), doing(Int, String), done(task: Int, state: String, goal: String, answer: String, shown: Shown? = nil)
        /// They typed this one while a call is on. Its result is told like that of a spoken one.
        case typed(Job)
        /// They pressed the key: start the call with this number, or end it.
        case listen(Int?), hush(Int?)
        /// They pressed the key while this app was talking: be quiet at once, and go on listening in the same call.
        case quiet(Int?)
        /// The shortcut while thinking. Finish the spoken wish without waiting for them to type.
        case micOff(Int?)
        /// They have begun to type into the box: the microphone of this call has to go off, and the call goes on.
        case typing(Int?)
        /// They wanted to see the page of this task, which is over. It was on its way, and then it didn't come up.
        case unopened(Int)
        /// What they have set as the limit for Claude is used up, for this "day" or "month". Nil: it isn't.
        case limit(String?)
    }
    /// What Understudy's box shows of a call. Only for showing: never a task or a yes.
    public struct Showing: Codable, Equatable, Sendable {
        /// `listening`: the microphone is on, even if the models still load. `resting`: it is off, but the call goes on and tells what comes of the tasks. `ending`: it is off, and the transcript gets finished.
        public enum State: String, Codable, Sendable { case starting, listening, thinking, speaking, resting, ending, off }
        public var state: State, heard: String, said: String, problem: String?
        public init(_ state: State, heard: String = "", said: String = "", problem: String? = nil) { (self.state, self.heard, self.said, self.problem) = (state, heard, said, problem) }
    }
    public enum Order: Codable, Equatable, Sendable {
        case hello, warm, status, playing
        /// They may have asked for this, and may still go on. Nothing of it may show, and nothing happens. The same words as a `task` make it real; without them it is dropped.
        case maybe(String)
        /// It starts at once, and an earlier one that is in its way steps aside. `after`: not before all of these are over. `with`: said in the same breath as that one, so it
        /// comes right behind it and doesn't push it away. `later`: at the end of the line, and if nothing else runs, when they say go.
        /// `answers`: this is only what they say to the question that task ended with, word for word. It goes on with the wish of that one.
        case task(String, after: [Int] = [], with: Int? = nil, later: Bool = false, background: Bool = false, answers: Int? = nil)
        case tell(Int, String), pause(Int?), resume(Int?), move(Int, line: Int), stop(Int?)
        /// Go for all that were kept for later, one after the other.
        case go
        /// Brings up the page of a task that is over, from version 2 on.
        case open(Int)
        /// Brings up the page of System Settings with the switch that this question is about, from version 5 on. It allows nothing by itself.
        case settings(Int)
        /// How the call with this number goes, from version 3 on.
        case call(Int?, Showing)
        /// How loud the user is in that call, 0 to 1. Gets no reply.
        case level(Int, Double)
        /// What a request to Claude has cost, in dollars. Gets no reply.
        case spent(Double)
    }
    public struct Reply: Codable, Equatable, Sendable {
        public var version: Int?, task: Int?, state: Job.State?, line: Int?
        /// Which ones were stopped, paused or resumed.
        public var which: [Int] = [], jobs: [Job] = [], error: String?
        /// They pressed the key and are waiting for this call to start.
        public var listen = false, call: Int?, can: Set<Can> = []
        /// Their last tasks in their own words, newest first: only a hint for names that sound alike.
        public var recent: [String] = []
        /// The new task stays out of sight.
        public var background = false
        /// It is on its way, and nobody knows yet whether it gets there.
        public var pending = false
        /// The limit for Claude that is used up.
        public var limit: String?
        /// Whether something plays that a pause would stop.
        public var playing = false
        public init(version: Int? = nil, task: Int? = nil, state: Job.State? = nil, line: Int? = nil, which: [Int] = [], jobs: [Job] = [], error: String? = nil) {
            (self.version, self.task, self.state, self.line, self.which, self.jobs, self.error) = (version, task, state, line, which, jobs, error)
        }
    }
    public enum Line: Equatable {
        /// The reply to the order with this number.
        case reply(Int, Reply), news(News), refused(String), other
    }

    public static func write(_ order: Order, _ id: Int) -> Data {
        var d: [String: Any] = ["id": id]
        switch order {
        case .level(let n, let v): d = ["do": "level", "call": n, "level": NSDecimalNumber(string: String(v))]
        case .spent(let v): d = ["do": "spent", "dollars": NSDecimalNumber(string: String(format: "%.7f", v))]
        // It can go on with the microphone off, and switches it off when they begin to type.
        case .hello: d["do"] = "hello"; d["version"] = 5; d["can"] = ["rest", "typing", "maybe", "quiet", "micOff"]
        case .warm: d["do"] = "warm"
        case .maybe(let goal): d["do"] = "maybe"; d["goal"] = goal
        case .status: d["do"] = "status"
        case .playing: d["do"] = "playing"
        case .task(let goal, let after, let with, let later, let background, let answers): d["do"] = "task"; d["goal"] = goal; if !after.isEmpty { d["after"] = after.count == 1 ? after[0] : after }; d["with"] = with; d["answers"] = answers; if later { d["later"] = true }; if background { d["background"] = true }
        case .tell(let task, let text): d["do"] = "tell"; d["task"] = task; d["text"] = text
        case .pause(let task): d["do"] = "pause"; d["task"] = task
        case .resume(let task): d["do"] = "resume"; d["task"] = task
        case .go: d["do"] = "resume"; d["later"] = true
        case .move(let task, let line): d["do"] = "move"; d["task"] = task; d["line"] = line
        case .stop(let task): d["do"] = "stop"; d["task"] = task
        case .open(let task): d["do"] = "open"; d["task"] = task
        case .settings(let q): d["do"] = "settings"; d["q"] = q
        case .call(let n, let s): d["do"] = "call"; d["call"] = n; d["state"] = s.state.rawValue; d["heard"] = s.heard; d["said"] = s.said; d["problem"] = s.problem
        }
        return try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
    }

    public static func read(_ line: String) -> Line {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return .other }
        let task = d["task"] as? Int
        switch d["event"] as? String {
        case nil: break
        case "question"?:
            let need = (d["kind"] as? String).flatMap(Need.init) ?? .approve
            // Where that switch is, on a line of its own.
            let text = [d["text"] as? String ?? "", need == .switch ? d["detail"] as? String ?? "" : ""].filter { !$0.isEmpty }.joined(separator: "\n")
            return .news(.question(d["q"] as? Int, task: task, need, who: d["who"] as? String ?? "", text: text))
        case "answered"?: return .news(.answered(d["q"] as? Int, task: task))
        case "started"?: return task.map { .news(.started($0)) } ?? .other
        case "paused"?: return task.map { .news(.aside($0)) } ?? .other
        case "doing"?: return task.map { .news(.doing($0, d["text"] as? String ?? "")) } ?? .other
        case "done"?: return task.map { .news(.done(task: $0, state: d["state"] as? String ?? "", goal: d["goal"] as? String ?? "", answer: d["answer"] as? String ?? "", shown: Shown(d))) } ?? .other
        case "typed"?: return d["task"].flatMap(Job.init).map { .news(.typed($0)) } ?? .other
        case "listen"?: return .news(.listen(d["call"] as? Int))
        case "hush"?: return .news(.hush(d["call"] as? Int))
        case "quiet"?: return .news(.quiet(d["call"] as? Int))
        case "micOff"?: return .news(.micOff(d["call"] as? Int))
        case "typing"?: return .news(.typing(d["call"] as? Int))
        case "unopened"?: return task.map { .news(.unopened($0)) } ?? .other
        case "limit"?: return .news(.limit(d["reached"] as? String))
        default: return .other
        }
        if let id = d["id"] as? Int {
            let list = d["tasks"] as? [Any] ?? []
            var r = Reply(version: d["version"] as? Int, task: task, state: (d["state"] as? String).flatMap(Job.State.init), line: d["line"] as? Int, which: d["stopped"] as? [Int] ?? list.compactMap { $0 as? Int }, jobs: list.compactMap(Job.init), error: d["error"] as? String)
            r.playing = d["playing"] as? Bool ?? false
            r.listen = d["listen"] as? Bool ?? false; r.call = d["call"] as? Int; r.can = Set((d["can"] as? [String] ?? []).compactMap(Can.init)); r.background = d["background"] as? Bool ?? false; r.limit = d["limit"] as? String; r.pending = d["pending"] as? Bool ?? false
            r.recent = (d["recent"] as? [Any] ?? []).prefix(20).compactMap { ($0 as? String).map { String($0.prefix(400)) } }; return .reply(id, r)
        }
        return (d["error"] as? String).map(Line.refused) ?? .other
    }

    /// The socket this process may use, if any. The user's own Understudy only listens to the app itself, started the ordinary way, without arguments.
    /// Every test mode needs a private copy, in the folder `UNDERSTUDY_HOME`.
    public static func socket(arguments: Int, home: String?, standard: URL = .applicationSupportDirectory.appending(path: "Understudy")) -> String? {
        guard let home, !home.isEmpty else { return arguments == 1 ? standard.appending(path: "voice.sock").path : nil }
        // By any way of writing it, and through links too.
        func real(_ path: String) -> String { realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } ?? URL(fileURLWithPath: path).standardizedFileURL.path }
        // And by what it is: the same folder has other paths too.
        func place(_ path: String) -> [UInt64]? { var s = stat(); return stat(path, &s) == 0 ? [UInt64(bitPattern: Int64(s.st_dev)), s.st_ino] : nil }
        if arguments != 1, real(home).lowercased() == real(standard.path).lowercased() || place(home) != nil && place(home) == place(standard.path) { return nil }
        return URL(fileURLWithPath: home).appending(path: "voice.sock").path
    }

    // MARK: How it sounds

    /// The start of a sentence about this task: "About the train prices: ".
    public static func about(_ j: Job) -> String { "About \(called(j)): " }
    public static func called(_ j: Job) -> String {
        if let n = j.name?.trimmingCharacters(in: .whitespaces), let first = n.split(separator: " ").first {
            // "Tomorrow's weather" needs none either.
            return articles.contains(first.lowercased()) || first.replacingOccurrences(of: "’", with: "'").hasSuffix("'s") ? n : "the " + n
        }
        // Nobody says a whole request to name it.
        let words = j.goal.split(whereSeparator: \.isWhitespace), short = words.prefix(9).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .,;:?!"))
        return short.isEmpty ? "the other task" : "“\(short)”"
    }
    private static let articles: Set<String> = ["the", "a", "an", "my", "your", "our", "his", "her", "their", "this", "that", "these", "those", "where", "when", "what", "who", "how", "why", "which", "whether"]
    /// Not more than anybody wants to listen to; all of it is on the pill.
    private static func short(_ s: String, _ most: Int) -> String {
        guard s.count > most else { return s }
        let part = s.prefix(most); return (part.lastIndex { ".!?\n".contains($0) }.map { String(part[...$0]) } ?? part + "…") + " There's more on the screen."
    }
    /// What came back, ready to be spoken. If it's too long, the question at its end still comes.
    private static func told(_ answer: String) -> String {
        let all = sentence(answer), part = short(all, 900)
        guard part != all, let q = KeepListening.closingQuestion(answer), q.count <= 300, !part.contains(q) else { return part }
        return part + " " + q
    }
    private static func sentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines); guard let last = t.last else { return "" }
        return t.prefix(1).uppercased() + t.dropFirst() + (last.isPunctuation && !"”\")".contains(last) || t.dropLast().last.map { ".?!".contains($0) } == true && "”\")".contains(last) ? "" : ".")
    }
    /// The name of a program that asks. It named itself, so nothing longer than a name is said.
    static func program(_ who: String) -> String {
        let n = who.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" }.map(String.init).joined().split(separator: " ")
        return n.isEmpty || n.count > 3 || who.count > 24 ? "Another app" : n.joined(separator: " ")
    }

    /// The name of a site, an app or a switch. Nothing longer than a name is said.
    public static func place(_ text: String) -> String? {
        let n = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " -.&".unicodeScalars.contains($0) }.map(String.init).joined().split(separator: " ")
        return n.isEmpty || n.count > 5 || text.count > 40 ? nil : n.joined(separator: " ")
    }

    /// What it asks when a switch is off. Only to these a plain yes means that page.
    public static let offers = ["Shall I open that page?", "Shall I bring Safari to the front?"]
    /// Its name for the models, if it is one that's known.
    public static func knownSwitch(_ text: String) -> String {
        let first = text.split(separator: "\n").first.map(String.init) ?? ""
        return switches.contains(first) ? first : "for that"
    }
    /// macOS renames them: "Accessibility" is called "Device Control and Data Access" since macOS 27. So its own names count too, in the language it is set to.
    private static let switches: Set<String> = {
        let usual = ["Accessibility", "Automation", "Screen Recording", "Screen & System Audio Recording", "Input Monitoring", "Allow JavaScript from Apple Events"]
        guard let b = Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex") else { return Set(usual) }
        let own = ["ACCESSIBILITY", "AUTOMATION", "SCREEN_CAPTURE", "SCREENANDAUDIOCAPTURE", "LISTEN_EVENT"].map { (k: String) in (k, b.localizedString(forKey: k, value: "", table: "Localizable")) }
        return Set(usual + own.filter { $0.1 != $0.0 && !$0.1.isEmpty && $0.1.count <= 60 }.map(\.1))
    }()
    /// This switch isn't in System Settings, and nothing can open its page from outside.
    public static func isInSafari(_ name: String?) -> Bool { name?.contains("JavaScript") == true }

    /// What is said about a piece of news. `job`: the task it is about, if it is one of the user's. `clear`: nobody can wonder which one is meant.
    /// `deaf`: the microphone is off, so nothing is asked that only their voice could answer.
    public static func spoken(_ news: News, _ job: Job?, clear: Bool, deaf: Bool = false) -> String? {
        let about = clear ? "" : job.map(Self.about) ?? ""
        switch news {
        case .here, .answered, .started, .aside, .typed, .listen, .hush, .quiet, .micOff, .typing, .limit: return nil
        case .doing: return job.flatMap { progress($0, clear: clear) }
        case .unopened: return about + unopened
        case .question(_, let task, let need, let who, let text):
            // Another program: only who wants what, never its own words.
            if task == nil {
                return program(who) + [.approve: " needs your okay for a step.", .login: " is asking for a login.", .screen: " would like to use your screen.", .help: " needs you to do something yourself."][need, default: " needs you to do something yourself."] + " It's waiting on the screen."
            }
            switch need {
            case .approve: let what = sentence(String(text.prefix(300))); return about + "One step needs your okay. " + (what.isEmpty ? "" : what + " ") + "Please answer on the screen."
            // In front of them, once for each site: "May I work on example.com in your Safari?"
            case .login where text.hasPrefix("May I work on "): return about + (text.firstMatch(of: #/^May I work on (\S+) in your Safari\?$/#).flatMap { place(String($0.output.1)) }.map { "May I work on \($0) in your Safari?" } ?? "May I work on this site in your Safari?") + " Please answer on the screen."
            // Once for each app of theirs: "May I work in Notes?"
            case .login where text.hasPrefix("May I work in "): return about + "May I work in \(place(String(text.dropFirst(14).prefix { $0 != "?" })) ?? "this app")? Please answer on the screen."
            case .login: return about + "This one needs a login from you. It's waiting on the screen."
            case .signin: return about + "Your turn: please sign in" + (place(text).map { " to " + $0 } ?? "") + ". I'll go on once you're in."
            case .switch:
                let parts = text.split(separator: "\n", maxSplits: 1).map(String.init), name = parts.first.flatMap(place), hint = parts.count > 1 ? sentence(String(parts[1].prefix(200))) + " " : ""
                return about + (name.map { "For that I need the switch “\($0)”, and it's off. " } ?? "For that I need a switch that's off. ") + hint + (deaf ? "There's a button for it on the screen." : isInSafari(name) ? offers[1] : offers[0])
            case .help: return about + "I need you to do one step yourself. It's waiting on the screen."
            case .screen: return about + "I can't do this one in the background, so I'd need your screen for a moment. You can allow it on the screen."
            }
        case .done(_, "done", _, let answer, .opened):
            let rest = told(answer)
            return about + (rest.isEmpty ? "It's open." : rest)
        case .done(_, "done", _, let answer, .background):
            return about + (KeepListening.closingQuestion(answer) == nil ? "That's done. It's waiting on the screen." : "There's a question on the screen.")
        case .done(_, let state, _, let answer, _):
            // "That isn't done. It didn't work: …" says it twice.
            let why = "It didn't work: ", isOurs = state != "done" && answer.hasPrefix(why)
            let raw = isOurs ? String(answer.dropFirst(why.count)) : answer
            let cleaned = isOurs || answer == "Stopped by the user." ? Self.toYou(raw) : raw
            let rest = told(cleaned)
            switch state {
            case "done": return about + (rest.isEmpty ? "That's done." : rest)
            case "stopped": return about + "That was stopped." + (["", "Stopped.", "Stopped"].contains(rest) ? "" : " " + rest)
            default:
                if KeepListening.closingQuestion(raw) != nil { return about + rest }
                return about + (rest.isEmpty ? "That isn't done." : "That isn't done. " + rest)
            }
        }
    }

    /// Replaces "the user" / "the user's" with "you" / "your" in our own fixed error texts (never in model-written answers).
    private static func toYou(_ text: String) -> String {
        var t = text
        t = t.replacing(#/(?i)\bthe user['’]s\b/#, with: "your")
        t = t.replacing(#/(?i)\bthe user doesn['’]t\b/#, with: "you don't")
        t = t.replacing(#/(?i)\bthe user hasn['’]t\b/#, with: "you haven't")
        t = t.replacing(#/(?i)\bthe user is\b/#, with: "you are")
        t = t.replacing(#/(?i)\bthe user has\b/#, with: "you have")
        t = t.replacing(#/(?i)\bthe user does\b/#, with: "you do")
        t = t.replacing(#/(?i)\bthe user\b/#, with: "you")
        return t
    }

    /// The same in a few words, for when it has been cut off twice: what is there, and that all of it is on the screen.
    public static func brief(_ news: News, _ job: Job?, clear: Bool) -> String? {
        guard let full = spoken(news, job, clear: clear, deaf: true) else { return nil }
        let about = clear ? "" : job.map(Self.about) ?? "", short: String = switch news {
        case .question(_, task: nil, _, let who, _): program(who) + " needs you, on the screen."
        case .question(_, _, .signin, _, _): about + "Please sign in, on the screen."
        case .question(_, _, .approve, _, _): about + "I need your okay, on the screen."
        case .question: about + "I need you for a moment, on the screen."
        case .done(_, let state, _, let answer, _) where state != "stopped" && KeepListening.closingQuestion(answer) != nil: about + "There's a question on the screen."
        case .done(_, "done", _, _, .opened): about + "It's open."
        case .done(_, "done", _, _, _): about + "That's done. It's on the screen."
        case .done(_, "stopped", _, _, _): about + "That was stopped."
        case .done: about + "That isn't done. It says why on the screen."
        default: full
        }
        return SpokenText.words(full).count <= SpokenText.words(short).count ? full : short
    }

    /// What is said when they want to see the page of a task that is over. Never that it is open before it is there.
    public static func opened(_ r: Reply) -> String { r.error != nil ? unopened : r.pending ? "Okay, I'm opening it." : "Okay, it's open." }
    private static let unopened = "I can't open that one. Have a look at the screen, the result is there."

    /// What is said when tasks were handed over. `later`: they wanted it later. `turn` only varies the words.
    public static func taken(_ tasks: [Reply], after: Bool, later: Bool = false, front: Bool = false, _ turn: Int) -> String {
        let waiting = tasks.filter { $0.state == .waiting }, kept = tasks.count { $0.state == .paused }
        // Nothing starts these but a word from them, so they have to know.
        if kept > 0, kept == tasks.count { return kept > 1 ? "Okay, they're on your list. Say go when you want them." : "Okay, it's on your list. Say go when you want it." }
        if kept > 0 { return "Okay. The other \(kept > 1 ? "ones are" : "one is") on your list until you say go." }
        // They see all of them happen.
        if tasks.count > 1, front { return "Okay." }
        if tasks.count > 1 { return after ? "Okay, one after the other." : waiting.count == tasks.count ? "Okay, they're in line." : tasks.count == 2 ? "Okay, I'm on both." : "Okay, I'm on all of them." }
        // In front of them they see it happen, so there is nothing to explain.
        guard let one = waiting.first else { return front && !tasks[0].background ? "Okay." : ["Okay, I'm on it.", "Okay, on it."][turn % 2] }
        return after ? "Okay, I'll do that right after." : later ? "Okay, I'll do that after the rest." : one.line.map { $0 > 1 ? "Okay, it's number \($0) in line." : "Okay, that's next." } ?? "Okay, it's in line."
    }

    /// A sign of life in a task that takes long. Nil: there is nothing real to say.
    public static func progress(_ j: Job, clear: Bool) -> String? {
        guard j.state == .working, let d = j.doing?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !d.isEmpty else { return nil }
        return (clear ? "" : about(j)) + "I'm still on it. I'm " + (d.hasPrefix("in front of you") ? "working " : "") + d.prefix(1).lowercased() + d.dropFirst().prefix(79) + "."
    }

    static func time(_ seconds: Int) -> String? {
        switch seconds {
        case ..<20: nil
        case ..<45: "about half a minute"
        case ..<90: "about a minute"
        case ..<3000: "about \(Int((Double(seconds) / 60).rounded())) minutes"
        default: "about \(max(1, Int((Double(seconds) / 3600).rounded()))) hour" + (seconds < 5400 ? "" : "s")
        }
    }
    private static func now(_ j: Job) -> String {
        let t = time(j.seconds)
        switch j.state {
        case .working:
            let d = j.doing.map { String($0.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) } ?? ""
            return (d.isEmpty ? "I'm still on it" : "I'm \(d.prefix(1).lowercased() + d.dropFirst()) right now") + (t.map { ". It's been \($0)." } ?? ".")
        case .asking: return "It's waiting for you on the screen."
        case .paused: return j.later == true ? "It's on your list until you say go." : "It's on hold."
        case .waiting:
            // It has made room for a newer one.
            if let w = j.why, w.lowercased().hasPrefix("it goes on ") { return sentence(w) }
            if let w = j.why, !w.isEmpty { return "It hasn't started yet: " + sentence(w).prefix(1).lowercased() + sentence(w).dropFirst() }
            return "It hasn't started yet" + (j.line.map { $0 == 1 ? ", but it's next." : ", it's number \($0) in line." } ?? ".")
        case .done: return "That one is done."
        case .failed: return "That one didn't work."
        case .stopped: return "That one was stopped."
        }
    }
    /// The answer to "how's it going?". `named`: it was just about another one, so say which.
    public static func status(_ jobs: [Job], named: Bool = false) -> String {
        let open = jobs.filter { !$0.state.over }
        guard let one = open.first else { return "Nothing's running right now." }
        func full(_ j: Job) -> String { let c = called(j); return c.prefix(1).uppercased() + c.dropFirst() + ": " + now(j) }
        if open.count == 1 { return named ? full(one) : now(one) }
        let told = open.prefix(3).map(full), more = open.count - told.count
        return "\(["Two", "Three", "Four", "Five"].dropFirst(open.count - 2).first ?? String(open.count)) things. " + told.joined(separator: " ") + (more > 0 ? " And \(more) more." : "")
    }

    /// Plainly something to do, look up or know, so Apple's model would only hand it on. Nil answers nothing by itself: then that model decides.
    public static func isForHaiku(_ text: String, tasksOnly: Bool = false) -> Bool {
        guard !text.contains("\n") else { return false }
        let w = SpokenText.words(text).joined(separator: " ").replacing(#/^((hey|hi|okay|ok|alright|well|so|and|oh|no|yeah|yes|great|cool|now|then|um|uh|also|just|please|quickly|under ?study|talk ?back|can you|could you|would you|will you|can we|let's|go ahead and|i want you to|i need you to|i'd like you to|help me) )+/#, with: "")
            // "In Notes, add a line".
            .replacing(#/^in (my |the |this )?\w+ (\w+ )?(?=(add|write|type|make|change|create|open|select|delete|remove|find|click|press|put|set|turn|save|start|show|move|rename|copy|paste|insert|play|go) )/#, with: "")
        // Small talk stays on this Mac: whatever is about the two of them, or about how they are.
        if w.firstMatch(of: #/^(go to sleep|go on|what's (up|new|good|wrong)$|tell me (about yourself|more about you)|see you|look at you)\b|\b(your name|you feel|you doing|are you|do you (like|think|feel|have|know me)|about you|going on|it going|up with you)\b/#) != nil { return false }
        if w.firstMatch(of: #/^((go|navigate|head|scroll|get me|take me) (to|back|down|up|over|into)|(open|show|find|play|pause|mute|unmute|skip|close|reopen|minimize|maximize|book|order|buy|search|google|look (up|for|at)|look (it|that|this|something) up|check|compare|download|upload|install|rename|move|delete|remove|change|undo|redo|select|quit|highlight|insert|click|press|type|fill|sign (me )?(in|into|up|out)|log (me )?(in|into|out)|turn (it|that|this|the|my|on|off|up|down)|switch|bring|pull up|send|write|create|make|set|start|add|put|run|print|save|copy|paste|remind|read) )/#) != nil { return true }
        return !tasksOnly && w.firstMatch(of: #/^((translate|calculate|convert|explain) |(what|when|where|who|which)('s| is| are| was| were| did| does| year| time| day) |(why|how) (is|are|do|does|did|many|much|long|far|tall|old|big|high|fast) )/#) != nil
    }

    /// The same, also when it comes after something else: "The soup is nearly done. Read me the next step."
    public static func endsForHaiku(_ text: String) -> Bool { [text, SpokenText.sentences(text).last ?? ""].contains { isForHaiku($0) || PlainTask.isRequest($0, alone: true) } }

    /// A plain yes, to a question where nothing can go wrong.
    public static func agrees(_ text: String) -> Bool {
        SpokenText.words(text).joined(separator: " ").wholeMatch(of: #/((yes|yeah|yep|yup|sure|ok|okay|please|absolutely|definitely|of course|go ahead|do it|do that|yes please|open (it|that|that page|the page|settings|system settings|it up)( for me)?|for me|thanks|thank you|and|please do)( |$))+/#) != nil
    }

    /// `go`: the only one that is on hold or kept for later.
    public enum Quick: Equatable { case status, stop, go }
    /// The plainest things to say about tasks that are under way. They need no model, so they get their answer at once. Nil: not that plain.
    /// `untold`: a result is there that they haven't heard yet. `held`: so many wait for their word, on hold or kept for later. `tasks` are all but those kept for later.
    public static func quick(_ text: String, tasks: Int, held: Int = 0, untold: Bool = false) -> Quick? {
        guard tasks > 0 || held > 0 || untold, !text.contains("\n") else { return nil }
        let said = SpokenText.words(text.replacing(#/^(Person \d+|Someone): /#, with: "")).joined(separator: " ").replacing(#/^((hey|hi|okay|ok|so|and|oh|no|actually|please|talk ?back|under ?study) )+/#, with: "").replacing(#/( (please|now|right now|so far|talk ?back|under ?study))+$/#, with: "")
        if said.wholeMatch(of: #/(how's|how is|how are) (it|that|this|things|everything|they) (all )?(going|coming along|doing)|(are|is) (you|it|that|they) (all )?(done|ready|finished)( yet| already)?|any (news|progress)( yet)?|what are you doing|what's the status/#) != nil { return .status }
        if held == 1, said.wholeMatch(of: #/go( ahead)?( with (it|that|that one))?|go for it|(do|start|run|begin) (it|that|that one)|start|you can (go|start|begin|do (it|that))( ahead)?/#) != nil { return .go }
        // With several, it has to find out which one.
        if tasks == 1, said.wholeMatch(of: #/(stop|cancel|forget|drop)( (it|that|this|the task|that task|the search|looking|searching))?|never ?mind( that| it)?/#) != nil { return .stop }
        return nil
    }

    /// Does this reply promise something that only a tool can do? The second: something new to look up, rather than a change to what is under way.
    public static func promises(_ reply: String) -> Bool { promise(reply, "look|looking|looked|check|checking|find|finding|search|searching|book|booking|start|update|updating|updated|change|changing|changed|switch|switched|redo|rerun|cancel|cancelled|canceled|stop|stopped|pause|paused") }
    public static func promisesATask(_ reply: String) -> Bool { promise(reply, "look|looking|check|checking|find|finding|search|searching|book|booking|start") && !promise(reply, "cancel|cancelled|canceled|stop|stopped|pause|paused") }
    private static func promise(_ reply: String, _ verbs: String) -> Bool {
        reply.replacingOccurrences(of: "’", with: "'").range(of: #"\b(I'll|I will|let me|I'm going to|I am going to|I've|I have|I'm|I am)( just| now| also| go ahead and| then| quickly)* (\#(verbs))\b(?! forward)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// "Resume the task", put as a change: that is for `resume`, and nothing to tell the task itself.
    public static func onlyControls(_ change: String) -> Bool {
        SpokenText.words(change).joined(separator: " ").wholeMatch(of: #/(please )?(resume|continue|go on|carry on|pause|hold|stop|cancel|put (it|that|this|the task) on hold|take (it|the task) off hold)( (with|it|that|this|the task|the search|working|on|now|for|a moment|again))*/#) != nil
    }

    /// Two things in one sentence, and the second one has to wait for the first: "…, and after that …".
    public static func oneAfterTheOther(_ text: String) -> Bool {
        text.replacingOccurrences(of: "’", with: "'").range(of: #"\b(and then|after (that|this)|afterwards|(when|once|as soon as) (that|this|it|that one)('s| is| has| was)? (been )?(done|over|finished|ready|through|finishes))\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The whole request is for when the others are done: "…when you're done with that".
    public static func waitsForTheOthers(_ text: String) -> Bool {
        let done = "(done|finished|over|ready|through)"
        return plain(text).range(of: #"\b(when|whenever|once|as soon as|after) (you|that|this|it|they|those|both|all( of (them|that|it))?|everything|the (others?|rest))('re|'s| are| is| have| has)?( both| all)?( been)? "# + done + #"\b|^(ok(ay)?,? )?(and )?(after (that|those|them|this)|afterwards|when (that|you)('s|'re) "# + done + #")\b"#, options: .regularExpression) != nil
    }

    /// "When both are finished", "once they're all done": it waits for every one of them, and not only for the last. What it waits for at all is known by then.
    public static func waitsForAll(_ text: String) -> Bool {
        plain(text).range(of: #"\b(when|whenever|once|as soon as|after|until|till) ((they|those|these|both|all|everything|the (others|rest|two|three))\b[^.,;:!?]{0,40}\b(done|finished|over|ready|through)\b|you('re| are|'ve| have)? (done|finished|over|ready|through) with (everything|both|all( of them)?|them)\b|(those|these|them|both|all)\b)"#, options: .regularExpression) != nil
    }
    /// What a task has to wait for that comes `after` so many of those said before it in the same breath. `before`: their numbers, nil for one that waits for an answer itself. `waiting`: so many of
    /// them do, and then so does this one.
    public static func behind(_ after: Int, of before: [Int?]) -> (tasks: [Int], waiting: Int) {
        let its = before.suffix(after); return (its.compactMap(\.self), its.count { $0 == nil })
    }

    /// The later task asks for all of the earlier one and more: "the same with Berlin". Then only its result is worth telling.
    public static func includes(_ later: String, _ earlier: String) -> Bool {
        let small: Set<String> = ["a", "an", "the", "of", "on", "in", "at", "to", "for", "and", "or", "me", "my", "please", "it", "is", "are", "with"]
        let old = Set(SpokenText.words(earlier)).subtracting(small), new = Set(SpokenText.words(later))
        return old.count > 2 && old.isSubset(of: new)
    }
    /// A result with numbers in it whose numbers have been said already, in a reply about the same thing.
    public static func isIn(_ reply: String, _ result: String) -> Bool {
        func numbers(_ s: String) -> Set<String> { Set(s.matches(of: #/\d[\d.,]*/#).map { $0.output.filter { $0 != "," }.trimmingCharacters(in: ["."]) }) }
        let n = numbers(result), long = { (s: String) in Set(SpokenText.words(s).filter { $0.count > 3 && $0.first!.isLetter }) }
        return !n.isEmpty && n.intersection(numbers(reply)).count * 5 >= n.count * 3 && long(result).intersection(long(reply)).count >= 2
    }

    /// Could this be about a task that is under way? Then Apple's model must not answer it by itself: it would happily say it had changed something.
    public static func mayMeanATask(_ text: String) -> Bool {
        let w = SpokenText.words(text)
        return w.count > 25 || w.contains(where: hints.contains)
    }
    /// Whether a task plainly asks to see something and asks nothing besides. In front of them every task leaves its page there, so "It's open." is an answer only to these.
    public static func wantsToSee(_ goal: String) -> Bool {
        let t = plain(goal)
        return t.firstMatch(of: #/^((ok|okay|hey|please|now|then|can you|could you|would you|will you|i want you to|just),? )*(open|go( back)? to|show|play|watch|pull up|bring up|take me to|put on|switch to)\b/#) != nil
            && t.firstMatch(of: #/\?|\b(tell me|how (many|much|long|old|far|do|does|to)|what|which|when|who|whose|why|whether|summari[sz]e|compare|count|check)\b|\band (?!(then )?(open|play|show|watch|go to|pull up|bring up)\b)/#) == nil
    }
    /// The answer says no more than that something, in at most six words, is open or playing. What they are looking at needs no announcement.
    public static func isOnlyOpen(_ answer: String) -> Bool {
        let t = plain(answer)
        return t.isEmpty || t.wholeMatch(of: #/((?:[^\s.,!?;:0-9]|\.(?=\w))+(?: (?:[^\s.,!?;:0-9]|\.(?=\w))+){0,5}?( (is|are)|'s)( now)? (open|opened|up|playing|showing)|(i('ve| have)? )?(opened|showing|playing)(?: (?:[^\s.,!?;:0-9]|\.(?=\w))+){1,6}?)( (now|for you|here|in front( of you)?|on (your|the) screen|in (your |a new |the )?(browser|safari|tab|window|app)))*[.!]*/#) != nil
            && t.firstMatch(of: #/\b(and|so|which|but|not|no|only|instead|except|until|because|though|however|first|was|were|another|different|similar|error|password|asks?|needs?|sign\w*|log(ged|in)?)\b|n't\b/#) == nil
    }
    /// Only "go on". Understudy then goes on with the last task if it ended before it was finished (its `Words.isGoOn`).
    public static func isGoOn(_ goal: String) -> Bool {
        goal.lowercased().wholeMatch(of: #/(ok(ay)?,? |yes,? |please )*(go on|continue|keep (going|working)|carry on|go ahead|finish|do the rest|resume)( (it|that|this|please|with (it|that|this)|from (there|here)|(from )?where you (left off|stopped)))*[.!]*/#) != nil
    }
    /// Why a task wasn't taken: the one whose question they answer was too long ago, or was stopped. Or there are too many already.
    public static func isTooLate(_ error: String) -> Bool { error.contains("no such task to answer") }
    public static func isFull(_ error: String) -> Bool { error.contains("in line already") }
    /// Whether one task is to stay out of sight. `marked`: the model says so, which counts only if they said something like it. If it has forgotten that, their
    /// own plain words count, as long as they can only mean this one task (`alone`).
    public static func outOfSight(_ line: String, marked: Bool, alone: Bool) -> Bool {
        let t = plain(line).replacing(#/(\b(?!can't)\w+n't|\b(dont|do not|never|not|no more|stop|instead of|rather than)) ([^\s.,;:!?]+ ){0,5}in the back ?ground\b|\bnot in the back ?ground\b|\b(unless|except( when| if)?|only (when|if)) [^.;:!?]*\bback ?ground\b/#.wordBoundaryKind(.simple), with: ",")
        if marked { return t.firstMatch(of: #/\bback ?ground\b|\bout of (my |the )?(sight|way)\b|\bbehind the scenes\b|(n't|\b(dont|not|never|without|no need))\b[^.,;:!?]{0,30}\b(open|show|see|watch|look)/#) != nil }
        return alone && t.firstMatch(of: #/(^|[,.;:!?] ?|\b(but|and|please|just|do (it|that|this)|do so) )in the back ?ground\b/#) != nil
    }
    /// Whether they put something off themselves: "later", "when you're done", "add it to the queue". Without such words everything starts at once, whatever the model says.
    /// `marked`: the model says so. If it has forgotten that, only the plainest words count.
    public static func putsOff(_ line: String, marked: Bool) -> Bool {
        // "Not now" is later, "not later" is now.
        let t = plain(line).replacing(#/(\bnot|n't)( [\w']+){0,3} now\b/#, with: " later").replacing(#/(\bnot|n't|\bnever|\bno)( [\w']+){0,2} (later|wait(ing)?|queue)\b|\bwatch later\b/#, with: ",")
        if t.firstMatch(of: #/\b(do|start|run|begin|get to) (it|that|this|that one|this one|them|those|these) later\b|[.!?,] (actually,? |but )?(pause|hold|hold off on) (it|that|this|the \w+) for now\b/#) != nil { return true }
        // A reminder keeps its time itself.
        if t.firstMatch(of: #/^(ok(ay)?,? )?in [^.,;!?]{1,16} (minutes?|hours?),? (?!.*\bremind)/#) != nil { return true }
        return marked && t.firstMatch(of: #/\b(later|after|afterwards?|when|whenever|once|as soon as|until|till|unless|before|then|queue|queued|line|lined|(to|on) (the|my|your) list|last|next|end|wait|hold|yet|eventually|someday|some ?time|some point|tonight|tomorrow|in (a|an|\d+|one|two|three|five|ten|half) [^.;!?]{0,12}(minutes?|hours?|bit|while|moment|days?)|at \w+( o'clock)?|(on )?(mon|tues|wednes|thurs|fri|satur|sun)day|no (rush|hurry)|remind|for now)\b/#) != nil
    }
    /// They wanted to see it, but it came up behind something else of theirs: they get to know that it's there, and don't have it read out.
    public static func isBehind(_ news: News, _ job: Job?) -> Bool {
        guard case .done(_, "done", let goal, _, nil) = news, job?.background != true else { return false }
        let wanted = job?.goal ?? goal
        return wantsToSee(wanted) && plain(wanted).firstMatch(of: #/\b(play|put on|resume|unmute|skip)\b/#) == nil
    }
    /// They go on with one more thing: "…and also look up the weather".
    public static func goesOn(_ line: String) -> Bool { plain(line).firstMatch(of: #/^((oh|okay|ok|yeah|um|uh),? )?(and|also|plus)\b/#) != nil }

    /// The second thing of one sentence is about what the first one brings up: "bring back the tab I just closed and print it", "next tab, and bookmark it". It has to wait for that,
    /// or it would take the page they had in front of them when they spoke. "Open YouTube and close this tab" is about that page.
    public static func isAboutWhatComes(_ second: String, after first: String) -> Bool {
        let first = plain(first), second = plain(second).replacing(#/^((and|then|also|please|now),? )+/#, with: "").replacing(#/(,? (please|too|as well|then))?[.!?]*$/#, with: "")
        guard second.firstMatch(of: #/\b(this|these|current|here)\b/#) == nil else { return false }
        // Paper can't be taken back, so that never goes by the page they had unless they say "this".
        if second.firstMatch(of: #/^print\b/#) != nil { return true }
        let brings = first.firstMatch(of: #/\b(reopen|re-open|restore|undo)\b|\bbring\b.*\bback\b|\b(next|previous|last|other|first|second|third)\b.*\btab\b|^(please )?(go|switch|jump|open|show|take me|bring up|pull up)\b/#) != nil
        return brings && second.firstMatch(of: #/\bit\b|\b(that|them)$|\b(that|the|the (new|next|previous|reopened|restored)) (tab|page|site|website|one)\b|^(bookmark|save|add|put|reload|refresh|mute|share|zoom|make|translate|summarize)\b.*\b(tab|page|reading list|bookmarks|full ?screen)\b|^bookmark\b|^zoom\b/#) != nil
    }
    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Could they want to see the page of a task that is over?
    public static func mayMeanAPage(_ text: String) -> Bool { SpokenText.words(text).contains { ["open", "show", "see", "pull", "bring", "page", "screen", "browser"].contains($0) } }
    private static let hints: Set<String> = ["open", "show", "background", "stop", "cancel", "pause", "wait", "hold", "resume", "continue", "keep", "instead", "actually", "make", "change", "also", "add", "after", "then", "before", "first", "next", "last", "later", "now", "queue", "list", "go", "start", "begin", "going", "done", "ready", "finished", "finish", "far", "yet",
        "still", "progress", "status", "task", "tasks", "one", "other", "both", "forget", "never", "nevermind", "drop", "skip", "again", "not", "don't", "only", "find", "found", "look", "looking", "search", "searching", "check", "checking", "work", "working", "worked", "doing", "rather", "better", "result", "results", "news", "anything", "enough", "use", "try"]
}
