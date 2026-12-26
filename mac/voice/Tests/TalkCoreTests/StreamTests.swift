import Foundation
import Synchronization
import Testing
@testable import TalkCore

private final class Responses: URLProtocol {
    static let replies = Mutex([(Int, String)]())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.replies.withLock { $0.isEmpty ? (401, "") : $0.removeFirst() }
        if status == -1 { return } // The connection never answers.
        if status == 0 { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct StreamRetryTests {
    private let good = #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello"}}"# + "\n\n"
    private let busy = #"data: {"type":"error","error":{"type":"overloaded_error"}}"# + "\n\n"
    private func ask(_ replies: [(Int, String)]) async -> ([Haiku.Part], Haiku.Failure?) {
        Responses.replies.withLock { $0 = replies }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Responses.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var parts: [Haiku.Part] = []
        do {
            for try await part in Haiku(session: session).stream(.sonnet, system: "", messages: []) { parts.append(part) }
            return (parts, nil)
        } catch { return (parts, error as? Haiku.Failure) }
    }

    @Test func aStalledRetryDoesNotKeepThemWaiting() async {
        let start = ContinuousClock.now
        let result = await ask([(529, ""), (-1, "")])
        #expect(result.1 == .tooBusy && Responses.replies.withLock { $0.isEmpty })
        #expect(ContinuousClock.now - start < .seconds(15)) // without a limit it is 20, and a busy machine takes its time
    }

    @Test func retriesOnlyBeforeTheFirstPart() async {
        for status in [429, 500, 503, 529, 0] {
            let result = await ask([(status, ""), (200, good)])
            #expect(result.0 == [.text("Hello")] && result.1 == nil, "status \(status)")
        }
        let twice = await ask([(529, ""), (503, ""), (200, good)])
        #expect(twice.1 == .tooBusy && Responses.replies.withLock { $0.count } == 1)
        let start = #"data: {"type":"content_block_start","content_block":{"type":"tool_use","name":"use_mac"}}"# + "\n\n"
        for part in [start, good] {
            let broken = await ask([(200, part + busy), (200, good)])
            #expect(broken.0.count == 1 && broken.1 == .tooBusy && Responses.replies.withLock { $0.count } == 1)
        }
        let refused = await ask([(401, ""), (200, good)])
        #expect(refused.1 == .badKey && Responses.replies.withLock { $0.count } == 1)
    }
}
