import Foundation

/// What the user's own tasks have before them, and which task may put its page or app there. Several work side by side, but the user looks at one thing at a time, and
/// nothing is taken away from under their eyes.
@MainActor
package final class Scene {
    /// What a task has put before the user.
    package struct Shown {
        package let id: Int, request: Int
        /// Whether they still have it before them, and how it gets there again.
        package let isSeen: @MainActor () -> Bool, bring: @MainActor () async -> Bool
        /// It is the result of a task that is over.
        package var isDone = false
    }
    package enum Wish { case open, end, click }
    /// To what a task has left somewhere: whether the user has it before them, and how it gets there.
    package typealias Way = (isSeen: @MainActor () -> Bool, bring: @MainActor () async -> Bool)
    package let desk: Desk
    package private(set) var shown: Shown?
    /// Results that a task had to cover, because it needed the front for its clicks and keys.
    private var covered: [Int: Shown] = [:]
    /// The user's tasks that work in an app of theirs.
    private var inApps: Set<Int> = []
    package init(desk: Desk) { self.desk = desk }

    /// The task that something before the user belongs to and that this one must not cover now, or nil when it may come to the front.
    ///
    /// A newer request always may. To `open` a page, everything has to be over that they asked for before it in the same breath. At its `end` a task comes to the front, unless
    /// they are looking at what another has finished. A `click` with their cursor only waits for newer requests that are getting on.
    package func taken(for id: Int, _ wish: Wish) -> Int? {
        let mine = desk.request(id)
        if let s = shown, s.id != id, s.request >= mine, s.isDone ? wish != .click : desk.questions.contains(where: { $0.job == s.id && [.yourTurn, .prove].contains($0.kind) }), s.isSeen() { return s.id }
        // Of several the one that goes before all the others, because its name is what they read.
        return desk.atWork.filter { o in
            guard o != id else { return false }
            return switch wish {
            case .open: desk.isAhead(o, of: id)
            case .end: desk.request(o) > mine || desk.request(o) == mine && inApps.contains(o)
            // One that waits for something itself doesn't count: it may wait for this very task.
            case .click: desk.request(o) > mine && !desk.waits(o)
            }
        }.max { desk.isAhead($1, of: $0) }
    }
    package func may(_ id: Int, _ wish: Wish) -> Bool { taken(for: id, wish) == nil }

    package func shows(_ id: Int, isSeen: @escaping @MainActor () -> Bool, bring: @escaping @MainActor () async -> Bool) { shown = Shown(id: id, request: desk.request(id), isSeen: isSeen, bring: bring) }
    /// The user has pressed a button for what a task has left, and it is there now. No older task takes that away again while they look at it.
    package func visits(_ id: Int, _ w: Way) { shown = Shown(id: id, request: desk.lastRequest, isSeen: w.isSeen, bring: w.bring, isDone: true) }
    package func worksInApp(_ id: Int) { inApps.insert(id) }
    /// A result that they are looking at, which is about to be covered by a click of this task.
    func watched(by id: Int) -> Shown? { shown.flatMap { $0.isDone && $0.id != id && $0.isSeen() ? $0 : nil } }
    func covers(_ s: Shown, _ id: Int) { if covered[id] == nil { covered[id] = s } }
    /// This task is over. What it has put before the user is a result now. True when what it had covered is there again instead.
    package func ended(_ id: Int, isStopped: Bool = false) async -> Bool {
        let before = covered[id]
        left(id)
        guard shown?.id == id else { return false }
        if isStopped { shown = nil; return false }
        if let before, before.request >= desk.request(id), shown!.isSeen(), await before.bring() { shown = before; return true }
        shown?.isDone = true
        return false
    }

    /// It works in front of them no more, however that came.
    package func left(_ id: Int) { inApps.remove(id); covered[id] = nil }

    /// What they had in front of them when they asked for something, with how many tabs its window had. What they said in the same breath means the same page by "this", whatever the first task has opened since.
    private var glance: (request: Int, tab: Task<(tab: OpenTab, count: Int)?, Never>)?
    func glance(_ id: Int, _ look: () -> Task<(tab: OpenTab, count: Int)?, Never>?) -> Task<(tab: OpenTab, count: Int)?, Never>? {
        let r = desk.request(id)
        if let glance, glance.request == r { return glance.tab }
        guard let t = look() else { return nil }
        if r > glance?.request ?? -1 { glance = (r, t) }
        return t
    }

    // MARK: Pages in the user's Safari

    private final class Open { weak var page: SafariSurface?; let id: Int; init(_ p: SafariSurface, _ id: Int) { (page, self.id) = (p, id) } }
    private var pages: [Open] = []
    /// The windows of Safari that we have made, the latest last. Only these are certainly not private ones, so only there a page can be added without showing it.
    private var windows: [(window: Int, request: Int)] = []
    /// Windows where a tab of ours is just being opened.
    private var opening: [Int] = []

    /// The first task of a breath opens the window, and the others go behind it. So these wait for it, for a moment.
    func letFirst(_ id: Int) async throws {
        for _ in 0..<40 {
            guard let o = desk.atWork.first(where: { $0 != id && desk.request($0) == desk.request(id) && $0 < id }), shown?.request != desk.request(id), !inApps.contains(o) else { return }
            try await Task.sleep(for: .milliseconds(75))
        }
    }
    /// Where this task's next page goes: a window that we have made and that is still there. One that lies on another Space only when the page is to stay
    /// behind what they have before them in Safari, because a new window would cover that.
    package func window(for id: Int, isShown: Bool, _ safari: SafariBridge) async throws -> Int? {
        func isNear(_ w: (window: Int, request: Int)) -> Bool { w.request == desk.request(id) || safari.isNear(w.window) }
        let all = windows.reversed().filter(isNear) + (isShown || !safari.isInFront ? [] : windows.reversed().filter { !isNear($0) })
        for w in all {
            if try await safari.at(.init(window: w.window, index: 1)) != nil { return w.window }
            windows.removeAll { $0.window == w.window }
        }
        return nil
    }
    func opens(in window: Int?, _ f: () async throws -> SafariTab) async throws -> SafariTab {
        if let window { opening.append(window) }
        defer { if let window, let i = opening.firstIndex(of: window) { opening.remove(at: i) } }
        return try await f()
    }
    /// `isOurs`: it was opened by us, in a window of its own or in one of these.
    func add(_ p: SafariSurface, of id: Int, isOurs: Bool) {
        pages.removeAll { $0.page?.isLive != true }
        pages.append(Open(p, id))
        guard isOurs else { return }
        windows.removeAll { $0.window == p.tab.window }
        windows.append((p.tab.window, desk.request(id)))
    }
    /// The pages that other tasks, or this one, work with in the same window.
    func others(than p: SafariSurface, in window: Int) -> [SafariSurface] { pages.compactMap(\.page).filter { $0 !== p && $0.isLive && $0.tab.window == window } }
    /// Whether a tab there may be new because one of our tasks is opening it right now.
    func isOpening(in window: Int) -> Bool { opening.contains(window) }
    /// Another task's page in this tab.
    func page(at t: SafariTab, besides id: Int) -> SafariSurface? { pages.first { $0.id != id && $0.page?.isLive == true && $0.page?.tab == t }?.page }
}
