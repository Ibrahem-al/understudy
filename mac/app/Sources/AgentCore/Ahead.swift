import Foundation

/// The first step of a task that is only expected so far: the voice says what the user has probably said, a moment before it is certain that they have finished.
/// Only our own model thinks about it. Nothing is opened, typed or sent to any site, so it can be forgotten without a trace. What it costs counts like everything else.
@MainActor package final class Ahead {
    package struct Begun {
        let goal: String, earlier: [String], since: Date, place: Task<String?, Never>, opening: Task<String, Never>, reply: Task<Reply, Error>
    }
    private var now: Begun?, count = 0, end: Task<Void, Error>?
    package init() {}

    /// How long the task may take to come, and how many guesses there are until one does.
    static let lasts = 3.0, most = 3
    /// Another guess takes the place of the one before. `place`: what the user has in front of them (`Front.place`).
    package func begin(_ goal: String, earlier: [String], place: @escaping @MainActor () async -> String? = { nil }, ask: @escaping @MainActor (String) async throws -> Reply) {
        drop()
        guard !goal.isEmpty, count < Self.most else { return }
        count += 1
        let place = Task { await place() }, opening = Task { Agent.opening(goal, earlier: earlier, place: await place.value, window: Session.nothingOpen) }
        now = Begun(goal: goal, earlier: earlier, since: Date(), place: place, opening: opening, reply: Task { try await ask(opening.value) })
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
            address = Search.google(s).absoluteString
        } else if let p = page?.trimmingCharacters(in: .whitespacesAndNewlines), p.count <= 2000, let u = URL(string: p), u.scheme == "https", u.host() != nil { address = u.absoluteString } else { return nil }
    }
}
