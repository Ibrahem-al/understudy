@testable import understudy
import Foundation
import Testing

/// Stands in for the Live Activity.
@MainActor private final class Stand: IslandLink {
    var isAllowed = true, isShowing = false, refuses = false
    var lost: () -> Void = {}
    var states: [IslandState] = [], alerts = 0, ends = 0
    func start(_ s: IslandState) throws {
        if refuses { throw CocoaError(.featureUnsupported) }
        isShowing = true
        states.append(s)
    }
    func update(_ s: IslandState, alert: Bool) { states.append(s); if alert { alerts += 1 } }
    func end() { isShowing = false; ends += 1 }
    func endNow() { end() }
}

@MainActor private final class World {
    let stand = Stand()
    var time = 100.0, locked = false, pressed: [Card.Tag] = [], redraws = 0
    lazy var island: Island = {
        let i = Island(link: stand, now: { [unowned self] in time }, locked: { [unowned self] in locked })
        i.pressed = { [unowned self] in pressed.append($0) }
        i.changed = { [unowned self] in redraws += 1 }
        return i
    }()
    func press(_ b: Int, _ s: IslandState? = nil) {
        guard let s = s ?? island.state else { return }
        island.receive(.init(button: b, question: s.question, hash: s.hash, key: s.key))
    }
}

/// Places of the buttons of the question `ask` makes, and Stop.
private let yes = 0, no = 1, stop = IslandPressed.stop

private func ask(_ id: Int = 1, _ text: String = "Send the winter schedule to all 1,870 customers?", detail: String = "Allow presses “Send now” on mail.example.com.") -> Card {
    Card(kind: .ask, title: "Codex needs your OK", text: text, detail: detail, buttons: [.init(title: "Allow", tag: .yes(id), strong: true), .init(title: "Don’t allow", tag: .no(id))])
}
private let work = Card(kind: .hidden, title: "Claude is working, hidden", text: "Download the October invoice", buttons: [.init(title: "Stop", tag: .stop(4))])
private let more = Card(kind: .hidden, title: "Claude is working, hidden", text: "Download the October invoice", detail: "+2 more", buttons: [.init(title: "Stop all", tag: .stopAll)])
private let screen = Card(kind: .screen, title: "Claude is using your screen", text: "Record a short demo", buttons: [.init(title: "Stop", tag: .takeBack)])
private let result = Card(kind: .good, title: "Which version?", text: "3.8", buttons: [.init(title: "Copy", tag: .copy(1))])

@MainActor @Suite(.serialized) struct IslandTests {
    @Test func cardsBecomeOneIsland() throws {
        let w = try #require(Island.plan([work]))
        #expect(w.state.kind == .work && w.state.stop == "Stop" && w.stop == .stop(4) && w.state.question == 0 && w.state.buttons.isEmpty)
        let s = try #require(Island.plan([screen, work]))
        #expect(s.state.kind == .screen && s.state.detail == "Also: Claude is working, hidden" && s.state.stop == "Stop" && s.stop == .takeBack) // the screen goes first
        #expect(Island.plan([screen, more])?.stop == .stopAll)
        let q = try #require(Island.plan([ask(7), work]))
        #expect(q.state.kind == .ask && q.state.question == 7 && q.state.refuse == 1 && q.state.stop == "Stop task" && q.stop == .stop(4) && !q.state.hash.isEmpty)
        #expect(q.state.buttons == [.init(title: "Allow", strong: true), .init(title: "Don’t allow", strong: false)] && q.tags == [.yes(7), .no(7)])
        #expect(q.state.text == ask().text && q.state.detail == ask().detail) // word for word
        #expect(Island.plan([ask()])?.state.stop == "")
        #expect(Island.plan([result]) == nil)
        #expect(Island.plan([ask(), result]) == nil)
    }

