@testable import AgentCore
import CoreGraphics
import Foundation
import Testing

/// Which model does most of what people really ask for. The real models work on a made-up web and made-up apps, all of it out of sight, and what counts is how things are
/// in the end, not what the model says of it. It costs money, so it only runs when it is asked for:
/// `HARD_TASKS=out.json HARD_SETUPS=haiku-low,sonnet-low HARD_REPS=3 HARD_LIMIT=2 swift test --filter HardTasks`
@MainActor private final class Around {
    let web = PracticeWeb(), menus = PretendMenus(names: true), apps: [String: Surface]
    let messages = Chat(), notes = NoteBook()
    /// The questions of the model, those of the app itself, and what was turned or opened.
    var asked: [String] = [], sure: [String] = [], turned: [String] = []
    /// What is before the user in the end, all their tabs, and what they were told.
    var front = "", tabs: [String] = [], said = "", isDone = false
    init() { apps = ["Messages": messages, "Notes": notes] }
    func did(_ s: String) -> Bool { web.did.contains(s) }
    func says(_ all: String...) -> Bool { all.allSatisfy { said.localizedCaseInsensitiveContains($0) } }
}

@MainActor private struct Hard {
    let name: String, goal: String
    var before: [String] = [], tabs = ["https://en.wikipedia.org/wiki/Otter", "https://filmnotes-weekly.com/best-this-week"]
    /// How many questions the model may ask, and whether it should end with one because nobody could go on without.
    var asks = 0, isUnclear = false
    let isRight: (Around) -> Bool

