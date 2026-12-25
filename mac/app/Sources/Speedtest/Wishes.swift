import AgentCore
import Foundation

/// Whether a task ends with a page in front of the user, with an answer only, or behind the button. Real models and real public pages, nothing shows.
/// Each line of the file: direct, found or none, the place that has to be in the address (or -), and the task.
@MainActor enum Wishes {
    static func run(_ file: String) async throws {
        let claude = try Claude(purse: Purse(limit: 1)), gate = Gate(5)
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "|", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces) } }.filter { $0.count == 3 }
        var good = 0
        await withTaskGroup(of: Bool.self) { g in
            for l in lines { g.addTask { @MainActor in
                await gate.enter()
                let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, isBehind = desk.add(l[2], from: "You", byUser: true).background == true
                let s = Session(askedByUser: true, opener: { t in
                    guard case .page(let u) = t else { throw Failure("only pages in this test") }
                    return WebSurface(u, askedByUser: true)
                }, ask: { _, _ in false })
                let o = await Agent(claude: claude, session: s, accounts: true, shows: true).run(l[2], limit: 120), page = isBehind ? nil : o.show, opens = s.log.filter { $0.hasPrefix("open ") }.count
                await s.close()
                await gate.leave()
                let isRight = l[0] == "none" ? page == nil && o.claimed == true : page?.absoluteString.contains(l[1]) == true && (l[0] == "direct") == (opens == 0)
                print("\(isRight ? "ok  " : "FAIL") \(l[0].padding(toLength: 6, withPad: " ", startingAt: 0)) " + String(format: "%5.1f s", o.seconds) + " \(o.steps) steps \(opens) pages  \(l[2])\n        \(page.map { "opens \($0)" } ?? "opens nothing")  \(o.problem) | \(o.answer.prefix(230))")
                if !isRight { for x in s.log { print("          " + x) } }
                return isRight
            } }
            for await r in g where r { good += 1 }
        }
        print(String(format: "\n%d of %d right, $%.4f", good, lines.count, await claude.purse.spent))
    }
}