    @Test func buttonsAreTheCardsOwn() throws {
        // A turn whose one button is not the ordinary Stop keeps its title and its meaning.
        let other = Card(kind: .screen, title: "Agents may use your screen", text: "until 5 PM", buttons: [.init(title: "Take it back", tag: .dismiss(9))])
        let p = try #require(Island.plan([other]))
        #expect(p.state.stop == "Take it back" && p.stop == .dismiss(9))
        // Running work with two buttons needs the pill.
        let paused = Card(kind: .hidden, title: "Paused", text: "x", buttons: [.init(title: "Go on", tag: .page(1)), .init(title: "Stop", tag: .stop(4))])
        #expect(Island.plan([paused]) == nil && Island.plan([ask(), paused]) == nil)
        // A third button is shown and sent as it is, and waits like Allow.
        var three = ask(5)
        three.buttons.insert(.init(title: "Allow for 1 hour", tag: .page(5)), at: 1)
        let w = World()
        w.island.show([three])
        w.press(1)
        #expect(w.pressed.isEmpty)
        w.time += 1
        w.press(1)
        #expect(w.pressed == [.page(5)])
        // Buttons that would be cut off send the question to the pill.
        three.buttons[1] = .init(title: String(repeating: "Allow for a very long time ", count: 3), tag: .page(5))
        #expect(Island.plan([three]) == nil)
    }

    @Test func goalsMayBeShortenedButQuestionsNever() {
        let long = String(repeating: "word ", count: 60)
        #expect(Island.plan([Card(kind: .hidden, title: "Claude is working, hidden", text: long)])!.state.text.count == 160)
        #expect(Island.plan([ask(1, long)]) == nil)
        #expect(Island.plan([ask(1, detail: long)]) == nil)
        #expect(Island.plan([ask(1, "One\ntwo\nthree\nfour\nfive\nsix\nseven")]) == nil)
        #expect(Island.plan([ask(1, String(repeating: "一二三四五六七八九十", count: 9))]) == nil) // wide letters are measured, not counted
    }

    @Test func theAppsOwnQuestions() {
        // The ordinary ones fit. The one for Roblox Studio is long, and has to be read whole in the pill.
        #expect(Island.plan([ask(1, "To see which pull requests wait for your review", detail: "In your Safari. Asked once; the menu takes it back. Risky steps are still asked every time.")]) != nil)
        #expect(Island.plan([ask(1, "Record a short demo of the new settings window", detail: "It lasts for up to 2 minutes, and you can stop it at any time.")]) != nil)
        #expect(Island.plan([ask(1, "Turn the camera in the running game to check the new door", detail: "Its own Roblox Studio comes to the front and moves your cursor, for up to 3 minutes. It is saved and reopened for this, so its undo history and a running play test are lost. Stop ends it at any time.")]) == nil)
    }

    @Test func theHashCoversEveryWord() {
        func hash(_ c: Card) -> String { Island.plan([c])!.state.hash }
        let a = hash(ask())
        #expect(a == hash(ask()))
        #expect(a != hash(ask(1, "Send the winter schedule to all 1,871 customers?")))
        #expect(a != hash(ask(1, detail: "Allow presses “Delete” on mail.example.com.")))
        #expect(a != hash(ask(2)))
    }

    @Test func aYesCountsOnceAndNotAtOnce() {
        let w = World()
        #expect(w.island.takes([ask(3)]).isEmpty)
        #expect(w.stand.alerts == 1)
        let shown = w.island.state!
        w.time += 0.6
        w.press(yes)
        #expect(w.pressed.isEmpty) // too early
        w.time += 0.11
        w.press(yes)
        #expect(w.pressed == [.yes(3)])
        w.press(yes, shown)
        w.press(no, shown)
        #expect(w.pressed == [.yes(3)]) // the same press again
    }

    @Test func aNoNeedsNoWait() {
        let w = World()
        w.island.show([ask(3)])
        w.press(no)
        #expect(w.pressed == [.no(3)])
    }

    @Test func onlyWhatIsShownCanBeAnswered() {
        let w = World()
        w.island.show([ask(3)])
        w.time += 1
        let s = w.island.state!
        for wrong in [IslandPressed(button: yes, question: 4, hash: s.hash, key: s.key),
                      .init(button: yes, question: 3, hash: "00", key: s.key),
                      .init(button: yes, question: 3, hash: s.hash, key: "guessed"),
                      .init(button: yes, question: 3, hash: s.hash, key: ""),
                      .init(button: 7, question: 3, hash: s.hash, key: s.key)] { w.island.receive(wrong) }
        #expect(w.pressed.isEmpty)
        // The next question: a press that was made for the one before does nothing.
        w.island.show([ask(4)])
        w.time += 1
        w.press(yes, s)
        #expect(w.pressed.isEmpty && w.island.state!.key != s.key)
        w.press(yes)
        #expect(w.pressed == [.yes(4)])
    }