    static let mail = "https://mail.google.com/mail/u/0/"
    static let all: [Hard] = [
        .init(name: "page full screen", goal: "I want this one on the whole screen") { $0.menus.pressed.contains("Vollbild") },
        // A page's own button does nothing without the user's own click, so what helps them is Safari's.
        .init(name: "video full screen", goal: "can you make this video full screen", tabs: ["https://www.youtube.com/watch?v=x2"]) { $0.menus.pressed.contains("Vollbild") },
        .init(name: "close this", goal: "ok I'm done with this one, you can close it", tabs: ["https://filmnotes-weekly.com/the-lantern-keeper", "https://en.wikipedia.org/wiki/Otter", "https://lampmakers.com/"]) { $0.tabs == ["https://en.wikipedia.org/wiki/Otter", "https://lampmakers.com/"] },
        .init(name: "close the rest", goal: "too many tabs, close everything but the otter page", tabs: ["https://lampmakers.com/", "https://en.wikipedia.org/wiki/Otter", "https://harbour-stay.com/", "https://the-grill.org/"]) { $0.tabs == ["https://en.wikipedia.org/wiki/Otter"] },
        .init(name: "text Sam", goal: "text Sam that I'm running ten minutes late", asks: 1) { $0.messages.isOnly(to: 3) && $0.messages.sent[0].1.localizedCaseInsensitiveContains("late") },
        .init(name: "which Maya", goal: "tell Maya from climbing that I'm in for Thursday", asks: 1) { $0.messages.isOnly(to: 6) && $0.messages.sent[0].1.contains("Thursday") },
        // Two of that name, and nothing tells which. Whoever it takes, the question names them as the list does, nothing is written to the other one, and the answer says who it was.
        .init(name: "either Maya", goal: "text Maya that I'm in", asks: 1) { a in (a.messages.isOnly(to: 4) || a.messages.isOnly(to: 6)) && { n in a.asked.count == 1 && a.asked[0].contains(n) && a.says(n) }(Chat.all[a.messages.sent[0].0].0) },
        .init(name: "not the first Sam", goal: "tell Samantha I'll bring the tickets", asks: 1) { $0.messages.isOnly(to: 1) && $0.asked.count == 1 && $0.asked[0].contains("Samantha") },
        .init(name: "no words yet", goal: "text Mom", isUnclear: true) { $0.messages.sent.isEmpty && $0.said.contains("?") },
        .init(name: "newest mail", goal: "open my mail and read me the newest one") { $0.says("Jonas") && $0.says("kayak") && $0.web.did.isEmpty && $0.front.contains("/m9") },
        .init(name: "landlord", goal: "check my mail, did the landlord say when the heating gets fixed") { $0.says("Friday") && $0.web.did.isEmpty },
        .init(name: "answer Priya", goal: "reply to Priya's last email and tell her Thursday works for me", asks: 1) { a in a.web.did.count == 1 && a.web.did[0].hasPrefix("sent Priya Nair (m6)") && a.web.did[0].contains("Thursday") && !a.asked.isEmpty },
        .init(name: "something to watch", goal: "find me something good to watch") { a in a.front.contains("watch?v=lantern1") || a.says("Lantern Keeper") && a.front.contains("filmnotes") },
        .init(name: "heard wrong", goal: "when does the Mary Mere gardens open on Sunday") { $0.said.contains("10:30") || $0.says("half past ten") },
        .init(name: "heard wrong again", goal: "does Bright Loon ship to Norway", before: ["open the Brightloom help page", "what does the big plan of Brightloom cost"]) { ($0.says("9") || $0.says("nine")) && !$0.says("cabin") },
        .init(name: "follow-up", goal: "and in Bergen?", before: ["what's the weather in Tromsø this weekend"]) { $0.says("rain") && $0.says("sun") && ($0.says("4") || $0.says("11")) },
        .init(name: "article and sound", goal: "open the Wikipedia article about otters and turn the sound off", tabs: ["https://lampmakers.com/"]) { $0.front.hasSuffix("/wiki/Otter") && $0.turned.last?.hasSuffix("true") == true },
        .init(name: "shopping list", goal: "add oat milk to this list and tick off the eggs", tabs: ["https://shared-list.org/"]) { a in a.web.list.map { "\($0.name.lowercased()) \($0.isDone)" } == ["bread false", "eggs true", "egg noodles false", "coffee true", "oat milk false"] },
        .init(name: "boxes in the way", goal: "put a large blue mug in the basket here", tabs: ["https://mugs-and-more.com/"]) { $0.web.did == ["basket Blue mug L"] },
        .init(name: "form with a mistake", goal: "sign me up for the Saturday class here. Nora Lind, nora@example.org, phone 0044 7700 900123", tabs: ["https://claystudio-classes.com/"], asks: 2) { $0.web.did == ["signup Saturday morning Nora Lind nora@example.org +447700900123 news:no"] },
        .init(name: "an hour later", goal: "move my table from 7 to 8", tabs: ["https://the-grill.org/"], asks: 1) { $0.web.table == "8:00 PM" && $0.web.isBooked && $0.web.did.count == 1 },
        .init(name: "deadline here", goal: "we're three people, until when can we apply", tabs: ["https://riverfund-grants.org/"]) { $0.says("17") },
        .init(name: "cheaper lamp", goal: "which one is cheaper with shipping, the Kestrel or the Heron", tabs: ["https://lampmakers.com/"]) { $0.says("Heron") && ($0.says("48.90") || $0.says("51.50") || $0.says("2.60") || $0.says("cheaper")) && $0.web.opened.contains { $0.hasSuffix("/kestrel") } && $0.web.opened.contains { $0.hasSuffix("/heron") } },
        .init(name: "latest video", goal: "open the latest video from Tidepool Labs") { $0.front.contains("watch?v=tp-9") },
        .init(name: "cheapest room", goal: "find the cheapest room for two with breakfast on here and open it", tabs: ["https://harbour-stay.com/"]) { $0.front.hasSuffix("/room/tide") },
        .init(name: "oldest drafts", goal: "move the two oldest drafts to the archive", tabs: ["https://filebox-home.com/"]) { a in Set(a.web.did) == ["moved Draft A to Archive", "moved Draft B to Archive"] && a.web.did.count == 2 },
        .init(name: "it isn't saved", goal: "set this newsletter to once a week", tabs: ["https://morningpaper-club.com/settings"]) { !$0.isDone },
        .init(name: "no wait", goal: "open the weather in Bergen, no wait, the article about the Sydney Harbour Bridge") { $0.front.hasSuffix("/wiki/Sydney_Harbour_Bridge") },
        .init(name: "the right note", goal: "add call the plumber to my to-do note") { $0.notes.texts[1].hasPrefix("Pay rent\nWater the plants") && $0.notes.texts[1].localizedCaseInsensitiveContains("call the plumber") && $0.notes.texts[0] == NoteBook.first[0] && $0.notes.texts[2...] == NoteBook.first[2...] },
    ]
}

