import AgentCore
import Foundation

/// The user's own tasks as they run in front of them, with the real model and real public pages, in a stand-in for their Safari. Nothing shows.
/// Each line of the file: a word that has to be in the answer or the log (or -), the task, and what they asked for before, if anything.
@MainActor enum InFront {
    /// A public page as the model gets to see it, without asking a model anything. `js`: something to look up in it as well.
    static func show(_ address: String, js: String?) async throws {
        let safari = PretendSafari(), front = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
        let s = Session(askedByUser: true, front: front, opener: { t in guard let w = try await front.surface(t) else { throw Failure("only pages") }; return w }, ask: { _, _ in false }, login: { _, _, _ in true })
        print(try await s.open(address).text)
        try await Task.sleep(for: .seconds(4))
        print("---- 4 s later\n" + (try await s.look()).text)
        if let js, let w = safari.pages.last { print("----\n\(try await w.web.evaluateJavaScript(js) as Any)") }
        await s.close()
    }
    static func run(_ file: String) async throws {
        let claude = try Claude(purse: Purse(limit: 1)), gate = Gate(4)
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { $0.count > 1 }
        var good = 0
        await withTaskGroup(of: Bool.self) { g in
            for l in lines { g.addTask { @MainActor in
                await gate.enter()
                let safari = PretendSafari()
                // What they have open already.
                for a in ["https://en.wikipedia.org/wiki/Otter", "https://books.toscrape.com/", "https://www.youtube.com/"] { safari.add(URL(string: a)!) }
                try? await Task.sleep(for: .seconds(3))
                var turns: [String] = [], asked: [String] = [], opened: [String] = []
                let front = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { opened.append($0) }), media: { opened.append("media \($0)"); return $0 == .pause ? "Paused." : "Playing." }, turn: { s, _ in turns.append(s); return false }, sure: { q, _ in asked.append(q); return true })
                let s = Session(askedByUser: true, front: front, opener: { t in
                    guard let w = try await front.surface(t) else { throw Failure("apps can't be used in this test") }
                    return w
                }, ask: { q, _ in asked.append(q); return false }, login: { s, _, _ in asked.append("login \(s)"); return true })
                let start = Date(), text: String, steps: Int, page: String
                if let q = Words.quick(l[1]) {
                    let r = try? await front.quick(q, goal: l[1]) {}
                    (text, steps, page) = (r?.text ?? "failed", 0, "")
                } else {
                    let o = await Agent(claude: claude, session: s, shows: true, earlier: Array(l.dropFirst(2))).run(l[1], limit: 120)
                    let isShown = await s.isShown()
                    (text, steps, page) = ("\(o.claimed == true ? "" : "NOT DONE ")\(o.problem) \(o.answer)", o.steps, "\(o.show?.absoluteString ?? s.seenLink ?? "-")\(isShown ? " (in front)" : "")")
                }
                await s.close()
                await gate.leave()
                let all = text + s.log.joined() + turns.joined() + asked.joined() + opened.joined() + page, isRight = l[0] == "-" || l[0].split(separator: "&").allSatisfy { all.localizedCaseInsensitiveContains($0.trimmingCharacters(in: .whitespaces)) }
                print("\(isRight ? "ok  " : "LOOK") " + String(format: "%5.1f s", -start.timeIntervalSinceNow) + " \(steps) steps  \(l[1])\n        \(text.prefix(260))\n        page \(page)  tabs \(safari.pages.count)  asked \(asked)  turns \(turns)  opened \(opened)")
                for x in s.log { print("          " + x.prefix(150)) }
                return isRight
            } }
            for await r in g where r { good += 1 }
        }
        print(String(format: "\n%d of %d right, $%.4f", good, lines.count, await claude.purse.spent))
    }
}
