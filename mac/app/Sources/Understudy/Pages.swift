import AgentCore
import AppKit
import ServiceManagement

/// What each section of the window shows right now.
extension Engine {
    func home(_ asks: [Card]) -> Page {
        let lines = desk.lines, later = Set(desk.waiting.map(\.id))
        let others = commands.busy.filter { b in !desk.jobs.contains { !$0.byUser && $0.owner == b.session && !$0.state.over } }
            .map { Page.Row(id: "agent \($0.session)", mark: .working, title: "\($0.who) is using a hidden window", acts: [.init(title: "Stop", tag: .card(.stopAgent($0.session)))]) }
        let old = desk.jobs.filter { $0.state.over && !$0.isUnnamed }.suffix(40).reversed(), midnight = Calendar.current.startOfDay(for: Date())
        let isToday: (Job) -> Bool = { ($0.ended ?? $0.created) >= midnight }
        let n = asks.count
        return Page(title: n == 0 ? lines.isEmpty && others.isEmpty ? "Nothing is going on" : "Nothing needs you" : n == 1 ? "One thing needs you" : "\(n) things need you", act: lines.count + others.count > 1 ? .init(title: "Stop all", tag: .card(.stopAll)) : nil, asks: asks, parts: [
            .init(title: "Now", rows: lines.filter { !later.contains($0.id) }.map(Self.line) + others),
            .init(title: "In line", rows: lines.filter { later.contains($0.id) }.map(Self.line)),
            .init(title: "Earlier today", rows: old.filter(isToday).map(Self.over)),
            .init(title: "Before", rows: old.filter { !isToday($0) }.map(Self.over)),
        ], none: "Say or type what you need. What you ask for, and what agents do for you, shows here.")
    }
    static func line(_ l: TaskLine) -> Page.Row {
        let mark: Page.Mark = switch l.state { case .working: .working; case .asking: .asking; case .paused: .paused; default: .waiting }
        var acts: [Page.Act] = []
        if l.byUser, l.state == .waiting, l.isInLine { acts.append(.init(title: "Do it now", tag: .first(l.id))) } else if l.canGoUp, !l.byUser { acts.append(.init(title: "Do next", tag: .first(l.id))) }
        if l.state != .asking { acts.append(l.state == .paused ? .init(title: "Go on", tag: .goOn(l.id)) : .init(title: "Pause", tag: .pause(l.id))) }
        return .init(id: "task \(l.id)", mark: mark, title: l.title, text: l.status.first.map { $0.uppercased() + l.status.dropFirst() } ?? "", acts: acts + [.init(title: "Stop", tag: .card(.stop(l.id)))])
    }
    /// A task that is over. An agent's words are never without its name.
    static func over(_ j: Job) -> Page.Row {
        let answer = j.answer.trimmingCharacters(in: .whitespacesAndNewlines), first = answer.split(separator: "\n").first.map(String.init) ?? "", who = j.byUser ? "" : "\(j.from): "
        let text = who + (j.state == .stopped ? j.cut == true ? first : "Stopped." : j.state == .failed ? first.isEmpty ? "Didn’t work." : first.hasPrefix("It didn") ? first : "Didn’t work. \(first)" : first.isEmpty ? "Done." : first)
        var acts: [Page.Act] = [.init(title: "Copy", tag: .card(.copy(j.id)))]
        if j.byUser { acts.append(.init(title: "Do it again", tag: .again(j.id))) }
        let page = j.page.flatMap(Session.shown) != nil
        return .init(id: "task \(j.id)", mark: j.state == .done ? .good : .bad, title: j.title.split(separator: "\n").first.map(String.init) ?? j.title, text: text,
                     acts: j.cut == true ? [.init(title: "Go on", tag: .card(.further(j.id)))] : page ? [.init(title: j.opened == true ? "Open again" : "Open page", tag: .card(.page(j.id)))] : [], whole: answer.isEmpty ? "" : who + answer, moreActs: answer.isEmpty ? [] : acts)
    }