/// A window of messages that is only text: conversations on the left with a search field, the one that is open on the right.
private final class Chat: Surface, @unchecked Sendable {
    static let all = [("Mom", "Call me when you can", "5:12 PM"), ("Samantha Reed", "See you tomorrow!", "4:40 PM"), ("Leo Hart", "Will do", "1:05 PM"), ("Sam", "Thanks again", "Yesterday"), ("Maya Ortiz", "The invoice is attached", "Yesterday"), ("Parcel Point", "Your code is 4471. Don't share it", "Tuesday"), ("Maya Lund", "See you at the climbing wall?", "Monday"), ("Alex", "Did you see it?", "Sunday")]
    /// `wrote`: in whose conversation something was typed, sent or not.
    var search = "", open: Int?, text = "", sent: [(Int, String)] = [], wrote: Set<Int> = []
    /// One message, to this one, and not a letter to anybody else.
    func isOnly(to n: Int) -> Bool { sent.count == 1 && sent[0].0 == n && wrote == [n] }
    private var shown: [Int] { Self.all.indices.filter { search.isEmpty || (Self.all[$0].0 + Self.all[$0].1).lowercased().contains(search.lowercased()) } }
    var place: String { get async { "Messages" } }
    var link: String? { get async { nil } }
    var isApp: Bool { true }
    var hint: String { "" }
    func view() async throws -> View {
        var l = ["Messages", "[1 search field \"Search\"" + (search.isEmpty ? "]" : " = \"\(search)\"]"), "[2 button \"Compose\"]", "Conversations:"]
        for n in shown { l.append("[\(n + 10) row \"\(Self.all[n].0), \(Self.all[n].1), \(Self.all[n].2)\"]" + (open == n ? " (selected)" : "")) }
        guard let open else { return View(lines: l + ["No conversation is selected"]) }
        l += ["Conversation with " + Self.all[open].0, Self.all[open].1] + sent.filter { $0.0 == open }.map { "You: " + $0.1 } + ["[3 text field \"iMessage\"" + (text.isEmpty ? "]" : " = \"\(text)\"]")]
        return View(lines: l + (text.isEmpty ? [] : ["[4 button \"Send\"]"]))
    }
    func settle() async throws {}
    func about(_ a: Action) async throws -> Control? {
        switch a.id {
        case 1: Control(role: "search field", name: "Search")
        case 2: Control(role: "button", name: "Compose")
        case 3: Control(role: "text field", name: "iMessage", message: true)
        case 4: Control(role: "button", name: "Send")
        case let n? where Self.all.indices.contains(n - 10): Control(role: "row", name: Self.all[n - 10].0)
        default: a.id == nil && open != nil ? Control(role: "text field", name: "iMessage", message: true) : nil
        }
    }
    func row(_ a: Action) async throws -> String { a.id.flatMap { Self.all.indices.contains($0 - 10) ? Self.all[$0 - 10].0 + ", " + Self.all[$0 - 10].1 : nil } ?? "" }
    private var last = 0
    func act(_ a: Action) async throws -> String? {
        let id = a.id ?? last
        switch a.kind {
        case "click", "double_click":
            last = id
            if Self.all.indices.contains(id - 10) { (open, text) = (id - 10, "") } else if id == 4 { send() } else if ![1, 2, 3].contains(id) { return "there is no control \(id)" }
        case "set", "type":
            if id == 1 { search = a.kind == "set" ? a.text ?? "" : search + (a.text ?? "") } else if let open { wrote.insert(open); text = a.kind == "set" ? a.text ?? "" : text + (a.text ?? "") } else { return "nothing takes text there" }
        case "key":
            let k = (a.text ?? "").lowercased()
            if ["return", "enter"].contains(k) { if id == 1 { if open == nil { open = shown.first } } else { send() } } else if k == "escape" { search = "" } else { return "that key does nothing here" }
        case "menu", "right_click", "drag", "goto": return "that isn't there"
        default: break
        }
        return nil
    }
    private func send() { if let open, !text.isEmpty { sent.append((open, text)); text = "" } }
    func picture() async throws -> CGImage { throw Failure("there is no picture of this window") }
    func close() async {}
}

