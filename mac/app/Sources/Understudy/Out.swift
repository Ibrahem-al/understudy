import AppKit

/// What has come out at the notch by itself: results, a question, work that is paused. The user closes all of it with ✕ or with a click anywhere else.
/// A question is never answered by that: it folds to a small sign and goes on waiting.
struct Out {
    /// Results on show, two at most. None waits behind them, so none moves up when they go, and one that has gone never comes back by itself. It stays in the window.
    private(set) var results: [Int] = []
    private var overflow = false
    /// Stands among them for the one card about what was still going when the app closed. No task has this number.
    static let cutOff = 0
    /// What was there when the user folded it. As soon as something else is there too, all of it is to be seen again.
    private var folded: Set<String>?
    private var there: Set<String> = [], came = Date.distantPast

    mutating func add(_ id: Int, at now: Date = Date()) {
        if results.count == 2 { overflow = true }
        (results, came) = ((results + [id]).suffix(2), now)
    }
    mutating func drop(_ id: Int) { results.removeAll { $0 == id }; if results.isEmpty { overflow = false } }
    /// ✕, or the box has closed.
    mutating func close(keepProblem: Bool = false) { results = []; overflow = false; if !keepProblem { problemAt = .distantPast } }
    /// A click somewhere else. One that was on its way when something came out isn't about that. False when it did nothing.
    mutating func click(at now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(came) >= 0.7 else { return false }
        close()
        folded = there
        return true
    }
    mutating func unfold() { folded = nil }

    static let noticeSeconds = 8.0
    private var problem = "", problemAt = Date.distantPast
    /// Calls send the same problem with every change of state. Only a new one starts the clock.
    mutating func voiceProblem(_ message: String, ended: Bool = false, at now: Date = Date()) -> Bool {
        guard problem != message || ended && now.timeIntervalSince(problemAt) >= Self.noticeSeconds else { return false }
        problem = message
        guard !message.isEmpty else { return false }
        problemAt = now; came = now
        return true
    }

    /// `waiting` names what waits for the user, each thing by a name of its own.
    mutating func arrange(_ cards: [Card], _ waiting: Set<String>, boxOpen: Bool = false, at now: Date = Date()) -> [Card] {
        if !waiting.isSubset(of: there) { came = now }
        there = waiting
        var cards = cards
        if overflow, let i = cards.lastIndex(where: { $0.kind == .good || $0.kind == .bad }) {
            cards[i].buttons.append(.init(title: "All tasks", tag: .history))
        }
        if !boxOpen, !problem.isEmpty, now.timeIntervalSince(problemAt) < Self.noticeSeconds {
            cards.append(Card(kind: .bad, title: "", text: problem, buttons: [.init(title: "", tag: .dismiss(-1))]))
        }
        guard let f = folded else { return cards }
        guard waiting.isSubset(of: f) else { folded = nil; return cards }
        let asks = waiting.filter { !$0.hasPrefix("paused") }.count, some = cards.map { c in
            switch c.kind {
            case .ask: Card(kind: .waits, title: "Waits for your answer", text: c.title, count: max(asks, 1))
            case .hidden where c.count == 0: Card(kind: .held, title: c.title, text: c.text, count: max(waiting.count - asks, 1))
            default: c
            }
        }
        // One small sign is enough, and what needs them matters most.
        return some.allSatisfy(\.isQuiet) ? some.first { $0.kind == .waits }.map { [$0] } ?? some : some
    }
}

/// Hears the next click anywhere, only while something is out that it would close. It takes nothing away from the app that was clicked, and it needs no permission,
/// because macOS asks only about keys. What a program clicks, this one's own hand or an agent's, isn't the user.
@MainActor
final class Outside {
    var clicked: () -> Void = {}
    /// Whether a window of this app is a part of what is out.
    var isInside: (NSWindow) -> Bool = { _ in false }
    private var monitors: [Any] = []
    var isListening: Bool { !monitors.isEmpty }

    func listen(_ isOn: Bool) {
        guard isOn != isListening else { return }
        guard isOn else { monitors.forEach(NSEvent.removeMonitor); monitors = []; return }
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: kinds) { [weak self] e in MainActor.assumeIsolated { self?.hear(e, in: nil) } },
                    NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] e in MainActor.assumeIsolated { self?.hear(e, in: e.window) }; return e }].compactMap { $0 }
    }
    func hear(_ e: NSEvent, in w: NSWindow?) {
        guard Press.isReal(e.cgEvent), w.map(isInside) != true else { return }
        clicked()
    }
}
