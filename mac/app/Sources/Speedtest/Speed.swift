import AgentCore
import Foundation

/// Where the time of one task goes, step by step: the real model and real public pages in a stand-in for the user's Safari. Nothing shows.
/// `speedtest --speed "open wikipedia" [--warm 1] [--marks 1] [--maybe 0.9] [--search "words"]`. `maybe`: the voice has said so many seconds before what probably comes.
/// `search`: the task has brought its own search. The last line is for a script that compares two versions.
@MainActor enum Speed {
    /// Safari takes a moment for each Apple event. These are assumed, because the user's own Safari is not for tests. They are the same for both versions.
    static let slow: [String: Int] = ["open": 60, "show": 40, "run": 12, "at": 6, "tabs": 8, "go": 8, "close": 8]

    static func run(_ goal: String) async throws {
        let claude = try Claude(purse: Purse(limit: 0.2)), safari = SlowSafari()
        for a in ["https://en.wikipedia.org/wiki/Otter", "https://books.toscrape.com/"] { safari.real.add(URL(string: a)!) }
        try await Task.sleep(for: .seconds(2))
        var did: [String] = []
        let front = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { did.append("app " + $0) }), media: { did.append("media \($0)"); return "Playing." }, turn: { s, _ in did.append("turn \(s)"); return false }, sure: { q, _ in did.append("asked " + q); return true })
        let s = Session(askedByUser: true, front: front, opener: { t in
            guard let w = try await front.surface(t) else { throw Failure("apps can't be used in this test") }
            return w
        }, ask: { q, _ in did.append("asked " + q); return false }, login: { s, _, _ in did.append("login \(s)"); return true })
        if options["warm"] != nil { claude.warm(); try await Task.sleep(for: .seconds(1.5)) }
        let ahead = Ahead(), frame = Agent.frame(apps: false)
        if let t = options["maybe"].flatMap(Double.init) {
            ahead.begin(goal, earlier: []) { try await claude.send(Agent.usual, system: frame.system, tools: frame.tools, messages: [["role": "user", "content": $0]]) }
            try await Task.sleep(for: .seconds(t))
        }
        safari.calls = 0
        Timeline.start()
        let o = await Agent(claude: claude, session: s, shows: true, ear: .init(doing: { w in Timeline.mark("shown: \(w)") }), begun: ahead.take(goal, earlier: []), begins: Start(search: options["search"], page: nil)).run(goal, limit: 120), page = o.show?.absoluteString ?? s.seenLink ?? "-"
        let marks = Timeline.stop()
        await s.close()
        if options["marks"] != nil { var last = 0.0; for m in marks { print(String(format: "%7.2f %+6.2f  ", m.at, m.at - last) + m.what); last = m.at }; for l in s.log { print("        " + l.prefix(180)) } }
        // The first moment at which something of the task is before them.
        let seen = marks.first { $0.what.hasPrefix("Safari show done") || $0.what.hasPrefix("in front") }?.at ?? (o.isDirect ? o.seconds : -1)
        let r: [String: Any] = ["goal": goal, "ok": o.claimed == true, "seconds": o.seconds, "seen": seen, "steps": o.steps, "calls": safari.calls, "page": page, "answer": o.answer + o.problem, "dollars": o.dollars, "out": o.tokensOut, "in": o.tokensIn, "cached": o.tokensCached, "did": did,
                                 "failed": s.log.filter { $0.contains("-> ") }.count]
        print("RESULT " + String(decoding: try JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]), as: UTF8.self))
    }

    final class SlowSafari: SafariBridge {
        let real = PretendSafari()
        var calls = 0
        private func slow<T>(_ s: String, _ f: () async throws -> T) async throws -> T {
            calls += 1
            Timeline.mark("Safari \(s)")
            try await Task.sleep(for: .milliseconds(Speed.slow[s] ?? 10))
            defer { if ["open", "show", "go"].contains(s) { Timeline.mark("Safari \(s) done") } }
            return try await f()
        }
        func open(_ u: URL, alone: Bool) async throws -> SafariTab { try await slow("open") { try await real.open(u, alone: alone) } }
        func open(_ u: URL, in w: Int) async throws -> SafariTab { try await slow("open") { try await real.open(u, in: w) } }
        func tabs() async throws -> [OpenTab] { try await slow("tabs") { try await real.tabs() } }
        func at(_ t: SafariTab) async throws -> (address: String, others: [String])? { try await slow("at") { try await real.at(t) } }
        func go(_ u: URL, in t: SafariTab, from: String) async throws { try await slow("go") { try await real.go(u, in: t, from: from) } }
        func show(_ t: SafariTab, from: String) async throws { try await slow("show") { try await real.show(t, from: from) } }
        func run(_ s: String, in t: SafariTab) async throws -> String? { try await slow("run") { try await real.run(s, in: t) } }
        func close(_ t: [OpenTab]) async throws { try await slow("close") { try await real.close(t) } }
        var isInFront: Bool { real.isInFront }
        func isSeen(_ w: Int) -> Bool { real.isSeen(w) }
        func isNear(_ w: Int) -> Bool { real.isNear(w) }
        var sincePressed: Double { real.sincePressed }
    }
}