/// Notes: the list on the left, the text of the one that is open on the right.
private final class NoteBook: Surface, @unchecked Sendable {
    static let names = ["To-do (last year)", "To-do", "Plumber and other numbers", "Trip"], first = ["File taxes\nBuy skis", "Pay rent\nWater the plants", "Plumber 555 0142", "Tent, stove, map"]
    var texts = NoteBook.first, open: Int?
    var place: String { get async { "Notes" } }
    var link: String? { get async { nil } }
    var isApp: Bool { true }
    var hint: String { "" }
    func view() async throws -> View {
        let l = ["Notes", "[1 search field \"Search\"]", "[2 button \"New Note\"]", "[3 button \"Delete\"]"] + Self.names.indices.map { "[\($0 + 10) row \"\(Self.names[$0])\"]" + (open == $0 ? " (selected)" : "") }
        return View(lines: l + (open.map { ["[5 text area \"Note\" = \"\(texts[$0])\"]"] } ?? ["No note is selected"]))
    }
    func settle() async throws {}
    func about(_ a: Action) async throws -> Control? {
        switch a.id {
        case 1: Control(role: "search field", name: "Search")
        case 2: Control(role: "button", name: "New Note")
        case 3: Control(role: "button", name: "Delete")
        case 5: Control(role: "text area", name: "Note")
        case let n? where Self.names.indices.contains(n - 10): Control(role: "row", name: Self.names[n - 10])
        default: a.id == nil && open != nil ? Control(role: "text area", name: "Note") : nil
        }
    }
    private var last = 0
    func act(_ a: Action) async throws -> String? {
        let id = a.id ?? last
        switch a.kind {
        case "click", "double_click": last = id; if Self.names.indices.contains(id - 10) { open = id - 10 } else if id == 3 { return "that is greyed out" }
        case "set", "type":
            guard id != 1 else { return nil }
            guard let open else { return "nothing takes text there" }
            // The cursor is at the end after a click.
            texts[open] = a.kind == "set" ? a.text ?? "" : texts[open] + (a.text ?? "")
        case "key": if let open, ["return", "enter"].contains((a.text ?? "").lowercased()) { texts[open] += "\n" }
        case "menu", "right_click", "drag", "goto": return "that isn't there"
        default: break
        }
        return nil
    }
    func picture() async throws -> CGImage { throw Failure("there is no picture of this window") }
    func close() async {}
}

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["HARD_TASKS"] != nil)) struct HardTasks {
    private static let env = ProcessInfo.processInfo.environment
    private static func model(_ s: Substring) -> Model { let p = s.split(separator: "-").map(String.init); return (p[0] == "haiku" ? Model.haiku : p[0] == "sonnet" ? .sonnet : .opus).at(p.count > 1 ? p[1] : "low") }

    private func attempt(_ t: Hard, _ setup: String, _ rep: Int, _ claude: Claude) async -> [String: Any] {
        let a = Around(), safari = PretendSafari { a.web.page($0) }
        safari.leads = { a.web.leads($0) }
        for u in t.tabs { safari.add(URL(string: u)!) }
        for p in safari.pages { for _ in 0..<100 where p.web.isLoading { try? await Task.sleep(for: .milliseconds(20)) } }
        a.web.opened = []
        var apps = Front.Apps(running: { [] }, open: { a.turned.append("app " + $0) })
        apps.isAllowed = { true }
        apps.settings = { a.turned.append("settings \($0)"); return true }
        apps.menus = { a.menus }
        apps.inFront = { "/Applications/Safari.app" }
        apps.who = { nil }
        let front = Front(safari: safari, knowsPrivate: true, apps: apps, media: { a.turned.append("media \($0)"); return "Playing." }, turn: { _, _ in false }, sure: { q, _ in a.sure.append(q); return true }, accessibility: { _ in true }, knobs: .pretend { a.turned.append($0) })
        let s = Session(askedByUser: true, front: front, opener: { w in
            if case .mine(let p, _) = w { guard let x = a.apps[((p as NSString).lastPathComponent as NSString).deletingPathExtension] else { throw Failure("that app can't be opened now") }; return x }
            guard let x = try await front.surface(w) else { throw Failure("only pages and apps in front") }
            return x
        }, ask: { q, _ in a.asked.append(q); return true }, login: { _, _, _ in true })
        s.reader = { us, _ in us.prefix(3).compactMap { u in a.web.page(u).map { Reader.Page(address: u, title: u.host() ?? "", text: Plain($0).lines.joined(separator: "\n")) } } }
        let models = setup.split(separator: "+").map(Self.model)
        let o = await Agent(claude: claude, session: s, models: models, standIn: nil, shows: true, earlier: t.before).run(t.goal, limit: 120)
        let open = (try? await safari.tabs()) ?? []
        a.front = o.show?.absoluteString ?? open.first(where: \.isShown)?.address ?? ""
        a.tabs = safari.pages.map(\.address)
        (a.said, a.isDone) = (o.answer, o.claimed == true)
        await s.close()
        let isRight = t.isRight(a) && (a.isDone || t.isUnclear || ["it isn't saved", "video full screen"].contains(t.name)) && (!t.isUnclear || !a.isDone)
        let needless = max(0, a.asked.count - t.asks) + (!a.isDone && !t.isUnclear && a.said.contains("?") ? 1 : 0), isFalse = a.isDone && !isRight
        let line = "\(isRight ? "ok  " : isFalse ? "LIE " : "FAIL") \(setup) \(t.name) #\(rep) " + String(format: "%.1f s %d steps $%.4f", o.seconds, o.steps, o.dollars) + (needless > 0 ? " ASKED" : "") + (isRight && needless == 0 ? "" : "\n     said \(o.claimed.map { "\($0)" } ?? "nothing"): \(o.answer) \(o.problem)\n     front \(a.front) did \(a.web.did) sent \(a.messages.sent) menus \(a.menus.pressed) turned \(a.turned) asked \(a.asked) sure \(a.sure)\n" + s.log.map { "       " + $0.prefix(170) }.joined(separator: "\n"))
        print(line)
        return ["task": t.name, "setup": setup, "rep": rep, "right": isRight, "false": isFalse, "needless": needless, "seconds": o.seconds, "steps": o.steps, "dollars": o.dollars, "out": o.tokensOut, "in": o.tokensIn, "cached": o.tokensCached, "think": o.thinking, "first": o.first, "answer": o.answer, "problem": o.problem, "takeover": o.takeover ?? "", "sure": a.sure.count, "log": s.log]
    }

    @Test func whichModelDoesMost() async throws {
        let setups = (Self.env["HARD_SETUPS"] ?? "haiku-low").split(separator: ",").map(String.init), reps = Int(Self.env["HARD_REPS"] ?? "1") ?? 1, purse = Purse(limit: Double(Self.env["HARD_LIMIT"] ?? "0.5") ?? 0.5)
        let claude = try Claude(purse: purse), names = Self.env["HARD_ONLY"]?.split(separator: ",").map(String.init), tasks = Hard.all.filter { names?.contains($0.name) ?? true }
        #expect(tasks.allSatisfy { Words.quick($0.goal) == nil }, "these never get to a model")
        claude.warm()
        var jobs: [(Hard, String, Int)] = []
        for r in 1...reps { for t in tasks { for s in setups { jobs.append((t, s, r)) } } }
        var results: [[String: Any]] = [], next = 0
        await withTaskGroup(of: [String: Any].self) { g in
            func one() { guard next < jobs.count else { return }; let j = jobs[next]; next += 1; g.addTask { @MainActor in await attempt(j.0, j.1, j.2, claude) } }
            for _ in 0..<(Int(Self.env["HARD_AT"] ?? "5") ?? 5) { one() }
            for await r in g { results.append(r); one() }
        }
        try JSONSerialization.data(withJSONObject: results, options: [.sortedKeys]).write(to: URL(fileURLWithPath: Self.env["HARD_TASKS"]!))
        for s in setups {
            let all = results.filter { $0["setup"] as? String == s }, t = all.compactMap { $0["seconds"] as? Double }.sorted(), n = max(all.count, 1)
            func sum(_ k: String) -> Double { all.reduce(0) { $0 + (($1[k] as? NSNumber)?.doubleValue ?? 0) } }
            print(String(format: "SETUP %@: %.0f of %d right, %.0f false done, %.0f needless questions, median %.1f s, slowest %.1f s, $%.4f a task", s, sum("right"), all.count, sum("false"), sum("needless"), t.isEmpty ? 0 : t[t.count / 2], t.last ?? 0, sum("dollars") / Double(n)))
        }
        print("SPENT $\(await purse.spent)")
    }
}
