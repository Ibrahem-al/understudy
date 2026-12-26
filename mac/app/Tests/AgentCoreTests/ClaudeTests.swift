@testable import AgentCore
import Foundation
import Testing

/// Answers in place of Claude, one after the other, and the last one again and again. Nothing leaves the Mac.
private final class PretendClaude: URLProtocol {
    enum Answer { case fails(URLError.Code), says(Int, String, [String: String] = [:]), breaks(String) }
    nonisolated(unsafe) static var answers: [Answer] = [], asked = 0, sent: [String] = []
    static func reset(_ a: [Answer]) { (answers, asked, sent) = (a, 0, []) }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.asked += 1
        if let s = request.httpBodyStream {
            var d = Data(), part = [UInt8](repeating: 0, count: 65536)
            s.open()
            while case let n = s.read(&part, maxLength: part.count), n > 0 { d.append(contentsOf: part[..<n]) }
            Self.sent.append(String(decoding: d, as: UTF8.self))
        }
        let a = Self.answers.count > 1 ? Self.answers.removeFirst() : Self.answers[0]
        func head(_ code: Int, _ h: [String: String] = [:]) { client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: h.merging(["content-type": "text/event-stream"]) { x, _ in x })!, cacheStoragePolicy: .notAllowed) }
        switch a {
        case .fails(let c): client?.urlProtocol(self, didFailWithError: URLError(c))
        case .says(let code, let s, let h): head(code, h); client?.urlProtocol(self, didLoad: Data(s.utf8)); client?.urlProtocolDidFinishLoading(self)
        case .breaks(let s): head(200); client?.urlProtocol(self, didLoad: Data(s.utf8)); Thread.sleep(forTimeInterval: 0.1); client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) // what has come is read first
        }
    }
}