    @Test func aChangedQuestionStartsOver() {
        let w = World()
        w.island.show([ask(3)])
        let first = w.island.state!
        w.time += 5
        w.island.show([ask(3, "Delete all 1,870 customers?")])
        w.press(yes, first)
        w.press(yes) // and the 0.7 seconds run again
        #expect(w.pressed.isEmpty)
    }

    @Test func nothingIsDoneByTheSameCardsAgain() {
        let w = World()
        w.island.show([ask(3), work])
        let key = w.island.state!.key, n = w.stand.states.count
        w.time += 1
        w.island.show([ask(3), work])
        #expect(w.stand.states.count == n && w.island.state!.key == key)
        w.press(yes) // still the same showing, so the wait is over
        #expect(w.pressed == [.yes(3)])
    }

    @Test func noYesFromALockedScreen() {
        let w = World()
        w.island.show([ask()])
        w.time += 1
        w.locked = true
        w.press(yes)
        #expect(w.pressed.isEmpty)
        w.locked = false
        w.press(yes)
        #expect(w.pressed == [.yes(1)])
    }

    @Test func stopNeedsTheKeyOfWhatOffersIt() {
        let w = World()
        w.island.show([work])
        w.island.receive(.init(button: stop, question: 0, hash: "", key: "guessed"))
        #expect(w.pressed.isEmpty)
        w.press(stop)
        #expect(w.pressed == [.stop(4)])
        w.island.show([ask()]) // no work, no Stop
        w.press(stop)
        #expect(w.pressed == [.stop(4)])
    }

    @Test func thePillAsksWhatTheIslandCannot() {
        let w = World()
        w.stand.isAllowed = false // switched off by the user
        #expect(w.island.takes([ask()]) == [ask()])
        w.stand.isAllowed = true
        w.stand.refuses = true // the start is refused
        #expect(w.island.takes([ask()]) == [ask()])
        w.stand.refuses = false
        #expect(w.island.takes([ask()]) == [ask()]) // it stays in the pill
        #expect(w.island.takes([ask(2)]).isEmpty) // the next one can try
        let long = ask(3, String(repeating: "word ", count: 60))
        #expect(w.island.takes([long, work]) == [long, work] && !w.stand.isShowing)
        #expect(Island(link: nil).takes([ask(), work]) == [ask(), work]) // macOS before 27.3
    }

    @Test func aSwipedAwayQuestionGoesToThePill() {
        let w = World()
        w.island.show([ask()])
        let s = w.island.state!
        w.stand.isShowing = false
        w.stand.lost()
        #expect(w.redraws == 1)
        #expect(w.island.takes([ask()]) == [ask()])
        w.time += 1
        w.press(yes, s)
        #expect(w.pressed.isEmpty)
    }

    @Test func endedWithoutAWordIsNoticed() {
        let w = World()
        w.island.show([ask()])
        w.stand.isShowing = false
        #expect(w.island.takes([ask()]) == [ask()])
    }

    @Test func swipedAwayWorkStaysInThePillUntilItIsOver() {
        let w = World()
        w.island.show([work])
        w.stand.isShowing = false
        w.stand.lost()
        #expect(w.island.takes([work]) == [work])
        #expect(w.island.takes([ask()]).isEmpty) // a question may still come to the island
        w.island.show([])
        #expect(w.island.takes([work]).isEmpty)
    }

    @Test func showItMovesTheQuestionToThePill() {
        let w = World()
        #expect(!w.island.toPill())
        w.island.show([ask()])
        w.press(IslandPressed.showInPill)
        #expect(w.redraws == 1 && !w.stand.isShowing && w.island.takes([ask()]) == [ask()] && w.pressed.isEmpty)
    }

    @Test func resultsStayWithThePill() {
        let w = World()
        #expect(w.island.takes([ask(), work, result]) == [result])
        #expect(!w.island.show([result]) && !w.stand.isShowing)
        #expect(w.island.takes([result]) == [result])
        #expect(w.island.takes([]).isEmpty)
    }

    @Test func oldStopPressIsIgnoredAfterScopeChanges() throws {
        let w = World()
        w.island.show([work])
        let old = try #require(w.island.state)
        w.island.show([more])
        w.press(stop, old)
        #expect(w.pressed.isEmpty)
        w.press(stop)
        #expect(w.pressed == [.stopAll])
        // Also when Stop changes alongside an open question.
        w.island.show([ask(7), work])
        let oldAsk = try #require(w.island.state)
        w.island.show([ask(7), more])
        w.press(stop, oldAsk)
        #expect(w.pressed == [.stopAll])
    }
}
