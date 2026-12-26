import AppKit
import CryptoKit

/// The pill as a Live Activity in the Dynamic Island, on macOS 27.3 and later. It takes questions and running work.
/// Whatever it can't show whole, or can't show at all, stays with the pill. Results always do.
@MainActor
final class Island {
    var pressed: (Card.Tag) -> Void = { _ in }
    /// The island gave up something it was showing: draw again.
    var changed: () -> Void = {}
    private let link: IslandLink?
    private let now: () -> TimeInterval, locked: () -> Bool
    /// What is in the island now. Nil right after an answer, so that the same press can't count twice.
    private(set) var state: IslandState?
    /// What its buttons mean to the app. The widget never sees these.
    private var tags: [Card.Tag] = [], stopTag: Card.Tag?
    private var shown = "", since = 0.0
    /// Questions the pill has to ask instead, and whether the user swiped the running work away.
    private var pillOnly: Set<String> = [], dismissed = false

    convenience init() { self.init(link: Island.system()) }

    init(link: IslandLink?,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         locked: @escaping () -> Bool = { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }) {
        (self.link, self.now, self.locked) = (link, now, locked)
        link?.lost = { [weak self] in
            guard let self, state != nil else { return }
            giveUp()
            changed()
        }
        if link != nil { IslandInbox.received = { [weak self] in self?.receive($0) } }
    }

    /// Nil before macOS 27.3, and in a build without the widget (scripts/island.sh).
    static func system() -> IslandLink? {
        #if canImport(ActivityKit, _version: 313.3)
        if #available(macOS 27.3, *), let p = Bundle.main.builtInPlugInsURL, FileManager.default.fileExists(atPath: p.appendingPathComponent("UnderstudyIsland.appex").path) { return ActivityLink() }
        #endif
        return nil
    }

    var isPossible: Bool { link?.isAllowed == true }

    /// Shows what the island can and returns what the pill still has to show.
    func takes(_ cards: [Card]) -> [Card] {
        let live = cards.filter(Island.fits)
        return show(live) ? cards.filter { !Island.fits($0) } : cards
    }

    /// Shows exactly these cards. False: it can't, and the pill has to show them all.
    @discardableResult func show(_ cards: [Card]) -> Bool {
        if state != nil, link?.isShowing == false { giveUp() } // swiped away, or ended behind our back
        guard !cards.isEmpty else { clear(); dismissed = false; return true }
        guard let link, link.isAllowed, let plan = Island.plan(cards), case var next = plan.state,
              next.kind == .ask ? !pillOnly.contains(Island.mark(next)) : !dismissed else { clear(); return false }
        let same = shown == Island.mark(next)
        next.key = same && state != nil && stopTag == plan.stop ? state!.key : UUID().uuidString
        if next == state, tags == plan.tags, stopTag == plan.stop { return true }
        if link.isShowing {
            link.update(next, alert: next.kind == .ask && !same)
        } else {
            do { try link.start(next) } catch {
                NSLog("the island can't be used: \(error)")
                if next.kind == .ask { pillOnly.insert(Island.mark(next)) } // or it would jump there from the pill later
                clear()
                return false
            }
            if next.kind == .ask { link.update(next, alert: true) }
        }
        if !same || state == nil { since = now() }
        (state, shown, tags, stopTag) = (next, Island.mark(next), plan.tags, plan.stop)
        return true
    }

    /// A question in the island moves to the pill. False if there is none.
    @discardableResult func toPill() -> Bool {
        guard state?.kind == .ask else { return false }
        giveUp()
        changed()
        return true
    }

    /// For quitting.
    func end() {
        state = nil
        link?.endNow()
    }

    /// A press counts only if it is about exactly what is shown now.
    func receive(_ p: IslandPressed) {
        guard let s = state, link?.isShowing == true, !s.key.isEmpty, p.key == s.key else { return }
        if p.button == IslandPressed.stop {
            if let stopTag { pressed(stopTag) }
            return
        }
        guard s.kind == .ask, p.question == s.question, p.hash == s.hash else { return }
        if p.button == IslandPressed.showInPill { toPill(); return }
        guard tags.indices.contains(p.button) else { return }
        let tag = tags[p.button]
        // As in the pill: a click that was already on its way when the question appeared is not a yes. Only a no needs no wait.
        if p.button != s.refuse, now() - since < 0.7 || locked() { return }
        state = nil
        pressed(tag)
    }