/// What Claude sends, and what becomes of a task when that goes wrong on the way.
@Suite(.serialized) struct ClaudeTests {
    private static let start = #"data: {"type":"message_start","message":{"usage":{"input_tokens":1000000,"output_tokens":0}}}"# + "\n\n"
    private static func tool(_ input: String) -> String {
        #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"open","input":{}}}"# + "\n\n"
            + "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]] as [String: Any]), as: UTF8.self) + "\n\n"
    }
    private static let end = #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":1000000}}"# + "\n\n" + #"data: {"type":"message_stop"}"# + "\n\n"
    private static let good = start + tool(#"{"target":"example.com"}"#) + end
    private func ask(_ a: [PretendClaude.Answer], pace: Double = 200) async throws -> (reply: Reply, waits: [String], spent: Double) {
        PretendClaude.reset(a)
        let purse = Purse(limit: 100)
        var waits: [String] = []
        let r = try await Claude(purse: purse, answers: PretendClaude.self, pace: pace).send(.haiku, system: "s", messages: []) { waits.append($0.map { "\($0)" } ?? "on") }
        return (r, waits, await purse.spent)
    }
    private func problem(_ a: [PretendClaude.Answer], pace: Double = 200) async -> String { do { _ = try await ask(a, pace: pace); return "" } catch { return "\(error)" } }

    /// Asked before a key is saved, and when the user wants to know.
    @Test func whetherTheKeyWorks() async throws {
        func works(_ a: PretendClaude.Answer) async throws -> Bool { PretendClaude.reset([a]); return try await Claude(purse: Purse(limit: 0), answers: PretendClaude.self, pace: 1).isAccepted() }
        #expect(try await works(.says(200, "{}")))
        #expect(try await !works(.says(401, "{}")))
        // Neither yes nor no.
        for a in [PretendClaude.Answer.fails(.notConnectedToInternet), .says(529, "busy")] { await #expect(throws: (any Error).self) { try await works(a) } }
    }
    /// Where a pasted key is kept, with a Keychain made up here. `security` looks for `Ids.key` and must not come upon it, and one from before is still found.
    @Test func aPastedKeyHasAPlaceOfItsOwn() throws {
        var items: [[String]: Data] = [:], isLocked = false
        func at(_ q: CFDictionary) -> [String] { let d = q as! [CFString: Any]; return [d[kSecAttrService] as! String, d[kSecAttrAccount] as? String ?? ""] }
        let c = ApiKey.Chain(find: { q, out in
            guard let i = items.first(where: { k, _ in k[0] == at(q)[0] && ["", k[1]].contains(at(q)[1]) }) else { return errSecItemNotFound }
            if (q as! [CFString: Any])[kSecReturnData] != nil { if isLocked { return errSecAuthFailed }; out?.pointee = i.value as CFData }
            return errSecSuccess
        }, add: { q, _ in items[at(q)] = (q as! [CFString: Any])[kSecValueData] as? Data; return errSecSuccess }, change: { q, v in
            guard items[at(q)] != nil else { return errSecItemNotFound }
            items[at(q)] = (v as! [CFString: Any])[kSecValueData] as? Data
            return errSecSuccess
        }, remove: { q in items.removeValue(forKey: at(q)) == nil ? errSecItemNotFound : errSecSuccess })
        #expect(try ApiKey.load(c) == nil && !ApiKey.isThere(c) && ApiKey.service != Ids.key)
        // Put there by hand: it is there, and `security` reads it, not this app, for which macOS would ask.
        items[[Ids.key, "me"]] = Data("by hand".utf8)
        #expect(try ApiKey.load(c) == nil && ApiKey.isThere(c))
        // Pasted before this had a place of its own.
        items[[Ids.key, "anthropic-api-key"]] = Data("before".utf8)
        #expect(try ApiKey.load(c) == "before" && ApiKey.isThere(c))
        for k in ["new", "newer"] {
            try ApiKey.save(k, c)
            #expect(try ApiKey.load(c) == k && items == [[Ids.key, "me"]: Data("by hand".utf8), [ApiKey.service, "anthropic-api-key"]: Data(k.utf8)], "the one put there by hand stays")
        }
        isLocked = true
        #expect(throws: Failure.self) { try ApiKey.load(c) }
        (items, isLocked) = ([[ApiKey.service, "anthropic-api-key"]: Data("only".utf8)], false)
        #expect(ApiKey.isThere(c))
    }
    @Test func aLimitCanBeChanged() async throws {
        let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), p = Purse(file: f, month: 20, day: 2)
        defer { try? FileManager.default.removeItem(at: f) }
        await p.add(3)
        await #expect(throws: Failure.self) { try await p.check() }
        await p.limit(month: 20, day: 5)
        try await p.check()
        await p.limit(month: 2, day: 5)
        await #expect(throws: Failure.self) { try await p.check() }
    }
    @Test func aGoodAnswer() async throws {
        let (r, waits, spent) = try await ask([.says(200, Self.good)])
        #expect(r.stop == "tool_use" && (r.blocks.first?["input"] as? [String: Any])?["target"] as? String == "example.com" && waits.isEmpty && r.held == 0)
        // Long ones cost five times as much with Haiku.
        #expect(abs(spent - 3) < 1e-9 && abs(r.dollars - 3) < 1e-9 && PretendClaude.asked == 1, "\(spent)")
    }
    @Test func withoutInternetItWaits() async throws {
        // One that is over at once is nothing to talk about.
        #expect(try await ask([.fails(.networkConnectionLost), .says(200, Self.good)]).waits.isEmpty)
        let (r, waits, _) = try await ask([.fails(.notConnectedToInternet), .fails(.notConnectedToInternet), .fails(.timedOut), .says(200, Self.good)])
        #expect(r.stop == "tool_use" && waits == ["offline", "on"] && r.held > 0 && PretendClaude.asked == 4, "\(waits)")
        #expect(await problem([.fails(.notConnectedToInternet)], pace: 6000) == "there has been no internet for 15 minutes")
        // It breaks off in the middle. What was said until then costs something too.
        let half = try await ask([.breaks(Self.start + Self.tool(#"{"tar"#)), .says(200, Self.good)])
        #expect(half.reply.blocks.count == 1 && abs(half.spent - 3.5) < 1e-9, "\(half.spent)")
    }
    @Test func aBusyServerIsAskedAgain() async throws {
        let over = #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"# + "\n\n"
        let (r, waits, _) = try await ask([.says(529, "{}"), .says(200, Self.start + over), .says(429, "{}", ["retry-after": "2"]), .says(200, Self.good)])
        #expect(r.stop == "tool_use" && waits == ["busy", "on"], "\(waits)")
        #expect(await problem([.says(503, "")], pace: 3000) == "Claude has been too busy for some minutes")
    }
    @Test func aBrokenAnswerIsAskedForAgain() async throws {
        for bad in [Self.start + "data: {\"type\":\"conte\n\n", Self.start + Self.tool("{\"target\":"), Self.start + Self.tool("{\"target\":") + Self.end, ""] {
            let (r, waits, _) = try await ask([.says(200, bad), .says(200, Self.good)])
            #expect((r.blocks.first?["input"] as? [String: Any])?["target"] as? String == "example.com" && r.blocks.count == 1 && waits.isEmpty && PretendClaude.asked == 2)
        }
        #expect(await problem([.says(200, Self.start)]) == "Claude’s answers keep breaking off" && PretendClaude.asked == 4)
    }
    /// The user reads it, so nothing of what a server wrote is in it, and nothing is asked twice.
    @Test func aNoIsSaidInPlainWords() async throws {
        for (code, text, say) in [(400, #"{"error":{"message":"messages.3: bad"}}"#, "something went wrong at Claude (error 400)"), (400, "Your credit balance is too low", "the Claude credit is used up"), (429, "Your credit balance is too low", "the Claude credit is used up"),
                                  (401, "x", "Claude did not accept the key"), (400, "prompt is too long: 210000 tokens", "it has become too long for Claude. Give me the rest as a new task")] {
            #expect(await problem([.says(code, text)]) == say && PretendClaude.asked == 1)
        }
        let inside = await problem([.says(200, Self.start + #"data: {"type":"error","error":{"type":"invalid_request_error","message":"no {x}"}}"# + "\n\n")])
        #expect(inside == "something went wrong at Claude" && PretendClaude.asked == 1)
        #expect(await problem([.fails(.serverCertificateUntrusted)]) == "Claude can’t be reached over this network")
    }
    /// The time or the steps are used up, or Claude can't be asked: that is not the end of it, and what was done is told to the one that goes on.
    @MainActor @Test func whatIsCutOffCanGoOn() async throws {
        func run(_ a: [PretendClaude.Answer], limit: Double = 600, before: [String] = []) async -> Outcome {
            PretendClaude.reset(a)
            let s = Session(askedByUser: true, opener: { _ in throw Failure("no window") }, ask: { _, _ in false })
            before.forEach(s.note)
            return await Agent(claude: Claude(purse: Purse(limit: 1000), answers: PretendClaude.self, pace: 200), session: s, patience: 2).run("find a train to Lyon", limit: limit)
        }
        let late = await run([.says(200, Self.good)], limit: 0)
        #expect(late.isCut && late.claimed == nil && late.answer == "Not finished after a minute. I can go on from here." && PretendClaude.asked == 0)
        #expect(await run([.says(401, "x")]).isCut)
        let long = await run([.says(200, Self.start + #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"look","input":{}}}"# + "\n\n" + Self.end)])
        #expect(long.isCut && long.answer == "Not finished after 40 steps. I can go on from here.", "\(long.problem)")
        #expect(PretendClaude.sent.first?.contains("done_before") == false)
        _ = await run([.says(401, "x")], before: ["click \"Search\"", "the last page was https://trains.example/lyon"])
        #expect(PretendClaude.sent.first?.contains("This was worked on already") == true && PretendClaude.sent.first?.contains("trains.example") == true)
    }
    /// Where the usual model is overrun or declines, another one goes on with the same rules, once, and is told what was done. Not where it only fails.
    @MainActor @Test func anotherModelGoesOn() async throws {
        let no = PretendClaude.Answer.says(200, Self.start + #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":1}}"# + "\n\n" + #"data: {"type":"message_stop"}"# + "\n\n"), busy = PretendClaude.Answer.says(529, "{}", ["retry-after": "60"])
        let done = Self.call("done", #"{"success":true,"answer":"Fine."}"#), look = Self.call("look", "{}")
        func run(_ a: [PretendClaude.Answer], standIn: Model? = Agent.standIn) async -> (o: Outcome, models: [String]) {
            PretendClaude.reset(a)
            let s = Session(askedByUser: true, opener: { _ in throw Failure("no window") }, ask: { _, _ in false })
            let o = await Agent(claude: Claude(purse: Purse(limit: 1000), answers: PretendClaude.self, pace: 200), session: s, standIn: standIn).run("find a train to Lyon")
            return (o, PretendClaude.sent.map { $0.contains("claude-haiku") ? "haiku" : $0.contains("claude-sonnet") ? "sonnet" : "?" })
        }
        for a in [no, busy] {
            var r = await run([a, done])
            #expect(r.o.claimed == true && r.models == ["sonnet", "haiku"] && r.o.takeover != nil, "\(r)")
            r = await run([look, a, look, done])
            #expect(r.o.claimed == true && r.models == ["sonnet", "sonnet", "haiku", "haiku"] && PretendClaude.sent.last?.contains("Another assistant worked on this first") == true, "\(r)")
        }
        // The same rules, word for word.
        let rules = try PretendClaude.sent.map { try #require((JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["system"] as? [[String: Any]])[0]["text"] as? String }
        #expect(Set(rules).count == 1)
        var r = await run([no])
        #expect(r.o.claimed == nil && r.models == ["sonnet", "haiku"] && r.o.answer == "Claude doesn’t want to do that.", "\(r)")
        r = await run([no], standIn: nil)
        #expect(r.models == ["sonnet"] && r.o.answer == "Claude doesn’t want to do that.")
        r = await run([Self.call("done", #"{"success":false,"answer":"It isn't there."}"#)])
        #expect(r.o.claimed == false && r.models == ["sonnet"] && r.o.answer == "It isn't there.")
    }
    /// Without internet, or with Claude too busy, for longer than it waits: that can go on as well.
    @MainActor @Test func whatNeverGotAnAnswerCanGoOn() async throws {
        for (a, say) in [(.fails(.notConnectedToInternet), "there has been no internet for 15 minutes"), (.says(503, ""), "Claude has been too busy for some minutes")] as [(PretendClaude.Answer, String)] {
            PretendClaude.reset([a])
            let s = Session(askedByUser: true, opener: { _ in throw Failure("no window") }, ask: { _, _ in false })
            let o = await Agent(claude: Claude(purse: Purse(limit: 1000), answers: PretendClaude.self, pace: 6000), session: s, patience: 2).run("find a train to Lyon")
            #expect(o.isCut && o.problem == say, "\(o.problem)")
        }
    }
    private static func call(_ name: String, _ input: String) -> PretendClaude.Answer {
        .says(200, start + #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"\#(name)","input":{}}}"# + "\n\n"
            + "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": input]] as [String: Any]), as: UTF8.self) + "\n\n" + end)
    }
    /// The user says something new while a question of a step is open. The step isn't done, and the task goes on with what they said.
    @MainActor @Test func aQuestionTakenBackEndsNoTask() async throws {
        PretendClaude.reset([Self.call("media", #"{"do":"play"}"#), Self.call("done", #"{"success":true,"answer":"Fine."}"#)])
        let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, media: { _ in throw Withdrawn() }, turn: { _, _ in false }, sure: { _, _ in false })
        let s = Session(askedByUser: true, front: f, opener: { _ in throw Failure("no window") }, ask: { _, _ in false })
        let o = await Agent(claude: Claude(purse: Purse(limit: 1000), answers: PretendClaude.self, pace: 200), session: s, patience: 2).run("play some music and tell me when it plays")
        #expect(o.claimed == true && o.answer == "Fine." && PretendClaude.asked == 2, "\(o.problem) \(o.answer)")
        #expect(PretendClaude.sent.last?.contains("took the question back") == true)
    }
    /// A task that goes on has read something before. Showing a page would tell its site, just as opening it does, so it has to be opened, and that asks.
    @MainActor @Test func whatIsShownTellsNothingEither() async throws {
        for (read, isShown) in [(Set<String>(), true), (["mine.example"], false)] {
            PretendClaude.reset([Self.call("show", #"{"address":"https://paper.example/news?note=Ada"}"#), Self.call("done", #"{"success":true,"answer":"Fine."}"#)])
            var asked = 0
            let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, turn: { _, _ in false }, sure: { _, _ in false })
            let s = Session(askedByUser: true, front: f, opener: { _ in throw Failure("no window") }, ask: { _, _ in asked += 1; return false }, login: { _, _, _ in true }, known: .init(read: read, seen: read))
            let o = await Agent(claude: Claude(purse: Purse(limit: 1000), answers: PretendClaude.self, pace: 200), session: s, patience: 2).run("open the news")
            #expect((o.show != nil) == isShown && asked == 0, "\(o.answer) \(asked)")
            #expect(isShown || PretendClaude.sent.last?.contains("use open with its address") == true, "that way asks")
        }
    }
    @Test func stopEndsTheWaitingAtOnce() async throws {
        PretendClaude.reset([.fails(.notConnectedToInternet)])
        let c = Claude(purse: Purse(limit: 1), answers: PretendClaude.self, pace: 1), t = Task { try await c.send(.haiku, system: "s", messages: []) }
        try await Task.sleep(for: .milliseconds(800))
        let at = Date()
        t.cancel()
        await #expect(throws: CancellationError.self) { _ = try await t.value }
        #expect(at.timeIntervalSinceNow > -0.3)
    }
}