    func access() -> Page {
        let s = settings, until = desk.openUntil.flatMap { $0 > Date() ? $0 : nil }
        var mac: [Page.Row] = [Engine.voiceApp == nil
            ? .init(id: "microphone", title: "Microphone", text: "The part that listens isn’t installed. Run mac/setup.sh again, without --no-voice.")
            : .init(id: "microphone", title: "Microphone", text: "On only while you talk. You start it, nobody else can.", choice: [.init(title: "Allow", tag: .microphone(true)), .init(title: "Off", tag: .microphone(false))], chosen: s.voice ? 0 : 1)]
        if s.voice, Engine.voiceApp != nil, Access.microphone == .off { mac.append(.init(id: "deaf", title: "macOS doesn’t allow the microphone", text: "Switch \(Home.name) on in macOS’s Settings, under Microphone. Until then you can type.", acts: [.init(title: "Open Settings", tag: .microphoneSettings)])) }
        let title = "Your screen and cursor"
        if let t = desk.turn { mac.append(.init(id: "screen", title: title, text: "\(t.who) is using them now. Moving the mouse takes them back at once.", acts: [.init(title: "Take back", tag: .card(.takeBack))])) }
        else {
            let times: [Page.Act] = [.init(title: "Ask each time", tag: .screen(0))] + [("15 minutes", 15.0), ("1 hour", 60), ("8 hours", 480)].map { .init(title: "Allow for \($0.0)", tag: .screen($0.1)) }
            mac.append(.init(id: "screen", title: title, text: until == nil ? "Moving the mouse takes them back at once." : "Agents may use them without asking. Risky steps still ask.",
                             list: s.agentsMayUse ? (until.map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Ask each time", times, until == nil ? 0 : nil) : nil))
        }
        // It belongs right beside "Ask each time".
        if s.agentsMayUse { mac.append(.init(id: "away", title: "When you’re away for 5 minutes", text: "Agents may use them until you’re back, unless a video plays or it’s locked.", choice: [.init(title: "Allow", tag: .away(true)), .init(title: "Wait for me", tag: .away(false))], chosen: s.whileAway ? 0 : 1)) }
        if !Access.isAllowed { mac.append(.init(id: "accessibility", title: Access.pageName, text: "macOS doesn’t allow it yet. \(Home.name) needs it to press play and pause for you, and for its steps in apps on your screen.", acts: [.init(title: "Open Settings", tag: .card(.settings))])) }
        mac.append(FileManager.default.fileExists(atPath: s.backstage)
            ? .init(id: "apps", title: "Mac apps, hidden", text: "Each in a copy of its own. An app that is signed in as you is asked for first.", choice: [.init(title: "Allow", tag: .apps(true)), .init(title: "Off", tag: .apps(false))], chosen: s.apps ? 0 : 1)
            : .init(id: "apps", title: "Mac apps, hidden", text: "Off. It needs Backstage, a separate app that isn’t on this Mac. Web pages work out of sight without it."))
        for a in commands.apps { mac.append(.init(id: "app \(a.session) \(a.app)", mark: .working, title: a.app, text: "Open for \(a.who), \(a.isOnScreen ? "on your screen" : "hidden"). All windows of \(a.who) close with it.", acts: [.init(title: "Close without saving", tag: .closeApp(a.session))])) }
        var sites: [Page.Row] = []
        if s.logins {
            sites = signIns.accounts.sites.map { site in
                let state = signIns.accounts.state(site), may = signIns.accounts.logins.allows(site), isKnown = signIns.accounts.logins.isRead
                let text = state == .none ? "Not signed in." : state == .ended ? "You have to sign in again." : may ? "Signed in. Tasks may use it; risky steps ask." : isKnown ? "Signed in. Asks before the next use." : "Signed in. Whether tasks may use it can’t be read right now."
                return .init(id: "site \(site)", title: site, text: text, acts: [.init(title: state == .ready ? "Sign in again" : "Sign in", tag: .signIn(site))] + [.init(title: state == .ready ? "Sign out" : "Forget", tag: .signOut(site))])
            }
        }
        sites += logins.sites.keys.sorted().filter { !s.logins || $0.hasSuffix(Logins.app) }.map { .init(id: "allowed \($0)", title: $0.replacingOccurrences(of: Logins.app, with: ""), text: $0.hasSuffix(Logins.app) ? "An app that is signed in as you. Agents may use a copy of it." : "Agents may use your login there.", acts: [.init(title: "Take back", tag: .ask($0))]) }
        let mine: [Page.Row] = settings.front ? [.init(id: "mine", title: "What you ask for", text: "Begins at once, in front of you, wherever you send it. Sending, paying, deleting and installing still ask.")] : []
        let agents: [Page.Row] = [
            .init(id: "agents", title: "Agents on this Mac", text: "They do their work themselves, and ask before risky steps.", choice: [.init(title: "Allow", tag: .agents(true)), .init(title: "Off", tag: .agents(false))], chosen: s.agentsMayUse ? 0 : 1),
            .init(id: "connect", title: "Connect another agent", text: "Copies a command to run once in the Terminal.", list: ("Copy command", ["Claude Code", "Codex"].map { .init(title: "For \($0)", tag: .connect($0)) }, nil)),
        ]
        return Page(title: "What it may use", act: .init(title: "Take everything back", tag: .everything), parts: [.init(title: "Your Mac", rows: mac), .init(title: "Signed in for you", rows: sites), .init(title: "Your own tasks", rows: mine), .init(title: "Agents", rows: agents)])
    }

    func options(shortcutWorks: Bool, spent: Double) -> Page {
        let keys = Hotkey.choices, atLogin = SMAppService.mainApp.status == .enabled
        // Without a key that is the first thing to do.
        let costs = Page.Part(title: "What it costs", rows: costs(spent: spent)), isThere = ApiKey.isThere
        return Page(title: "Settings", parts: (isThere ? [] : [costs]) + [
            .init(title: "How you call it", rows: [
                .init(id: "key", title: "Shortcut", text: shortcutWorks ? "Opens it and listens. Press it again to end." : "Another app has this shortcut. Choose another one.", list: (Hotkey.shown(settings.shortcut), keys.map { .init(title: Hotkey.shown($0), tag: .shortcut($0)) }, keys.firstIndex(of: settings.shortcut))),
            ]),
            .init(title: "What it keeps", rows: Engine.voiceApp == nil ? [] : {
                let listens = [15, 30, 60, 120], stored = Self.voiceSettings?.integer(forKey: "listensFor") ?? 0, listen = listens.contains(stored) ? stored : 30
                func duration(_ n: Int) -> String { n < 60 ? "\(n) seconds" : n == 60 ? "1 minute" : "\(n / 60) minutes" }
                return [
                    .init(id: "listensFor", title: "Keeps listening after a task", text: "Waits this long after the last word before ending. Longer when a question is open.", list: (duration(listen), listens.map { .init(title: duration($0), tag: .listensFor($0)) }, listens.firstIndex(of: listen))),
                    .init(id: "keep", title: "Write down conversations", text: "On this Mac only. Sound is never kept.", choice: [.init(title: "On", tag: .keep(true)), .init(title: "Off", tag: .keep(false))], chosen: Self.voiceSettings?.object(forKey: "saveTranscripts") as? Bool ?? true ? 0 : 1),
                    .init(id: "claude", title: "Use Claude when you talk", text: "For harder questions and for tasks. Off: only this Mac answers, and it does no tasks you say.", choice: [.init(title: "On", tag: .claude(true)), .init(title: "Off", tag: .claude(false))], chosen: Self.voiceSettings?.object(forKey: "askHaiku") as? Bool ?? true ? 0 : 1),
                ]
            }()),
            .init(title: "This Mac", rows: [
                .init(id: "login", title: "Open when you log in", text: "It waits out of sight and uses next to no power.", choice: [.init(title: "On", tag: .atLogin(true)), .init(title: "Off", tag: .atLogin(false))], chosen: atLogin ? 0 : 1),
            ]),
        ] + (isThere ? [costs] : []))
    }

    /// Which sites are allowed is sealed, and the key is in the Keychain. Read once when Access opens, and not at every change there.
    func readLogins() { if settings.logins, !signIns.accounts.sites.isEmpty { try? signIns.accounts.logins.read() } }

    /// Everything stops, and all that was allowed is asked for again. The user stays signed in.
    func takeEverythingBack() {
        stopAll()
        takeBack()
        SignIns.tell("The sites you allowed") { try signIns.accounts.logins.forgetAll() }
        SignIns.tell("The logins you allowed") { try logins.forgetAll() }
        desk.changed()
    }
}

/// The conversations that the voice has written down: one text file each, on this Mac only.
@MainActor
final class Conversations {
    private let folder: URL
    private static let about: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
    private var known: [String: (changed: Date, row: Page.Row?)] = [:]
    init(_ f: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Talk Back/Transcripts")) { folder = f }

    func page() -> Page {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(Self.about))) ?? []).filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(200)
        var now: [String: (changed: Date, row: Page.Row?)] = [:]
        for u in all {
            let name = u.lastPathComponent, v = try? u.resourceValues(forKeys: Self.about), changed = v?.contentModificationDate ?? .distantPast
            // Not a pipe or a link, on which reading could wait for ever.
            guard v?.isRegularFile == true, v?.fileSize ?? .max < 1_000_000 else { continue }
            if let k = known[name], k.changed == changed { now[name] = k } else { now[name] = (changed, (try? String(contentsOf: u, encoding: .utf8)).flatMap { Self.row($0, name) }) }
        }
        known = now
        let rows = all.compactMap { now[$0.lastPathComponent]?.row }
        return Page(title: "Conversations", parts: [.init(title: "Kept on this Mac only", rows: rows)], none: "What you talk about is written down here, on this Mac only.")
    }
    func delete(_ name: String) {
        guard name == URL(fileURLWithPath: name).lastPathComponent, name.hasSuffix(".txt") else { return }
        let u = folder.appending(path: name)
        // Its sound lies beside it, if the user had switched that on in the app that the voice was before.
        let sound = u.deletingPathExtension().appendingPathExtension("wav")
        NSWorkspace.shared.recycle([u] + (FileManager.default.fileExists(atPath: sound.path) ? [sound] : [])) { _, e in if let e { NSLog("the conversation wasn't deleted: \(e)") } }
    }

    /// Nil for a call in which nobody said anything.
    static func row(_ text: String, _ name: String) -> Page.Row? {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm.ss'.txt'"
        // "10:00:00  Person 1: words"
        let said: [(who: String, words: String)] = text.split(separator: "\n").compactMap { l in
            guard let m = l.firstMatch(of: #/^\d\d:\d\d:\d\d  ([^:()]+(?: \([^)]*\))?): (.+)$/#) else { return nil }
            return (String(m.1), String(m.2))
        }
        func isOurs(_ w: String) -> Bool { w.hasPrefix(Home.name) || w.hasPrefix("Talk Back") }
        let people = Set(said.map(\.who).filter { !isOurs($0) })
        guard let first = said.first(where: { !isOurs($0.who) }) else { return nil }
        let whole = said.map { "\(isOurs($0.who) ? Home.name : people.count == 1 ? "You" : $0.who): \($0.words)" }.joined(separator: "\n")
        let when = day.date(from: name).map { $0.formatted(Calendar.current.isDateInToday($0) ? .dateTime.hour().minute() : .dateTime.weekday(.wide).month().day().hour().minute()) } ?? ""
        return .init(id: "talk \(name)", title: first.words, text: when + (people.count > 1 ? ", \(people.count) people" : ""), whole: whole, moreActs: [.init(title: "Delete", tag: .delete(name))])
    }
}