    private func clear() {
        if state != nil || link?.isShowing == true { link?.end() }
        state = nil
    }

    private func giveUp() {
        if let s = state { if s.kind == .ask { pillOnly.insert(Island.mark(s)) } else { dismissed = true } }
        clear()
    }

    // MARK: What goes into it

    static func fits(_ c: Card) -> Bool { c.kind == .ask || c.kind == .hidden || c.kind == .screen }

    private static func mark(_ s: IslandState) -> String { s.kind == .ask ? "\(s.question):\(s.hash)" : "work" }

    struct Plan: Equatable { var state: IslandState, tags: [Card.Tag] = [], stop: Card.Tag? }

    /// The cards as one island: the question if there is one, otherwise the work. Nil if the pill has to do it.
    static func plan(_ cards: [Card]) -> Plan? {
        guard cards.allSatisfy(fits) else { return nil }
        let asks = cards.filter { $0.kind == .ask }, work = cards.filter { $0.kind != .ask }
        // Running work gets one button. A card with more of them, such as a paused one, needs the pill.
        guard asks.count <= 1, work.allSatisfy({ $0.buttons.count <= 1 }) else { return nil }
        let main = work.first { $0.kind == .screen } ?? work.first // the user's screen matters more than work out of sight
        // With several things running it is the Stop that ends them all, if one of them offers it.
        let all = work.count > 1 && work.contains { $0.buttons.first?.tag == .stopAll }
        let stop = all ? Card.Button(title: "Stop all", tag: .stopAll) : main?.buttons.first
        if let q = asks.first {
            // Next to a question, a plain Stop has to say that it isn't about the question.
            var s = IslandState(kind: .ask, title: q.title, text: q.text, detail: q.detail, stop: stop?.title == "Stop" ? stop?.tag == .takeBack ? "Stop at screen" : "Stop task" : stop?.title ?? "")
            s.buttons = q.buttons.map { .init(title: $0.title, strong: $0.strong) }
            for (i, b) in q.buttons.enumerated() {
                switch b.tag {
                case .yes(let id): s.question = id
                case .no(let id): (s.question, s.refuse) = (id, i)
                default: break
                }
            }
            s.hash = hash(s, q.buttons.map(\.tag))
            return isWhole(s) ? Plan(state: s, tags: q.buttons.map(\.tag), stop: stop?.tag) : nil
        }
        guard let w = main else { return nil }
        let other = work.first { $0 != w }
        return Plan(state: IslandState(kind: w.kind == .screen ? .screen : .work, title: short(w.title, 80), text: short(w.text, 160), detail: other.map { short("Also: \($0.title)", 80) } ?? w.detail, stop: stop?.title ?? ""), stop: stop?.tag)
    }

    static func hash(_ s: IslandState, _ tags: [Card.Tag]) -> String {
        let words = ([s.title, s.text, s.detail] + s.buttons.map(\.title) + tags.map { "\($0)" }).map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(words.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The island cuts off what is higher than 160 points, and macOS allows 4 KB of data. So a question and its buttons
    /// are measured first, in a narrower column than the island's, and one that may not fit goes to the pill.
    static func isWhole(_ s: IslandState) -> Bool {
        func height(_ t: String, _ font: NSFont) -> CGFloat {
            t.isEmpty ? 0 : ceil((t as NSString).boundingRect(with: NSSize(width: 290, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height)
        }
        let words = height(s.title, .systemFont(ofSize: 12, weight: .semibold)) + height(s.text, .systemFont(ofSize: 13)) + height(s.detail, .systemFont(ofSize: 11))
        let around: CGFloat = 20 + 3 * 5 + 28 // edges, gaps, buttons
        let titles = s.buttons.map(\.title) + (s.stop.isEmpty ? [] : [s.stop])
        let row = titles.reduce(CGFloat(titles.count - 1) * 8) { $0 + ceil(($1 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) + 22 }
        return words + around <= 140 && row <= 290 && (try? JSONEncoder().encode(s).count) ?? .max <= 3500
    }

    private static func short(_ t: String, _ n: Int) -> String { t.count > n ? t.prefix(n - 1) + "…" : t }
}
