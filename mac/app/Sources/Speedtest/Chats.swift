import AgentCore
import CoreGraphics
import Foundation

/// Tasks about messages: the real model and a made-up Messages window that is only text. Nothing shows, nothing is sent anywhere, and no real app is touched.
/// `speedtest --chats "text Sam B that I'm late"`
@MainActor enum Chats {
    static func run(_ goal: String) async throws {
        let claude = try Claude(purse: Purse(limit: 0.1)), window = Window()
        var did: [String] = []
        let front = Front(safari: PretendSafari(), knowsPrivate: true, apps: .init(running: { [] }, open: { did.append("app " + $0) }), media: { _ in "" }, turn: { _, _ in false }, sure: { q, _ in did.append("asked: " + q); return true }, accessibility: { _ in true })
        let s = Session(askedByUser: true, front: front, opener: { _ in window }, ask: { q, _ in did.append("asked: " + q); return true }, login: { _, _, _ in true })
        s.wish = goal
        let o = await Agent(claude: claude, session: s, shows: true).run(goal, limit: 90)
        print("GOAL    \(goal)\nOPENED  \(window.opened)\nSENT    \(window.sent)\nASKED   \(did)\nANSWER  \(o.claimed == true ? "" : "(not done) ")\(o.answer)\(o.problem)\n        \(o.steps) steps, \(String(format: "%.1f s, $%.4f", o.seconds, o.dollars))")
        for l in s.log { print("          " + l.prefix(160)) }
        await s.close()
    }

    /// Conversations on the left with a search field, the one that is open on the right.
    final class Window: Surface, @unchecked Sendable {
        let all = [("Mom", "Call me when you can", "5:12 PM"), ("Sam B", "See you tomorrow!", "4:40 PM"), ("Otter Club", "Pictures from Sunday", "1:05 PM"), ("Sam", "Thanks again", "Yesterday"), ("Parcel Service", "Your code is on its way", "Tuesday"), ("Nora", "Will do", "Monday"), ("Alex", "Did you see it?", "Sunday")]
        var search = "", open: Int?, text = "", opened: [String] = [], sent: [String] = []
        private var shown: [Int] { all.indices.filter { search.isEmpty || all[$0].0.lowercased().contains(search.lowercased()) } }
        var place: String { get async { "Messages" } }
        var link: String? { get async { nil } }
        var isApp: Bool { true }
        var hint: String { "" }
        func view() async throws -> View {
            var l: [String] = ["Messages", "[1 search field \"Search\"" + (search.isEmpty ? "]" : " = \"\(search)\"]"), "[2 button \"Compose\"]", "Conversations:"]
            for n in shown { l.append("[\(n + 10) row \"\(all[n].0), \(all[n].1), \(all[n].2)\"]" + (open == n ? " (selected)" : "")) }
            if let open {
                l += ["Conversation with " + all[open].0, all[open].1]
                for t in sent { l.append("You: " + t) }
                l.append("[3 text field \"iMessage\"" + (text.isEmpty ? "]" : " = \"\(text)\"]"))
                if !text.isEmpty { l.append("[4 button \"Send\"]") }
            } else { l.append("No conversation is selected") }
            return View(lines: l)
        }
        func settle() async throws {}
        func about(_ a: Action) async throws -> Control? {
            switch a.id {
            case 1: Control(role: "search field", name: "Search")
            case 2: Control(role: "button", name: "Compose")
            case 3: Control(role: "text field", name: "iMessage", message: true)
            case 4: Control(role: "button", name: "Send")
            case let n? where all.indices.contains(n - 10): Control(role: "row", name: all[n - 10].0)
            default: a.id == nil && open != nil ? Control(role: "text field", name: "iMessage", message: true) : nil
            }
        }
        func row(_ a: Action) async throws -> String { a.id.flatMap { all.indices.contains($0 - 10) ? all[$0 - 10].0 + ", " + all[$0 - 10].1 : nil } ?? "" }
        private var last = 0
        func act(_ a: Action) async throws -> String? {
            let id = a.id ?? last
            switch a.kind {
            case "click", "double_click":
                last = id
                if all.indices.contains(id - 10) { open = id - 10; opened.append(all[id - 10].0); text = "" } else if id == 4 { send() } else if ![1, 2, 3].contains(id) { return "there is no control \(id)" }
            case "set", "type":
                if id == 1 { search = a.kind == "set" ? a.text ?? "" : search + (a.text ?? "") } else if open != nil { text = a.kind == "set" ? a.text ?? "" : text + (a.text ?? "") } else { return "nothing takes text there" }
            case "key":
                let k = (a.text ?? "").lowercased()
                if ["return", "enter"].contains(k) { if id == 1 { if open == nil, let f = shown.first { open = f; opened.append(all[f].0) } } else { send() } } else if k == "escape" { search = "" } else { return "that key does nothing here" }
            case "menu", "right_click", "drag", "goto": return "that isn't there"
            default: break
            }
            return nil
        }
        private func send() { if open != nil, !text.isEmpty { sent.append(text); text = "" } }
        func picture() async throws -> CGImage { throw Failure("there is no picture of this window") }
        func close() async {}
    }
}
