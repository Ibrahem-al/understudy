@testable import AgentCore
import Foundation
import Testing

@MainActor private func eventually(_ what: Comment, _ seconds: Double = 5, _ f: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if f() { return }; try? await Task.sleep(for: .milliseconds(10)) }
    Issue.record("never happened: \(what)")
}

/// Several tasks of the user's at once, all in front of them and all in one Safari, which a stand-in takes the place of.
@MainActor @Suite(.serialized) struct SceneTests {
    /// The desk, the scene and Safari, put together as the app does it. What a task does comes from the test instead of a model.
    @MainActor final class Stand {
        let safari = PretendSafari { u in "<title>Page of \(u.host()!)</title><a href='/login'>Log in</a><h1>Page of \(u.host()!)</h1><input aria-label=Note oninput='(window.notes||=[]).push(this.value)'><button onclick='window.count=(window.count||0)+1'>Add one</button>" }
        private(set) var desk: Desk!, scene: Scene!
        var does: [String: (Session, Int) async throws -> Void] = [:], ends: Set<String> = [], did: [String: Int] = [:], failed: [String: [String]] = [:]
        /// The way to a result that came to its end behind something else.
        var behind: [Int: @MainActor () async -> Bool] = [:]
        var isBusy = false, knowsPrivate = false
        init() {
            desk = Desk(file: nil) { [weak self] j, ask in await self?.work(j, ask) ?? .init(state: .stopped, answer: "") }
            desk.isFront = { _ in true }
            scene = Scene(desk: desk)
            safari.add(URL(string: "https://own.example/diary")!) // what the user has open, in window 7
        }
        private func work(_ j: Job, _ ask: @escaping Desk.Asking) async -> Desk.Finish {
            let grant = Front.Grant(), d = desk!
            let f = Front(safari: safari, knowsPrivate: knowsPrivate, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { site, isIn in try await d.ask(.yourTurn, who: "", "", site, for: j.id, until: isIn) }, sure: { try await d.ask(.approve, who: "", $0, $1, for: j.id) },
                          isBusy: { self.isBusy }, free: { while self.isBusy { try await d.gate(j.id); try await Task.sleep(for: .milliseconds(10)) } }, scene: scene, id: j.id)
            weak var me: Session?
            let s = Session(askedByUser: true, front: f, check: { try await d.gate(j.id) }, opener: { t in
                guard let w = try await f.surface(t) else { throw Failure("only Safari here") }
                return w
            }, ask: { try await ask(.approve, $0, $1) }, login: Front.login(grant: grant, isMeant: { me?.isMeant($0, $1) ?? false }, ask), asks: { grant.asks })
            s.wish = j.wish
            me = s
            defer { scene.left(j.id) }
            do {
                try await does[j.goal]!(s, j.id)
                let isThere = try await s.comeForward(always: false), again = s.again()
                await s.close()
                let isCovered = await scene.ended(j.id), isOpen = isThere && !isCovered
                if !isOpen { behind[j.id] = again?.bring }
                return .init(state: .done, answer: "", isOpen: isOpen)
            } catch {
                await s.close()
                _ = await scene.ended(j.id, isStopped: true)
                return .init(state: error is CancellationError ? .stopped : .failed, answer: "\(error)")
            }
        }
        /// A task that opens a page and works in it until the test ends it. It writes its own name there, so a step in another task's page would show.
        func works(_ name: String, at host: String? = nil, after wait: Double = 0) {
            does[name] = { [unowned self] s, id in
                if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
                let r = try await s.open("https://\(host ?? name + ".example")/note")
                #expect(!r.failed, "\(r.text)")
                while !ends.contains(name) {
                    let v = try await s.look().text
                    guard let field = Self.id(v, "Note"), let button = Self.id(v, "Add one") else { failed[name, default: []].append(v); try await Task.sleep(for: .milliseconds(20)); continue }
                    desk.step(id, true)
                    let r = try await s.act([Action(["do": "set", "id": field, "text": name]), Action(["do": "click", "id": button])])
                    desk.step(id, false)
                    if r.failed { failed[name, default: []].append(r.text) } else { did[name, default: 0] += 1 }
                }
            }
        }
        static func id(_ t: String, _ name: String) -> Int? {
            t.range(of: #"\[\d+ [a-z]+ ""# + name, options: .regularExpression).flatMap { Int(t[$0].dropFirst().prefix { $0.isNumber }) }
        }
        @discardableResult func add(_ s: String, with: Int? = nil) -> Int { desk.add(s, from: "You", byUser: true, with: with).id }
        func end(_ s: String) async { ends.insert(s); await eventually("\(s) is over") { desk.jobs.last { $0.goal == s }?.state.over == true } }
        /// Who has written into each page, and how often its button was pressed.
        func pages() async throws -> [(at: String, window: Int, by: Set<String>, count: Int)] {
            var all: [(at: String, window: Int, by: Set<String>, count: Int)] = []
            for p in safari.pages {
                let r = try await p.web.evaluateJavaScript("JSON.stringify({n:window.notes||[],c:window.count||0})") as! String, o = try JSONSerialization.jsonObject(with: Data(r.utf8)) as! [String: Any]
                all.append((p.address, p.window, Set(o["n"] as! [String]), o["c"] as! Int))
            }
            return all
        }
        var front: String? { safari.isInFront ? safari.pages.filter { $0.window == safari.front }.enumerated().first { $0.offset + 1 == safari.shown[safari.front] ?? 1 }?.element.address : nil }
        func n(_ s: String) -> Int { did[s, default: 0] }
    }

