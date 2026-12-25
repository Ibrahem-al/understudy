import Foundation

/// The first step of a task that is only expected so far: the voice says what the user has probably said, a moment before it is certain that they have finished.
/// Only our own model thinks about it. Nothing is opened, typed or sent to any site, so it can be forgotten without a trace. What it costs counts like everything else.
@MainActor package final class Ahead {
    package struct Begun {
        let goal: String, earlier: [String], opening: String, since: Date, reply: Task<Reply, Error>
    }
    private var now: Begun?, count = 0, end: Task<Void, Error>?
    package init() {}

    /// How long the task may take to come, and how many guesses there are until one does.
    static let lasts = 3.0, most = 3
    /// Another guess takes the place of the one before.
    package func begin(_ goal: String, earlier: [String], ask: @escaping @MainActor (String) async throws -> Reply) {
        drop()
        guard !goal.isEmpty, count < Self.most else { return }
        count += 1
        let opening = Agent.opening(goal, earlier: earlier, window: Session.nothingOpen)
        now = Begun(goal: goal, earlier: earlier, opening: opening, since: Date(), reply: Task { try await ask(opening) })
        end = Task { [weak self] in try await Task.sleep(for: .seconds(Self.lasts)); self?.drop() }
    }
    /// A task of theirs has come or begun, whichever it is: what they say next is a new sentence.
    package func taskBegan() { count = 0 }
    /// For a task with exactly these words, and with the same tasks before it. Whatever was begun for something else is over with it.
    package func take(_ goal: String, earlier: [String]) -> Begun? {
        taskBegan()
        guard let n = now, n.goal == goal, n.earlier == earlier, n.since.timeIntervalSinceNow > -Self.lasts else { drop(); return nil }
        end?.cancel()
        (now, end) = (nil, nil)
        return n
    }
    /// It stops at once, wherever it is.
    package func drop() { end?.cancel(); now?.reply.cancel(); (now, end) = (nil, nil) }
}

/// How a task begins, when whoever gives it knows that already.
package struct Start: Sendable, Equatable {
    package let address: String
    /// Words to search for, or the https address of a page. nil when it is neither.
    package init?(search: String?, page: String?) {
        if let s = search?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= 300 {
            var c = URLComponents(string: "https://duckduckgo.com/")!
            c.queryItems = [.init(name: "q", value: s)]
            guard let u = c.url else { return nil }
            address = u.absoluteString.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "%20", with: "+")
        } else if let p = page?.trimmingCharacters(in: .whitespacesAndNewlines), p.count <= 2000, let u = URL(string: p), u.scheme == "https", u.host() != nil { address = u.absoluteString } else { return nil }
    }
}
