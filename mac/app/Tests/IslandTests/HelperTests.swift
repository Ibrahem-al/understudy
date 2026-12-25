@testable import understudy
import AgentCore
import Foundation
import Testing

/// The process that talks to Safari, with a small stand-in for the other half: it answers with its own number and what it was asked, and takes a second for "slow".
@MainActor @Suite struct SafariHelperTests {
    private func helper(_ log: URL) -> SafariHelper {
        SafariHelper(URL(fileURLWithPath: "/bin/sh"), ["-c", """
        while read -r l; do
          n=$(echo "$l" | sed 's/.*"n":\\([0-9]*\\).*/\\1/'); d=$(echo "$l" | sed 's/.*"do":"\\([a-z]*\\)".*/\\1/')
          case $d in slow) sleep 1;; die) exit 1;; esac
          echo "$d" >> "$0"; echo "{\\"n\\":$n,\\"did\\":\\"$d\\",\\"who\\":$$}"
        done
        """, log.path])
    }
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID()).txt") }

    /// Stopping one task must not take Safari away from the others.
    @Test func onlyTheStoppedOneEnds() async throws {
        let f = file(), h = helper(f)
        defer { try? FileManager.default.removeItem(at: f); h.stop() }
        let first = try await h.ask(["do": "one"])["who"] as? Int
        let slow = Task { try await h.ask(["do": "slow"]) }
        try await Task.sleep(for: .milliseconds(50))
        let other = Task { try await h.ask(["do": "two"]) }, waiting = Task { try await h.ask(["do": "never"]) }, last = Task { try await h.ask(["do": "three"]) }
        try await Task.sleep(for: .milliseconds(50))
        waiting.cancel()
        slow.cancel()
        await #expect(throws: CancellationError.self) { _ = try await slow.value }
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
        let two = try await other.value, three = try await last.value
        #expect(two["did"] as? String == "two" && three["did"] as? String == "three" && two["who"] as? Int != first && two["who"] as? Int == three["who"] as? Int, "a new one does what the others wanted")
        try await Task.sleep(for: .milliseconds(1200))
        #expect(try String(contentsOf: f, encoding: .utf8) == "one\ntwo\nthree\n", "what was stopped never happened")
    }
    @Test func oneThatDiesIsStartedAgain() async throws {
        let f = file(), h = helper(f)
        defer { try? FileManager.default.removeItem(at: f); h.stop() }
        let bad = Task { try await h.ask(["do": "die"]) }, good = Task { try await h.ask(["do": "one"]) }
        await #expect(throws: Failure.self) { _ = try await bad.value }
        #expect(try await good.value["did"] as? String == "one")
        h.stop()
        #expect(try await h.ask(["do": "two"])["did"] as? String == "two")
    }
}
