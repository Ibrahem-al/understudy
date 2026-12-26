@testable import understudy
@testable import AgentCore
import Foundation
import Testing

@MainActor @Suite struct VisitTests {
    @Test(.enabled(if: Home.test != nil)) func openingByVoiceDropsOnlyTheResultThatOpened() async throws {
        var page = Job(id: 1, goal: "Find a train", from: "You", byUser: true)
        (page.state, page.background, page.page) = (.done, true, "https://example.org/")
        var other = Job(id: 2, goal: "Find a bus", from: "You", byUser: true)
        (other.state, other.background) = (.done, true)
        let file = Home.file("tasks.json")
        let saved = [file, Home.file("settings.json"), Home.file("shown.txt")].map { ($0, try? Data(contentsOf: $0)) }
        defer {
            for (url, data) in saved {
                if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
        try JSONEncoder().encode([page, other]).write(to: file)
        let e = Engine()
        e.settings.voice = true
        e.settings.front = false
        e.listen()
        let voice = try #require(e.voice)
        defer { voice.close() }
        var out = Out()
        out.add(1); out.add(2)
        e.opened = { out.drop($0) }
        #expect(await !voice.show(2))
        #expect(out.results == [1, 2])
        #expect(await voice.show(1))
        #expect(e.desk.job(1)?.opened == true && out.results == [2])
    }
}
