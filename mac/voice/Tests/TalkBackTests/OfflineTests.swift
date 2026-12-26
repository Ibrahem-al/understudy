import Foundation
import Synchronization
import Testing
@testable import TalkCore
@testable import TalkBack

private final class Unavailable: URLProtocol {
    static let state = Mutex((busy: false, count: 0))
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let busy = Self.state.withLock { $0.count += 1; return $0.busy }
        if busy {
            let response = HTTPURLResponse(url: request.url!, statusCode: 529, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        } else { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
    }
}

@Suite(.serialized) struct OfflineTests {
    private func session(busy: Bool) -> URLSession {
        Unavailable.state.withLock { $0 = (busy, 0) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Unavailable.self]
        return URLSession(configuration: config)
    }

    @Test(arguments: [false, true]) func questionsGetLocalAnswersAndTasksGetAReason(busy: Bool) async throws {
        let s = session(busy: busy)
        defer { s.invalidateAndCancel() }
        let brain = Brain(localAnswer: { $0.contains("twelve") ? "Eighty four." : "Fifty four." })
        await brain.use(Haiku(session: s))
        func ask(_ question: String) async throws -> String {
            let said = Mutex("")
            try await brain.reply(to: question, history: [], errands: Errands()) { event in
                if case .text(let t) = event { said.withLock { $0 += t } }
                if case .order = event { Issue.record("started work") }
            }
            return said.withLock { $0 }
        }
        let first = try await ask("What is twelve times seven?")
        #expect(first.contains("Claude") && first.hasSuffix("Eighty four."))
        #expect(try await ask("What is nine times six?") == "Fifty four.")
        for _ in 0..<2 { #expect(try await ask("Look up train times.") == Brain.explain(busy ? .tooBusy : .offline)) }
    }
}

extension OfflineTests {
    @Test func theLimitCanBeReachedDuringTheWait() async throws {
        let s = session(busy: true)
        defer { s.invalidateAndCancel() }
        let brain = Brain(localAnswer: { _ in "Eighty four." })
        await brain.use(Haiku(session: s))
        let answer = Task { try await brain.reply(to: "What is twelve times seven?", history: []) { _ in } }
        for _ in 0..<100 where Unavailable.state.withLock({ $0.count == 0 }) { try await Task.sleep(for: .milliseconds(5)) }
        try #require(Unavailable.state.withLock { $0.count } == 1)
        await brain.limited("day")
        try await answer.value
        #expect(Unavailable.state.withLock { $0.count } == 1)
    }
}

private final class StreamStub: URLProtocol {
    static let body = Mutex(Data())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let data = Self.body.withLock { $0 }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    static func tools(_ calls: [(String, [String: Any])]) -> Data {
        var lines: [String] = []
        for (i, (name, input)) in calls.enumerated() {
            let json = String(decoding: try! JSONSerialization.data(withJSONObject: input), as: UTF8.self)
            let delta = String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "input_json_delta", "partial_json": json]), as: UTF8.self)
            lines.append("data: {\"type\":\"content_block_start\",\"index\":\(i),\"content_block\":{\"type\":\"tool_use\",\"id\":\"t\(i)\",\"name\":\"\(name)\",\"input\":{}}}")
            lines.append("data: {\"type\":\"content_block_delta\",\"index\":\(i),\"delta\":\(delta)}")
            lines.append("data: {\"type\":\"content_block_stop\",\"index\":\(i)}")
        }
        lines.append("data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"}}")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

@Suite(.serialized) struct BrainOrderTests {
    private func brain(_ calls: [(String, [String: Any])]) async -> (Brain, URLSession) {
        StreamStub.body.withLock { $0 = StreamStub.tools(calls) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StreamStub.self]
        let session = URLSession(configuration: config)
        let brain = Brain()
        await brain.use(Haiku(session: session))
        return (brain, session)
    }

    private func orders(for user: String, errands: Errands, calls: [(String, [String: Any])]) async throws -> [Brain.Errand] {
        let (b, s) = await brain(calls)
        defer { s.invalidateAndCancel() }
        let out = Mutex([Brain.Errand]())
        try await b.reply(to: user, history: [], errands: errands) { event in
            if case .order(let o) = event { out.withLock { $0.append(o) } }
        }
        return out.withLock { $0 }
    }

    @Test func doneWithEverythingWaitsForAllRunningTasks() async throws {
        var errands = Errands()
        errands.open = [.init(task: 31, goal: "Read the news", state: .working), .init(task: 32, goal: "Check the weather", state: .working)]
        let call: [(String, [String: Any])] = [("use_mac", ["goal": "Close all tabs", "name": "tabs", "after": 32])]
        for phrase in ["Close all tabs when you're done with everything.", "Close all tabs when you are finished with both.", "Close all tabs once you're done with all of them.", "Close all tabs when you're finished with them."] {
            let got = try await orders(for: phrase, errands: errands, calls: call)
            #expect(got == [.start("Close all tabs", name: "tabs", after: [31, 32])], "\(phrase): \(got)")
        }
        for phrase in ["Close all tabs when you're done with that.", "Close all tabs when you're done with it."] {
            let got = try await orders(for: phrase, errands: errands, calls: call)
            #expect(got == [.start("Close all tabs", name: "tabs", after: [32])], "\(phrase): \(got)")
        }
    }

    @Test func mixedKeptAndPausedResumesKeepTheirNumbers() async throws {
        func job(_ id: Int, _ goal: String, later: Bool = false) -> Understudy.Job {
            var j = Understudy.Job(task: id, goal: goal, state: .paused)
            if later { j.later = true }
            return j
        }
        let calls: [(String, [String: Any])] = [("resume_task", ["task": 1]), ("resume_task", ["task": 2])]
        var mixed = Errands()
        mixed.open = [job(1, "Find a hotel", later: true), job(2, "Find a train")]
        #expect(try await orders(for: "Start the hotel search and resume the train search.", errands: mixed, calls: calls) == [.resume(1), .resume(2)])

        var allKept = Errands()
        allKept.open = [job(1, "Find a hotel", later: true), job(2, "Find a train", later: true)]
        #expect(try await orders(for: "Start both tasks.", errands: allKept, calls: calls) == [.resume(nil)])

        var allPaused = Errands()
        allPaused.open = [job(1, "Find a hotel"), job(2, "Find a train")]
        #expect(try await orders(for: "Resume both tasks.", errands: allPaused, calls: calls) == [.resume(nil)])
    }
}