    // MARK: Who is in front

    /// Two things in one breath: both work at the same time, the first in front and the second behind it in the same window.
    @Test func twoInOneBreathWorkSideBySide() async throws {
        let s = Stand()
        s.works("alpha", after: 0.5) // the second one is ready first, and waits all the same
        s.works("beta")
        let a = s.add("alpha"), b = s.add("beta", with: a)
        await eventually("both work") { s.n("alpha") > 1 && s.n("beta") > 1 }
        #expect(Set(s.desk.atWork) == [a, b] && s.front == "https://alpha.example/note" && s.safari.pages.map(\.window) == [7, 8, 8], "\(s.safari.pages.map(\.address))")
        #expect(s.safari.pages.last?.address == "https://beta.example/note" && !s.safari.log.contains("show 8 2"))
        let before = s.n("beta")
        await s.end("alpha")
        #expect(s.desk.job(a)?.opened == true && s.behind[a] == nil)
        await eventually("the other goes on") { s.n("beta") > before + 1 }
        // They are looking at what the first one has found, so the second says that it is ready and stays where it is.
        await s.end("beta")
        #expect(s.front == "https://alpha.example/note" && s.desk.job(b)?.opened == nil && !s.safari.log.contains("show 8 2"))
        #expect(await s.behind[b]?() == true && s.front == "https://beta.example/note")
        #expect(s.failed.isEmpty && !s.safari.ran.contains { $0.contains("own.example") }, "\(s.failed)")
        for p in try await s.pages().dropFirst() { #expect(p.by.count == 1 && p.at.contains(p.by.first!) && p.count == s.n(p.by.first!), "\(p)") }
        #expect(try await s.pages()[0].by.isEmpty)
    }
    /// When they have gone somewhere else meanwhile, what comes last comes to them.
    @Test func theSecondComesForwardWhenTheyHaveLeftTheFirst() async throws {
        let s = Stand()
        s.works("alpha")
        s.works("beta")
        let a = s.add("alpha"), b = s.add("beta", with: a)
        await eventually("both work") { s.n("alpha") > 0 && s.n("beta") > 0 }
        await s.end("alpha")
        s.safari.front = 7
        await s.end("beta")
        #expect(s.front == "https://beta.example/note" && s.desk.job(b)?.opened == true && s.behind[b] == nil)
    }
    /// What they ask for next is in front at once, and what they asked for before goes on behind it.
    @Test func aNewRequestIsInFrontAtOnce() async throws {
        let s = Stand()
        for w in ["alpha", "beta", "gamma"] { s.works(w) }
        let a = s.add("alpha")
        await eventually("works") { s.n("alpha") > 1 }
        let b = s.add("beta")
        await eventually("in front") { s.front == "https://beta.example/note" && s.n("beta") > 0 }
        #expect(s.safari.pages.map(\.window) == [7, 8, 8])
        let before = s.n("alpha")
        await eventually("behind it") { s.n("alpha") > before + 1 }
        #expect(s.front == "https://beta.example/note" && s.desk.job(a)?.state == .working)
        // They have gone to a window of their own on another Space, so the next one opens there and not far away.
        (s.safari.front, s.safari.far) = (7, [8])
        s.add("gamma")
        await eventually("before them again") { s.front == "https://gamma.example/note" }
        #expect(s.safari.pages.last?.window == 9)
        await s.end("beta")
        await s.end("alpha")
        #expect(s.front == "https://gamma.example/note" && s.behind[a] != nil && s.behind[b] != nil, "nothing is taken away while a newer one works")
        await s.end("gamma")
        #expect(s.failed.isEmpty && s.front == "https://gamma.example/note", "\(s.failed)")
    }
    /// While they type, only what would get in their way waits.
    @Test func theirHandHoldsUpOnlyWhatIsInFront() async throws {
        let s = Stand()
        s.works("alpha")
        s.works("beta")
        let a = s.add("alpha")
        s.add("beta", with: a)
        await eventually("both work") { s.n("alpha") > 0 && s.n("beta") > 0 }
        s.isBusy = true
        try await Task.sleep(for: .milliseconds(700)) // what had begun is finished
        let (x, y) = (s.n("alpha"), s.n("beta"))
        await eventually("behind it goes on") { s.n("beta") > y + 1 }
        #expect(s.n("alpha") == x)
        s.isBusy = false
        await eventually("goes on by itself") { s.n("alpha") > x }
        s.desk.stopAll()
    }
    /// Stopping one, or a question of one, is nothing to the others.
    @Test func eachIsStoppedAndAskedAlone() async throws {
        let s = Stand()
        s.works("alpha")
        s.works("beta")
        s.does["asks"] = { t, id in _ = try await t.open("https://asks.example/note"); _ = try await s.desk.ask(.approve, who: "", "Send it?", "", for: id) }
        let a = s.add("alpha"), b = s.add("beta", with: a), c = s.add("asks", with: b)
        await eventually("asks") { s.desk.question?.job == c && s.n("alpha") > 0 && s.n("beta") > 0 }
        let (x, y) = (s.n("alpha"), s.n("beta"))
        await eventually("the others go on") { s.n("alpha") > x && s.n("beta") > y }
        #expect(s.desk.job(c)?.state == .asking)
        s.desk.stop(a)
        await eventually("one is over") { !s.desk.active.contains { $0.id == a } }
        let z = s.n("beta")
        await eventually("the other goes on") { s.n("beta") > z + 1 }
        #expect(s.desk.job(a)?.state == .stopped && s.desk.job(b)?.state == .working && s.desk.question?.job == c && s.safari.pages.count == 4, "its page stays with them")
        #expect(try await s.safari.pages[1].web.evaluateJavaScript("typeof window.__agent+sessionStorage.length") as? String == "undefined0")
        s.desk.answer(s.desk.question!.id, true)
        await eventually("goes on with the yes") { s.desk.job(c)?.state == .done }
        await s.end("beta")
        #expect(s.failed.isEmpty, "\(s.failed)")
    }

    // MARK: Each in its own page

    /// The user moves, opens and closes tabs all the time while two tasks work at the very same address, where they have the same page open themselves. No step
    /// may land anywhere but in the task's own page.
    @Test(arguments: [UInt64(3), 11, 29]) func noStepLandsInAnotherPage(_ seed: UInt64) async throws {
        var r = seed
        func random(_ n: Int) -> Int { r = r &* 6364136223846793005 &+ 1442695040888963407; return Int((r >> 33) % UInt64(n)) }
        let s = Stand(), at = URL(string: "https://same.example/note")!
        s.works("alpha", at: "same.example")
        s.works("beta", at: "same.example")
        let a = s.add("alpha")
        s.add("beta", with: a)
        await eventually("both work") { s.n("alpha") > 0 && s.n("beta") > 0 }
        let ours = s.safari.pages.suffix(2).map(\.web)
        s.safari.add(at, window: 8)
        for _ in 0..<40 {
            let row = s.safari.pages.indices.filter { s.safari.pages[$0].window == 8 }
            switch random(4) {
            case 0: s.safari.add(at, window: 8, at: random(row.count + 1))
            case 1: if let i = row.filter({ i in !ours.contains { $0 === s.safari.pages[i].web } }).first, row.count > 3 { s.safari.pages.remove(at: i) }
            default: s.safari.pages.swapAt(row[random(row.count)], row[random(row.count)])
            }
            try await Task.sleep(for: .milliseconds(20 + random(120)))
        }
        let (x, y) = (s.n("alpha"), s.n("beta"))
        await eventually("both still find their page") { s.n("alpha") > x && s.n("beta") > y }
        await s.end("alpha")
        await s.end("beta")
        var found: [String: Int] = [:]
        for (p, tab) in zip(try await s.pages(), s.safari.pages) {
            guard let name = p.by.first else { #expect(p.count == 0, "a tab of theirs"); continue }
            #expect(p.by.count == 1 && ours.contains { $0 === tab.web }, "\(p)")
            // A step that the page did although we were told it failed is no harm, but one that is missing went elsewhere.
            #expect(p.count >= s.n(name) && p.count <= s.n(name) + s.failed[name, default: []].count, "\(p) \(s.did) \(s.failed)")
            found[name] = p.count
        }
        #expect(found.count == 2, "\(found)")
    }
    /// The page that another task of theirs works with: that one waits, and looks again before it does anything.
    @Test func inOnePageOneAfterTheOther() async throws {
        let s = Stand()
        var isReady = false, text = ""
        s.does["alpha"] = { t, id in
            let v = try await t.open("https://alpha.example/note").text, field = try #require(Stand.id(v, "Note"))
            isReady = true
            while !s.ends.contains("beta") { try await Task.sleep(for: .milliseconds(10)) }
            text = try await t.act([Action(["do": "set", "id": field, "text": "alpha"])]).text
            _ = try await t.look()
            #expect(try await !t.act([Action(["do": "set", "id": field, "text": "alpha"])]).failed)
        }
        s.does["use this page and write beta"] = { t, id in
            let v = try await t.open("", tab: "")
            #expect(!v.failed && v.text.contains("Page of alpha.example"), "\(v.text)")
            #expect(try await !t.act([Action(["do": "set", "id": try #require(Stand.id(v.text, "Note")), "text": "beta"])]).failed)
            s.ends.insert("beta")
            try await Task.sleep(for: .milliseconds(300))
            #expect(text == "", "the other waits until this one is done")
        }
        let a = s.add("alpha")
        await eventually("open") { isReady }
        let b = s.add("use this page and write beta")
        await eventually("both done", 10) { s.desk.job(a)?.state == .done && s.desk.job(b)?.state == .done }
        #expect(text.contains("another task of the user's has worked in this tab"), "\(text)")
        #expect(s.safari.pages.count == 2)
        let last = try await s.safari.pages[1].web.evaluateJavaScript("notes.join()") as? String
        #expect(last == "beta,alpha")
    }
    /// "Open alpha and read this page" means what they had before them when they said it, and not what the first of the two has opened since.
    @Test func thisIsWhatTheyHadBeforeThem() async throws {
        let s = Stand()
        var text = ""
        s.works("alpha")
        s.does["read this page"] = { t, _ in
            await eventually("the other is in front") { s.front == "https://alpha.example/note" }
            text = try await t.open("", tab: "").text
        }
        let a = s.add("alpha")
        // It gets to its work only after the first one has opened its page.
        await eventually("in front") { s.front == "https://alpha.example/note" }
        let b = s.add("read this page", with: a)
        await eventually("read") { s.desk.job(b)?.state.over == true }
        #expect(text.contains("Page of own.example") && s.front == "https://alpha.example/note", "\(text)")
        // Said later, it is the one they have before them now.
        text = ""
        let c = s.add("read this page")
        await eventually("read") { s.desk.job(c)?.state.over == true }
        #expect(text.contains("Page of alpha.example"), "\(text)")
        s.desk.stopAll()
    }

    // MARK: The rules by themselves

    private func desk(_ n: Int) -> (Desk, Scene, [Int]) {
        let d = Desk(file: nil) { _, _ in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            return .init(state: .stopped, answer: "")
        }
        d.isFront = { _ in true }
        let first = d.add("a", from: "You", byUser: true).id
        return (d, Scene(desk: d), [first] + (1..<n).map { _ in d.add("b", from: "You", byUser: true, with: first).id })
    }
    @Test func whoMayComeToTheFront() {
        let (d, s, i) = desk(2), (a, b) = (i[0], i[1])
        defer { d.stopAll() }
        #expect(d.request(a) == d.request(b) && s.may(a, .open) && s.taken(for: b, .open) == a && s.may(b, .end) && s.may(b, .click))
        // Where the other one clicks with their cursor, nothing comes over it at its end either.
        s.worksInApp(a)
        #expect(s.taken(for: b, .end) == a && s.may(b, .click))
        // A newer one goes before both in everything.
        let c = d.add("c", from: "You", byUser: true).id
        for w in [Scene.Wish.open, .end, .click] { #expect(s.may(c, w) && s.taken(for: a, w) == c && s.taken(for: b, w) == c) }
        // One that they have paused holds nobody up.
        d.pause(c)
        #expect(s.may(a, .open) && s.may(b, .click))
    }
    /// What they look at stays until they have left it.
    @Test func aResultStaysBeforeThem() async {
        let (d, s, i) = desk(2), (a, b) = (i[0], i[1])
        defer { d.stopAll() }
        var isSeen = true, brought = 0
        s.shows(a, isSeen: { isSeen }, bring: { brought += 1; isSeen = true; return true })
        #expect(s.may(b, .end), "it is still at work")
        d.stop(a)
        await eventually("over") { !d.atWork.contains(a) }
        #expect(await !s.ended(a))
        #expect(s.taken(for: b, .end) == a && s.taken(for: b, .open) == a && s.may(b, .click))
        isSeen = false
        #expect(s.may(b, .end) && s.may(b, .open))
        // A task that needs the cursor covers it for as long as it takes, and gives it back.
        isSeen = true
        var other = true
        if let w = s.watched(by: b) { s.covers(w, b) } else { Issue.record("not watched") }
        s.shows(b, isSeen: { other }, bring: { true })
        isSeen = false
        #expect(await s.ended(b) && brought == 1 && s.shown?.id == a && s.shown?.isDone == true)
        // But not when they have gone on themselves meanwhile.
        s.covers(s.shown!, b)
        s.shows(b, isSeen: { other }, bring: { true })
        other = false
        #expect(await !s.ended(b) && brought == 1)
        let c = d.add("c", from: "You", byUser: true).id
        #expect(s.may(c, .open) && s.may(c, .end))
    }
    /// Where they are signing in for one task, no other one comes over it. A newer request does.
    /// "Open YouTube", and "Open page" on a result: looked at whether it came, in the window that is there for it, and not covered by what was asked for before.
    @Test func aPageThatTheyOnlyWantToSee() async throws {
        let safari = PretendSafari { "<title>\($0.host()!)</title>" }, d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }, scene = Scene(desk: d)
        d.isFront = { _ in true }
        safari.add(URL(string: "https://own.example/diary")!)
        func show(_ id: Int, _ s: String) async throws -> (isThere: Bool, way: Scene.Way) {
            try await Front(safari: safari, knowsPrivate: false, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, isBusy: { false }, scene: scene, id: id).show(URL(string: "https://" + s)!)
        }
        func task(_ s: String) -> Int { d.add(s, from: "You", byUser: true).id }
        func windows() -> [Int] { safari.pages.map(\.window) }
        let old = task("old"), a = task("a")
        #expect(try await show(a, "a.example").isThere && safari.front == 8 && windows() == [7, 8] && !safari.log.contains("run"), "without a script")
        // They have gone back to their own window. The next one is a tab in ours, and comes to the front.
        safari.front = 7
        let b = task("b"), page = try await show(b, "b.example")
        #expect(page.isThere && safari.front == 8 && windows() == [7, 8, 8] && safari.shown[8] == 2 && page.way.isSeen())
        // What was asked for before doesn't take it away while they look at it, and what is asked for now does.
        _ = await scene.ended(b)
        #expect(!scene.may(old, .end) && !scene.may(a, .open))
        // It didn't come: that is said.
        safari.misses = 9
        safari.sincePressed = 0
        let c = task("c"), lost = try await show(c, "c.example")
        #expect(!lost.isThere && !lost.way.isSeen())
        (safari.misses, safari.sincePressed) = (0, .infinity)
        #expect(await lost.way.bring() && lost.way.isSeen())
        // "Open page" on that one: newer than everything until now.
        scene.visits(c, lost.way)
        #expect(!scene.may(a, .end) && scene.may(task("newest"), .open))
        // On another Space it would drag them there.
        (safari.far, safari.front) = ([8], 7)
        #expect(try await show(task("e"), "e.example").isThere && windows().last == 9)
        d.stopAll()
    }
    /// They have closed a result. Its neighbour lies at its place by then, and that isn't what they want to open.
    @Test func aClosedResultIsNotItsNeighbour() async throws {
        let safari = PretendSafari { "<title>\($0.host()!)</title>" }, d = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }, scene = Scene(desk: d)
        d.isFront = { _ in true }
        defer { d.stopAll() }
        safari.add(URL(string: "https://own.example/diary")!)
        func show(_ s: String) async throws -> Scene.Way {
            try await Front(safari: safari, knowsPrivate: false, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, isBusy: { false }, scene: scene, id: d.add(s, from: "You", byUser: true).id).show(URL(string: "https://" + s)!).way
        }
        let a = try await show("a.example").bring, b = try await show("b.example").bring
        // At another place it is still the same page.
        safari.add(URL(string: "https://new.example/")!, window: 8, at: 0)
        #expect(await a() && safari.shown[8] == 2)
        safari.pages.remove(at: 2)
        safari.front = 7
        #expect(await !a() && safari.front == 7, "it isn't open any more, so the app opens it anew")
        #expect(await b() && safari.shown[8] == 2)
        // The same site, but another page.
        let first = try await show("find.example/?q=1").bring
        safari.pages.removeLast()
        safari.add(URL(string: "https://find.example/?q=2")!, window: 8)
        safari.front = 7
        #expect(await !first() && safari.front == 7)
        safari.pages.removeLast()
        // Opened by its short name, it is still the same one.
        safari.pages[2].address = "https://www.b.example/inbox"
        #expect(await b() && safari.shown[8] == 2)
        // One that has gone on by itself still comes back from behind something else, wherever that is.
        _ = try await show("b.example/mail")
        safari.pages[3].address = "https://b.example/inbox"
        safari.front = 7
        #expect(await scene.shown?.bring() == true && safari.front == 8)
    }
    @Test func nothingComesOverTheirSigningIn() async {
        let (d, s, i) = desk(2), (a, b) = (i[0], i[1])
        defer { d.stopAll() }
        s.shows(a, isSeen: { true }, bring: { true })
        let t = Task { try? await d.ask(.yourTurn, who: "", "", "a.example", for: a) }
        await eventually("asked") { d.question != nil }
        for w in [Scene.Wish.open, .end, .click] { #expect(s.taken(for: b, w) == a) }
        #expect(s.may(d.add("c", from: "You", byUser: true).id, .open))
        d.answer(d.question!.id, true)
        _ = await t.value
        #expect(d.atWork.contains(a))
    }
    /// The answer to a question puts the older task ahead for their app, and the newer request ahead at their cursor. Neither may wait for the other.
    @Test(arguments: [false, true]) func anAnswerNeverLocksTwoUp(_ hasTaken: Bool) async throws {
        let (d, s, i) = desk(1), a = i[0], key = "app Notes"
        defer { d.stopAll() }
        try await d.take(key, for: a)
        let q = Task { try? await d.ask(.approve, who: "", "Send it?", "", for: a) }
        await eventually("asked") { d.question != nil }
        let b = d.add("c", from: "You", byUser: true).id
        var bHas = false
        func second() -> Task<Void, Never> { Task { try? await d.take(key, for: b); bHas = true } }
        var w: Task<Void, Never>?
        if hasTaken { w = second(); await eventually("the newer one has it") { d.holder(key) == b } }
        d.answer(d.question!.id, true)
        _ = await q.value
        if !hasTaken { w = second() }
        // Between two steps the newer one gives way, as its own work would.
        let other = Task { await w?.value; while !Task.isCancelled { try? await d.gate(b); try? await Task.sleep(for: .milliseconds(10)) } }
        var isDone = false
        let first = Task { try? await d.gate(a); try? await d.takeHands(a) { s.taken(for: a, .click) }; isDone = true }
        await eventually("the first goes on") { isDone && d.holder(key) == a }
        #expect(d.giveHands(a))
        d.stop(a)
        await eventually("and then the other") { bHas && d.holder(key) == b }
        for t in [first, other] { t.cancel() }
    }
    /// "Show it first" in the middle of a step doesn't take the hands from that step.
    @Test func showingItLeavesTheHandsToTheStep() async throws {
        let (d, s, i) = desk(1), a = i[0], b = d.add("c", from: "You", byUser: true).id
        defer { d.stopAll() }
        let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: false, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, scene: s, id: a)
        try await d.takeHands(a)
        try await f.now {}
        #expect(d.hasHands(a) && !d.tryHands(b))
        d.giveHands(a)
        try await f.now { #expect(d.hasHands(a)) }
        #expect(!d.hasHands(a) && d.tryHands(b))
        d.giveHands(b)
        d.pause(b) // or the newer one would go first
        // It was shown first, and the step has begun meanwhile.
        try await f.now { try await f.hands(isNeeded: false); #expect(d.hasHands(a)) }
        #expect(d.hasHands(a))
    }
    /// One that they pause while it waits for the hands leaves them to the others.
    @Test func aPausedOneIsInNobodysWay() async throws {
        let (d, _, i) = desk(1), a = i[0], b = d.add("c", from: "You", byUser: true).id
        defer { d.stopAll() }
        try await d.takeHands(a)
        var got = false
        let w = Task { try? await d.takeHands(b); got = true }
        try await Task.sleep(for: .milliseconds(100))
        d.pause(b)
        try await Task.sleep(for: .milliseconds(100))
        d.giveHands(a)
        var isBack = false
        let again = Task { try? await d.takeHands(a); isBack = true }
        await eventually("the first has them again") { isBack }
        #expect(!got && d.giveHands(a))
        d.resume(b)
        await eventually("and then the other") { got }
        for t in [w, again] { t.cancel() }
    }
    /// One pair of hands: the newest first, nobody twice at once, and what waits for long says for whom.
    @Test func oneAtATimeAtTheirCursor() async throws {
        let (d, _, i) = desk(3)
        defer { d.stopAll() }
        try await d.takeHands(i[0])
        #expect(d.tryHands(i[0]) && !d.tryHands(i[1]))
        var got: [Int] = []
        // The third one first, although it was asked for last: in one breath they go in their order.
        let waits = [2, 1].map { n in Task { try? await d.takeHands(i[n]); got.append(n); try? await Task.sleep(for: .milliseconds(60)); d.giveHands(i[n]) } }
        try await Task.sleep(for: .milliseconds(100))
        #expect(got.isEmpty)
        #expect(d.giveHands(i[0]) && !d.giveHands(i[0]))
        for w in waits { await w.value }
        #expect(got == [1, 2])
        // Held up by a task that has to be over first.
        var blocks: Int? = i[0]
        let w = Task { try? await d.takeHands(i[1]) { blocks } }
        await eventually("says so") { d.job(i[1])?.why == "it goes on after “a”" && d.job(i[1])?.state == .waiting && d.isAside(i[1]) }
        blocks = nil
        await w.value
        #expect(d.job(i[1])?.state == .working && d.job(i[1])?.why == "" && !d.isAside(i[1]))
        // A question lets go of them, and the answer brings them back.
        let q = Task { try? await d.ask(.approve, who: "", "Send it?", "", for: i[1]) }
        await eventually("asked") { d.question != nil }
        #expect(d.tryHands(i[2]) && d.giveHands(i[2]))
        d.answer(d.question!.id, true)
        _ = await q.value
        #expect(!d.tryHands(i[2]) && d.tryHands(i[1]))
        // Stopped, it has nothing any more.
        d.stop(i[1])
        await eventually("free") { d.tryHands(i[2]) }
    }
}
