@testable import AgentCore
import Foundation
import Testing

/// Answers in place of Claude: each request opens the next address, and `done` when there is none left. Nothing leaves the Mac.
private final class OpensThem: URLProtocol {
    nonisolated(unsafe) static var steps: [String] = [], sent: [String] = []
    static func reset(_ s: [String]) { (steps, sent) = (s, []) }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if let s = request.httpBodyStream {
            var d = Data(), part = [UInt8](repeating: 0, count: 65536)
            s.open()
            while case let n = s.read(&part, maxLength: part.count), n > 0 { d.append(contentsOf: part[..<n]) }
            Self.sent.append(String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/"))
        }
        let a = Self.steps.isEmpty ? nil : Self.steps.removeFirst(), input: [String: Any] = a.map { ["target": $0] } ?? ["success": true, "answer": "It is there."]
        let part = String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": String(decoding: try! JSONSerialization.data(withJSONObject: input), as: UTF8.self)]] as [String: Any]), as: UTF8.self)
        let s = [#"{"type":"message_start","message":{"usage":{"input_tokens":1000000}}}"#, #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"\#(a == nil ? "done" : "open")","input":{}}}"#, part, #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":0}}"#, #"{"type":"message_stop"}"#].map { "data: \($0)\n\n" }.joined()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["content-type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(s.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class Unreachable: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
}

/// What is thought about before the user has certainly finished their sentence.
@MainActor @Suite(.serialized) struct AheadTests {
    private func reply(_ s: String) -> Reply { var r = Reply(); r.stop = s; return r }
    private func session() -> (Session, PretendSafari) {
        let safari = PretendSafari { u in "<title>\(u.host() ?? "")</title><h1>This is \(u.host() ?? "")</h1><p>\(String(repeating: "Otters live in rivers. ", count: 30))</p>" }
        let f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
        return (Session(askedByUser: true, front: f, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only Safari here") }; return w }, ask: { _, _ in false }, login: { _, _, _ in true }), safari)
    }

    @Test func onlyTheVerySameTaskTakesItOver() async throws {
        let a = Ahead()
        var asked: [String] = []
        func begin(_ g: String, _ e: [String] = []) async throws { a.begin(g, earlier: e) { asked.append($0); return self.reply("first") }; try await Task.sleep(for: .milliseconds(20)) }
        try await begin("find a train to Lyon", ["open the news"])
        #expect(asked.count == 1 && asked[0].hasPrefix("Task: find a train to Lyon\n") && asked[0].contains("- open the news") && asked[0].hasSuffix("<window_now>\nNo window is open yet.\n</window_now>"))
        let b = try #require(a.take("find a train to Lyon", earlier: ["open the news"]))
        let said = await b.opening.value
        #expect(try await b.reply.value.stop == "first" && said == asked[0])
        #expect(a.take("find a train to Lyon", earlier: ["open the news"]) == nil, "only once")
        // Other words, or another task before it, and it is gone.
        for (g, e) in [("find a train to Lille", []), ("find a train to Lyon", ["open the news"])] as [(String, [String])] {
            try await begin("find a train to Lyon")
            #expect(a.take(g, earlier: e) == nil && a.take("find a train to Lyon", earlier: []) == nil)
        }
        try await begin("find a train to Lyon")
        try await begin("")
        #expect(a.take("find a train to Lyon", earlier: []) == nil && asked.count == 4)
        try await begin("find a train to Lyon")
        a.drop()
        #expect(a.take("find a train to Lyon", earlier: []) == nil)
    }
    /// Whatever drops it, the request behind it ends too.
    @Test func droppedMeansEnded() async throws {
        var ended = 0
        func begin(_ a: Ahead, _ g: String) async throws {
            a.begin(g, earlier: []) { _ in
                do { try await Task.sleep(for: .seconds(20)) } catch { ended += 1; throw error }
                return self.reply("too late")
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let a = Ahead(), wait = Duration.milliseconds(50)
        try await begin(a, "one"); try await begin(a, "two"); #expect(ended == 1, "another guess")
        #expect(a.take("three", earlier: []) == nil); try await Task.sleep(for: wait); #expect(ended == 2, "another task")
        try await begin(a, "four"); a.drop(); try await Task.sleep(for: wait); #expect(ended == 3, "Stop")
        a.take("", earlier: []).map { _ in Issue.record("nothing was begun") }
        try await begin(a, "five"); try await Task.sleep(for: .seconds(Ahead.lasts + 0.2)); #expect(ended == 4, "no task came")
        try await begin(a, "six")
        let b = try #require(a.take("six", earlier: []))
        a.drop(); try await Task.sleep(for: wait); #expect(ended == 4, "it belongs to the task now")
        b.reply.cancel()
    }
    /// Without internet a guess ends at once, and the task waits in its own way.
    @Test func aGuessWaitsForNothing() async throws {
        let claude = Claude(purse: Purse(limit: 1), answers: Unreachable.self, pace: 1), start = Date()
        await #expect(throws: (any Error).self) { try await claude.send(.haiku, system: "s", messages: [], isPatient: false) }
        #expect(-start.timeIntervalSinceNow < 1)
    }
    @Test func threeGuessesForASentence() async throws {
        let a = Ahead()
        var asked = 0
        for g in ["find", "find a", "find a train", "find a train to Lyon"] { a.begin(g, earlier: []) { _ in asked += 1; return self.reply("") }; try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked == 3 && a.take("find a train to Lyon", earlier: []) == nil)
        a.begin("the next one", earlier: []) { _ in asked += 1; return self.reply("") }
        #expect(a.take("the next one", earlier: []) != nil)
        // "Pause" comes in between, which takes none of them over.
        asked = 0
        for g in ["pa", "paus", "pause"] { a.begin(g, earlier: []) { _ in asked += 1; return self.reply("") }; try await Task.sleep(for: .milliseconds(10)) }
        a.drop()
        a.taskBegan()
        a.begin("find a train", earlier: []) { _ in asked += 1; return self.reply("") }
        #expect(a.take("find a train", earlier: []) != nil)
    }
    @Test func aFailedStepMustBeSeenBeforeDone() async throws {
        let goal = "close the tab", a = Ahead(), (s, safari) = session()
        OpensThem.reset([])
        a.begin(goal, earlier: []) { _ in
            Reply(blocks: [
                ["type": "tool_use", "id": "close", "name": "tabs", "input": ["do": "close"]],
                ["type": "tool_use", "id": "end", "name": "done", "input": ["success": true, "answer": "Closed."]]
            ], stop: "tool_use")
        }
        let claude = Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200)
        let o = await Agent(claude: claude, session: s, begun: a.take(goal, earlier: [])).run(goal)
        #expect(safari.pages.isEmpty && o.answer != "Closed." && o.steps == 2)
        #expect(OpensThem.sent.first?.contains("Safari has no open tab") == true)
        await s.close()
    }
    /// It saves the first request, and nothing is opened before the task is there.
    @Test func aTaskGoesOnFromIt() async throws {
        OpensThem.reset(["https://one.example/"])
        let purse = Purse(limit: 100), claude = Claude(purse: purse, answers: OpensThem.self, pace: 200), a = Ahead(), (s, safari) = session(), frame = Agent.frame(apps: false)
        a.begin("look at one.example", earlier: []) { try await claude.send(.haiku, system: frame.system, tools: frame.tools, messages: [["role": "user", "content": $0]]) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(OpensThem.sent.count == 1 && safari.pages.isEmpty && s.log.isEmpty)
        let o = await Agent(claude: claude, session: s, begun: a.take("look at one.example", earlier: [])).run("look at one.example")
        #expect(o.claimed == true && o.steps == 2 && OpensThem.sent.count == 2 && s.log == [#"open "https://one.example/" in front of the user"#], "\(s.log) \(o)")
        #expect(OpensThem.sent[1].contains("This is one.example") && OpensThem.sent[1].contains(#"Task: look at one.example\n"#))
        // It is paid for once, whether or not it is used.
        let spent = await purse.spent
        #expect(abs(spent - 0.5 - 2) < 1e-9, "\(spent)")
        await s.close()
    }
    /// They have gone on to another page since, and “this” is that one now.
    @Test func theGuessWasAboutAnotherPage() async throws {
        for (place, requests) in [("a page of two.example in Safari", 2), ("a page of one.example in Safari", 3)] {
            OpensThem.reset(["https://two.example/"])
            let claude = Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), a = Ahead(), (s, safari) = session()
            safari.add(URL(string: "https://two.example/start")!)
            a.begin("read this", earlier: [], place: { place }) { try await claude.send(.haiku, system: "s", messages: [["role": "user", "content": $0]]) }
            try await Task.sleep(for: .milliseconds(200))
            OpensThem.steps = ["https://two.example/"].filter { _ in requests == 3 }
            _ = await Agent(claude: claude, session: s, begun: a.take("read this", earlier: [])).run("read this")
            #expect(OpensThem.sent.count == requests && OpensThem.sent[0].contains("In front of the user: \(place).") && OpensThem.sent.last!.contains("In front of the user: a page of two.example in Safari."), "\(place): \(OpensThem.sent.count)")
            await s.close()
        }
    }
    /// Something new was said before it began, so the first thought is about the old wish.
    @Test func whatWasSaidSinceWins() async throws {
        OpensThem.reset(["https://one.example/", "https://two.example/"])
        let claude = Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), a = Ahead(), (s, _) = session()
        a.begin("look at one.example", earlier: []) { try await claude.send(.haiku, system: "s", messages: [["role": "user", "content": $0]]) }
        try await Task.sleep(for: .milliseconds(200))
        var news = ["no wait, two.example"]
        _ = await Agent(claude: claude, session: s, ear: .init(read: { defer { news = [] }; return news }), begun: a.take("look at one.example", earlier: [])).run("look at one.example")
        #expect(!s.log.contains { $0.contains("one.example/") } && s.log.contains(#"open "https://two.example/" in front of the user"#), "\(s.log)")
        await s.close()
    }
    @Test func aTaskThatKnowsWhereItBegins() async throws {
        OpensThem.reset([])
        let (s, safari) = session()
        let o = await Agent(claude: Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), session: s, begins: Start(search: "otters in rivers", page: nil)).run("where do otters live")
        #expect(o.claimed == true && o.steps == 1 && safari.pages.count == 1 && OpensThem.sent.count == 1 && OpensThem.sent[0].contains("www.google.com/search?udm=14&q=otters+in+rivers"), "\(o) \(OpensThem.sent)")
        await s.close()
        // One that is off limits isn't opened, and the model begins as usual.
        OpensThem.reset([])
        let (t, other) = session(), a = Ahead()
        a.begin("look at my balance", earlier: []) { _ in try await Task.sleep(for: .seconds(9)); return self.reply("a guess") }
        _ = await Agent(claude: Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), session: t, begun: a.take("look at my balance", earlier: []), begins: Start(search: nil, page: "https://www.paypal.com/")).run("look at my balance")
        // It is told so, and what was guessed without knowing that is dropped.
        #expect(other.pages.isEmpty && OpensThem.sent.count == 1 && OpensThem.sent[0].contains("No window is open yet.") && OpensThem.sent[0].contains("It was to begin with https://www.paypal.com/, but that didn't work: Not opened"), "\(OpensThem.sent)")
        await t.close()
    }
    /// "No wait, …" before it has begun: what it was to begin with was for the first words.
    @Test func notOnceTheyHaveSaidSomethingElse() async throws {
        for isAdded in [true, false] {
            OpensThem.reset([])
            let (s, safari) = session()
            var news = isAdded ? [] : ["no wait, otters instead"]
            _ = await Agent(claude: Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), session: s, ear: .init(hasNews: { !news.isEmpty }, read: { defer { news = [] }; return news }), begins: Start(search: "beavers", page: nil))
                .run("look up beavers" + (isAdded ? Agent.added + "no wait, otters instead" : ""))
            #expect(safari.pages.isEmpty && OpensThem.sent.count == 1 && OpensThem.sent[0].contains("otters instead"), "\(safari.log)")
            await s.close()
        }
    }
    /// Paused before the page came, and by the time it goes on they want something else, or have it in the background.
    @Test func notWhatTheyWantedBeforeAPause() async throws {
        for isMoved in [false, true] {
            OpensThem.reset([])
            let (_, safari) = session(), f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
            var isPaused = true, news: [String] = []
            let s = Session(askedByUser: true, front: f, check: { while isPaused { try await Task.sleep(for: .milliseconds(5)) } }, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only Safari here") }; return w }, ask: { _, _ in false }, login: { _, _, _ in true })
            let t = Task { await Agent(claude: Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), session: s, ear: .init(hasNews: { !news.isEmpty }, read: { defer { news = [] }; return news }, isMoved: { isMoved && !isPaused }), begins: Start(search: "beavers", page: nil)).run("look up beavers") }
            try await Task.sleep(for: .milliseconds(100))
            if !isMoved { news = ["never mind, search for otters"] }
            isPaused = false
            _ = await t.value
            #expect(safari.pages.isEmpty && !safari.log.contains { $0.contains("beavers") }, "\(safari.log)")
            await s.close()
        }
    }
    /// Stop after a task has taken the guess, and before it was asked for.
    @Test func aStopEndsWhatWasTaken() async throws {
        let a = Ahead(), (_, safari) = session(), f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
        var isCancelled = false
        a.begin("look up beavers", earlier: []) { _ in do { try await Task.sleep(for: .seconds(9)) } catch { isCancelled = true; throw error }; return self.reply("") }
        try await Task.sleep(for: .milliseconds(20))
        let s = Session(askedByUser: true, front: f, check: { try await Task.sleep(for: .seconds(9)) }, opener: { _ in throw Failure("nothing") }, ask: { _, _ in false }, login: { _, _, _ in true })
        let t = Task { await Agent(claude: Claude(purse: Purse(limit: 100), answers: OpensThem.self, pace: 200), session: s, begun: a.take("look up beavers", earlier: [])).run("look up beavers") }
        try await Task.sleep(for: .milliseconds(100))
        t.cancel()
        _ = await t.value
        try await Task.sleep(for: .milliseconds(20))
        #expect(isCancelled)
        await s.close()
    }
    @Test func whatATaskCanBeginWith() {
        #expect(Start(search: " C++ & otters in Malmö ", page: nil)?.address == "https://www.google.com/search?udm=14&q=C%2B%2B+%26+otters+in+Malm%C3%B6")
        #expect(Start(search: nil, page: "https://example.com/a?b=c")?.address == "https://example.com/a?b=c")
        for p in ["http://example.com/", "file:///etc/hosts", "example.com", "javascript:1", ""] { #expect(Start(search: nil, page: p) == nil, "\(p)") }
        #expect(Start(search: "", page: nil) == nil && Start(search: String(repeating: "a", count: 301), page: nil) == nil && Start(search: nil, page: nil) == nil)
    }
}
