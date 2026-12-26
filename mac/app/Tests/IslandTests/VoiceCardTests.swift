@testable import understudy
import AgentCore
import AppKit
import Testing

@MainActor @Suite struct VoiceCardTests {
    @Test func voiceProblemsExpireWithoutHidingTheCall() {
        _ = NSApplication.shared
        let at = Date(), call = Card(kind: .call, title: "Listening", text: "Microphone on", buttons: [.init(title: "End", tag: .hangUp)])
        var out = Out()
        let first = out.voiceProblem("Offline", at: at)
        #expect(first)
        #expect(out.arrange([], [], boxOpen: true, at: at).isEmpty)
        let cards = out.arrange([call], [], at: at)
        #expect(cards.contains(call) && cards.contains { $0.text == "Offline" })
        let repeatProblem = out.voiceProblem("Offline", at: at.addingTimeInterval(7))
        #expect(!repeatProblem)
        #expect(out.arrange([call], [], at: at.addingTimeInterval(10)) == [call])
        let ended = out.voiceProblem("Offline", ended: true, at: at.addingTimeInterval(10))
        #expect(ended)
        out.close()
        #expect(out.arrange([], [], at: at.addingTimeInterval(10)).isEmpty)
        let next = out.voiceProblem("The voice stopped.", at: at.addingTimeInterval(11))
        #expect(next)
        #expect(out.arrange([], [], at: at.addingTimeInterval(12)).first?.text == "The voice stopped.")
        #expect(out.arrange([], [], at: at.addingTimeInterval(22)).isEmpty)
    }
}
