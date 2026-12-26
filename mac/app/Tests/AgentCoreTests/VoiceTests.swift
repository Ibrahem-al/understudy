@testable import AgentCore
import Foundation
import Security
import Testing

/// Talks to the voice socket as Talk Back would.
private final class Caller: @unchecked Sendable {
    let fd: Int32
    private var rest = Data()
    init(_ path: String) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un(), limit = timeval(tv_sec: 5, tv_usec: 0), on: Int32 = 1
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in for (i, c) in path.utf8.enumerated() { b[i] = c } }
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    func say(_ d: [String: Any]) { Wire.write(fd, try! JSONSerialization.data(withJSONObject: d) + [10]) }
    /// The next line, or nothing when the connection ended.
    func hear() async -> [String: Any] {
        nonisolated(unsafe) let r = await Task.detached { [self] () -> Data in
            var c = [UInt8](repeating: 0, count: 4096)
            while !rest.contains(10) { let n = read(fd, &c, c.count); guard n > 0 else { return Data() }; rest.append(contentsOf: c[0..<n]) }
            let end = rest.firstIndex(of: 10)!, line = Data(rest[rest.startIndex..<end])
            rest = Data(rest[(end + 1)...])
            return line
        }.value
        return (try? JSONSerialization.jsonObject(with: r)) as? [String: Any] ?? [:]
    }
    deinit { close(fd) }
}

@MainActor @Suite(.serialized) struct VoiceTests {
    private func path() -> String { "/tmp/us-v\(UInt32.random(in: 0...(.max))).sock" }

    @Test func playingOnlyReportsSoundWhenMediaIsAvailable() async throws {
        let p = path(), (_, line) = try line(p), c = Caller(p)
        defer { line.close() }
        line.can = ["front", "media"]
        line.isSilent = { false }
        c.say(["id": 1, "do": "playing"])
        #expect(await c.hear()["playing"] as? Bool == true)
        line.isSilent = { true }
        c.say(["id": 2, "do": "playing"])
        #expect(await c.hear()["playing"] as? Bool == false)
        line.can = []
        line.isSilent = { Issue.record("media is off"); return false }
        c.say(["id": 3, "do": "playing"])
        #expect(await c.hear()["playing"] as? Bool != true)
    }

    /// What the user has only probably said is no task, and nobody sees it.
    @Test func whatIsOnlyExpectedIsNoTask() async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "Done.") }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        var expected: [String] = [], came = 0
        line.maybe = { expected.append($0) }
        line.taskCame = { came += 1 }
        line.can = ["maybe", "start"]
        try line.open()
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        #expect(await (c.hear()["can"] as? [String])?.contains("maybe") == true)
        for g in ["Look up the train prices to Lyon. ", "", String(repeating: "a", count: 2001)] { c.say(["id": 2, "do": "maybe", "goal": g]); #expect(await c.hear()["ok"] as? Bool == true) }
        #expect(expected == ["Look up the train prices to Lyon.", "", ""] && desk.jobs.isEmpty && came == 0)
        c.say(["id": 3, "do": "task", "goal": "Look up the train prices to Lyon.", "search": "train prices Lyon"])
        let id = try #require(await c.hear()["task"] as? Int)
        #expect(line.starts[id] == Start(search: "train prices Lyon", page: nil) && desk.jobs.count == 1 && came == 1)
        // One for later hasn't begun, and their sentence is over all the same.
        c.say(["id": 4, "do": "task", "goal": "Look up the ferry times.", "later": true])
        #expect(await c.hear()["task"] as? Int != nil && came == 2)
        line.close()
    }

    /// "Use Claude when you talk" is off: nothing they say becomes a task, whatever the voice sends, and nothing is thought about ahead of time either.
    @Test func withClaudeOffNothingSaidIsDone() async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }
        var warmed = 0, expected: [String] = []
        let line = VoiceLine(desk: desk, path: p, warm: { warmed += 1 }) { _ in nil }
        line.maybe = { expected.append($0) }
        line.takesTasks = { false }
        try line.open()
        let c = Caller(p), typed = desk.add("find a hotel", from: "You", byUser: true).id
        for d in [["do": "warm"], ["do": "maybe", "goal": "play music on Spotify"], ["do": "status"]] { c.say(d); #expect(await c.hear()["error"] == nil, "\(d)") }
        for d in [["do": "task", "goal": "play music on Spotify"], ["do": "task", "goal": "close all tabs"], ["do": "tell", "task": typed, "text": "by the sea"], ["do": "resume"]] as [[String: Any]] { c.say(d); #expect(await c.hear()["error"] is String, "\(d)") }
        #expect(desk.jobs.map(\.id) == [typed] && desk.job(typed)?.added == nil && desk.job(typed)?.state == .working && warmed == 0 && expected == [""])
        line.close()
        desk.stopAll()
    }
    @Test func aSpokenTaskIsTheUsersAndOnlyTheScreenSaysYes() async throws {
        let p = path(), desk = Desk(file: nil) { j, ask in
            #expect(j.byUser)
            let yes = (try? await ask(.approve, "Delete the old report?", "presses “Delete”")) ?? false
            return .init(state: yes ? .done : .failed, answer: yes ? "Deleted." : "Not deleted.", page: "https://example.com/")
        }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        c.say(["id": 1, "do": "hello"])
        #expect(await c.hear()["version"] as? Int == 3)
        c.say(["id": 2, "do": "task", "goal": "Delete the old report"])
        let id = try #require(await c.hear()["task"] as? Int), q = await c.hear()
        #expect(q["event"] as? String == "question" && q["task"] as? Int == id && q["text"] as? String == "Delete the old report?" && q["kind"] as? String == "approve" && q["who"] as? String == "Understudy")
        for word in ["yes", "answer", "approve", "allow"] { c.say(["id": 3, "do": word, "task": id, "yes": true]); #expect((await c.hear()["error"] as? String)?.contains("on the screen only") == true) }
        #expect(desk.questions.count == 1)
        desk.answer(desk.questions[0].id, true)
        let answered = await c.hear()
        #expect(answered["event"] as? String == "answered" && answered["q"] as? Int == q["q"] as? Int && answered.count == 3, "it doesn't say how")
        let done = await c.hear()
        #expect(done["event"] as? String == "done" && done["state"] as? String == "done" && done["answer"] as? String == "Deleted." && done["page"] as? String == "https://example.com/")
        line.close()
        #expect(!FileManager.default.fileExists(atPath: p))
        #expect(await c.hear().isEmpty, "the connection ends with it")
    }

    private func line(_ p: String, patience: Double = 6) throws -> (Desk, VoiceLine) {
        let desk = Desk(file: nil) { j, _ in try? await Task.sleep(for: .seconds(j.goal == "slow" ? 30 : 0.1)); return .init(state: .done, answer: "ready") }, line = VoiceLine(desk: desk, path: p, patience: patience) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        return (desk, line)
    }
    /// Version 5: what works here, whose turn it is to sign in, and which switch is missing. One from before gets both as something to read out.
    @Test func whatTheVoiceHearsOfWorkInFront() async throws {
        for version in [5, 3] {
            let p = path(), desk = Desk(file: nil) { _, _ in try? await Task.sleep(for: .seconds(30)); return .init(state: .done, answer: "") }, line = VoiceLine(desk: desk, path: p) { _ in nil }
            var opened: [Int] = [], isThere = false
            line.can = ["front", "tabs"]
            line.openSwitch = { opened.append($0); return isThere }
            desk.changed = { line.update() }
            try line.open()
            let c = Caller(p)
            c.say(["id": 1, "do": "hello", "version": version])
            let hello = await c.hear()
            #expect(hello["version"] as? Int == 5 && hello["can"] as? [String] == ["front", "tabs", "spent", "answers"])
            c.say(["id": 2, "do": "task", "goal": "look it up in the background"])
            let t = await c.hear(), id = try #require(t["task"] as? Int)
            #expect(t["background"] as? Bool == true)
            func question(_ kind: Question.Kind, _ w: Switch? = nil) async throws -> [String: Any] {
                let a = Task { try await desk.ask(kind, who: "Understudy", "text", "example.edu", for: id, needs: w) }
                var q = await c.hear()
                while q["event"] as? String != "question" { q = await c.hear() }
                if w != nil {
                    c.say(["id": 4, "do": "settings", "q": q["q"]!])
                    #expect(await c.hear()["error"] != nil, "the page didn't come up, so nobody may say that it is open")
                    (opened, isThere) = ([], true)
                    c.say(["id": 5, "do": "settings", "q": q["q"]!])
                    #expect(await c.hear()["ok"] as? Bool == true && opened == [q["q"] as? Int])
                    #expect(desk.questions.count == 1, "that is no answer")
                } else {
                    c.say(["id": 5, "do": "settings", "q": q["q"]!])
                    #expect(await c.hear()["error"] != nil)
                }
                desk.answer(desk.questions[0].id, true)
                _ = try await a.value
                return q
            }
            let turn = try await question(.yourTurn), off = try await question(.turnOn, .javascript), site = try await question(.safariOnce)
            #expect(site["kind"] as? String == "login" && site["text"] as? String == (version == 5 ? "May I work on example.edu in your Safari?" : "text"))
            if version == 5 {
                #expect(turn["kind"] as? String == "signin" && turn["text"] as? String == "example.edu" && turn["detail"] as? String == "")
                #expect(off["kind"] as? String == "switch" && off["text"] as? String == "Allow JavaScript from Apple Events" && (off["detail"] as? String)?.contains("Developer") == true)
            } else {
                #expect(turn["kind"] as? String == "help" && (turn["text"] as? String)?.contains("sign in to example.edu") == true)
                #expect(off["kind"] as? String == "help" && (off["text"] as? String)?.contains("One switch is missing") == true)
            }
            desk.stopAll()
            line.close()
        }
    }

    /// "Go on" after something that was cut off, said as a task or meant for that one.
    @Test func goingOnByVoice() async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in .init(state: .failed, answer: "Not finished after 10 minutes.", isCut: true) }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        _ = await c.hear()
        let a = desk.add("find a train", from: "You", byUser: true).id
        func reply() async -> [String: Any] { var r = await c.hear(); while r["event"] != nil { r = await c.hear() }; return r }
        func cut(_ id: Int) async { for _ in 0..<300 where desk.lastCut != id { try? await Task.sleep(for: .milliseconds(10)) }; #expect(desk.lastCut == id) }
        await cut(a)
        c.say(["id": 2, "do": "task", "goal": "go on"])
        let b = try #require(await reply()["task"] as? Int)
        #expect(desk.job(b)?.goal == "find a train" && desk.job(b)?.follows == a && desk.job(b)?.spoken == true)
        await cut(b)
        c.say(["id": 3, "do": "status", "task": b])
        #expect((await reply()["tasks"] as? [[String: Any]])?.first?["cut"] as? Bool == true)
        c.say(["id": 4, "do": "resume", "task": b])
        let n = try #require((await reply()["tasks"] as? [Int])?.first)
        #expect(desk.job(n)?.follows == b)
        await cut(n)
        let first = desk.add("check the timetable", from: "You", byUser: true, isPaused: true)
        c.say(["id": 5, "do": "task", "goal": "go on", "after": first.id, "background": true])
        let next = try #require(await reply()["task"] as? Int)
        let j = try #require(desk.job(next))
        #expect(j.follows == n && j.after == first.id && j.background == true && j.started == nil)
        desk.stop(first.id)
        #expect(desk.job(next)?.state == .stopped && desk.lastCut == next, "it can still be gone on with")
        line.close()
    }

    /// "Which Sam?" "The second one." What was asked goes along as something that was done, and never as the user's words: a page may have written it.
    @Test func answeringWhatATaskHasAsked() async throws {
        var got: [Job] = []
        let p = path(), asks = "Which one do you mean, Sam Baker or Sam Bell?", desk = Desk(file: nil) { j, _ in
            got.append(j)
            if j.goal == "stay" { try? await Task.sleep(for: .seconds(60)); return .init(state: .stopped, answer: "") }
            if j.added == ["the long one"], j.answers == true { return .init(state: .failed, answer: "Not finished.", isCut: true, log: ["step of \(j.id)"]) }
            if j.added?.first == "the long one" { try? await Task.sleep(for: .milliseconds(100)) }
            return .init(state: j.added == nil ? .failed : .done, answer: j.added == nil ? asks : "Sent.", page: j.added == nil ? "https://a.example/chats" : nil, log: ["step of \(j.id)"], seen: ["a.example"], read: ["a.example"])
        }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        #expect((await c.hear()["can"] as? [String])?.contains("answers") == true)
        func reply(_ d: [String: Any]) async -> [String: Any] { c.say(d); var r = await c.hear(); while r["event"] != nil { r = await c.hear() }; return r }
        func over(_ id: Int) async { for _ in 0..<300 where desk.job(id)?.state.over != true { try? await Task.sleep(for: .milliseconds(10)) }; #expect(desk.job(id)?.state.over == true) }
        let a = try #require(await reply(["id": 2, "do": "task", "goal": "text Sam that I'm running late"])["task"] as? Int)
        await over(a)
        // Also "go on": it answers "Shall I go on?".
        for (n, said) in ["the second one", "go on"].enumerated() {
            let b = try #require(await reply(["id": 3 + n, "do": "task", "goal": said, "answers": a])["task"] as? Int), j = try #require(desk.job(b))
            #expect(b != a && j.wish == "text Sam that I'm running late\nLater the user added: \(said)" && j.spoken == true && j.follows == a)
            #expect(!j.wish.contains("Bell") && !j.title.contains("Bell"), "nothing that was asked is among the user's words")
            #expect(desk.past(b) == ["step of \(a)", "the last page was https://a.example/chats", Desk.ended(asks)])
            // What was read before is known, so it isn't told to another site unasked.
            #expect(desk.before(b).flatMap { $0.read ?? [] } == ["a.example"])
            await over(b)
        }
        // Once more, also when they say it later: with what it was the answer to.
        let done = try #require(desk.jobs.last), again = try #require(desk.again(done.id))
        #expect(again.wish == done.wish && desk.past(again.id).last == Desk.ended(asks))
        // The same when it was cut off after the answer and went on. That is no answer, also when they add something meanwhile.
        let long = try #require(desk.answer(a, "the long one"))
        await over(long.id)
        let further = try #require(desk.further(long.id))
        #expect(desk.tell(further.id, "and say hello"))
        #expect(try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(long)).answers == true, "also after a restart")
        #expect(further.answers == nil && desk.past(further.id) == desk.past(long.id) + ["step of \(long.id)"])
        await over(further.id)
        let anew = try #require(desk.again(further.id))
        #expect(anew.follows == a && desk.past(anew.id).last == Desk.ended(asks) && anew.added == ["the long one", "and say hello"])
        // One that isn't over, was stopped, isn't theirs or isn't there. Then nothing begins.
        let agents = desk.add("theirs", from: "Codex", byUser: false).id
        let stays = try #require(await reply(["id": 5, "do": "task", "goal": "stay"])["task"] as? Int)
        for id in [stays, agents, 99, -1] as [Any] + ["1"] { #expect(await reply(["id": 6, "do": "task", "goal": "the first one", "answers": id])["error"] != nil, "\(id)") }
        desk.stop(stays)
        await over(stays)
        let count = desk.jobs.count
        #expect(await reply(["id": 7, "do": "task", "goal": "the first one", "answers": stays])["error"] != nil && desk.jobs.count == count)
        desk.stopAll()
        line.close()
    }

    /// The key starts the call, what Talk Back says about it is shown, and typed tasks are part of it.
    @Test func aCallFromTheKeyToTheEnd() async throws {
        let p = path(), (desk, line) = try line(p), c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 3])
        let hello = await c.hear()
        #expect(hello["version"] as? Int == 3 && hello["listen"] == nil, "nobody has asked for a call")
        line.startCall()
        let listen = await c.hear(), n = try #require(listen["call"] as? Int)
        #expect(listen["event"] as? String == "listen" && line.call?.state == .starting)
        c.say(["id": 2, "do": "call", "call": n, "state": "listening", "heard": "find me\u{202E} a\nvideo"])
        #expect(await c.hear()["ok"] as? Bool == true)
        #expect(line.call?.state == .listening && line.call?.heard == "find me a video")
        c.say(["id": 3, "do": "call", "call": n - 1, "state": "off"])
        _ = await c.hear()
        #expect(line.call?.state == .listening, "a late word about the call before")
        let t = desk.add("typed", from: "You", byUser: true).id
        line.typed(t)
        let typed = await c.hear()
        #expect(typed["event"] as? String == "typed" && (typed["task"] as? [String: Any])?["task"] as? Int == t)
        var e = await c.hear()
        while e["event"] as? String == "started" || e["event"] as? String == "doing" { e = await c.hear() }
        #expect(e["event"] as? String == "done" && e["task"] as? Int == t && desk.job(t)?.spoken == nil, "typed stays typed")
        line.typed(desk.add("slow", from: "You", byUser: true).id)
        #expect(await c.hear()["event"] as? String == "typed")
        line.endCall()
        let hush = await c.hear()
        #expect(hush["event"] as? String == "hush" && hush["call"] as? Int == n && line.call == nil)
        desk.stopAll()
        c.say(["id": 4, "do": "call", "call": n, "state": "listening"])
        let late = [await c.hear(), await c.hear()]
        #expect(late.contains { $0["event"] as? String == "hush" && $0["call"] as? Int == n } && late.contains { $0["id"] as? Int == 4 }, "told again, and nothing about the typed task: the call is over")
        #expect(line.call == nil, "it can't begin one")
        line.startCall()
        let next = await c.hear()
        #expect(next["call"] as? Int == n + 1)
        c.say(["id": 5, "do": "call", "call": n + 1, "state": "off", "problem": "The microphone isn’t allowed."])
        _ = await c.hear()
        #expect(line.call == nil && line.problem == "The microphone isn’t allowed.")
        line.endCall()
        #expect(line.problem.isEmpty, "read and closed")
        // With the first letter they type the microphone goes off.
        line.typing()
        line.startCall()
        #expect(await c.hear()["call"] as? Int == n + 2)
        line.typing()
        line.typing()
        let off = await c.hear()
        #expect(off["event"] as? String == "hush" && off["call"] as? Int == n + 2 && line.call == nil)
        line.close()
    }
    /// Once it has the task the microphone is off, and only the key switches it on again.
    @Test func theMicrophoneRestsAfterATask() async throws {
        let p = path(), (desk, line) = try line(p), c = Caller(p)
        for g in ["go to Telorix", "x"] { desk.add(g, from: g == "x" ? "Codex" : "You", byUser: g != "x") }
        desk.tell(1, "in the background")
        c.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        let hello = await c.hear()
        #expect((hello["can"] as? [String])?.contains("rest") == true && hello["recent"] as? [String] == ["go to Telorix. in the background"], "nothing of an agent's")
        line.startCall()
        let n = try #require(await c.hear()["call"] as? Int)
        func say(_ s: String, _ n: Int, _ more: [String: Any] = [:]) async { c.say(["id": 5, "do": "call", "call": n, "state": s].merging(more) { x, _ in x }); while let h = Optional(await c.hear()), !h.isEmpty, h["id"] as? Int != 5 {} }
        await say("listening", n)
        await say("resting", n)
        #expect(line.call?.state == .resting && line.call?.isOpen == false)
        line.typing()
        await say("resting", n, ["said": "The page is open."])
        #expect(line.call?.said == "The page is open.")
        // The key: the same conversation under a new number.
        line.startCall()
        #expect(line.call?.number == n + 1 && line.call?.isOpen == true)
        let again = await c.hear()
        #expect(again["event"] as? String == "listen" && again["call"] as? Int == n + 1, "nothing was sent for typing with the microphone off")
        line.startCall()
        #expect(line.call?.number == n + 1, "it is on already")
        await say("listening", n + 1)
        await say("resting", n + 1)
        // Never by itself.
        c.say(["id": 6, "do": "call", "call": n + 1, "state": "listening"])
        let late = [await c.hear(), await c.hear()]
        #expect(late.contains { $0["event"] as? String == "hush" && $0["call"] as? Int == n + 1 } && line.call == nil && line.problem.isEmpty)
        line.startCall()
        _ = await c.hear()
        await say("resting", n + 2)
        await say("off", n + 2)
        #expect(line.call == nil && line.problem.isEmpty)
        line.close()
    }
    /// The key while it speaks: silence, and the call goes on. While it thinks, keep the wish and switch off the microphone.
    @Test func theKeyCutsItShort() async throws {
        let p = path(), (_, line) = try line(p), c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing", "quiet", "micOff"]])
        _ = await c.hear()
        #expect(!line.silence(), "there is no call")
        line.startCall()
        let n = try #require(await c.hear()["call"] as? Int)
        func say(_ s: String, _ n: Int) async { c.say(["id": 5, "do": "call", "call": n, "state": s]); while let h = Optional(await c.hear()), !h.isEmpty, h["id"] as? Int != 5 {} }
        #expect(!line.silence(), "it is still starting")
        await say("listening", n); #expect(!line.silence())
        for _ in 0..<2 {
            await say("speaking", n)
            #expect(line.silence())
            let quiet = await c.hear()
            #expect(quiet["event"] as? String == "quiet" && quiet["call"] as? Int == n && line.call?.isOpen == true)
            #expect(!line.silence(), "it goes on speaking all the same, so the key ends the call")
            await say("listening", n)
        }
        await say("thinking", n)
        try #require(line.silence())
        let event = await c.hear()
        #expect(event["event"] as? String == "micOff" && event["call"] as? Int == n && line.call?.number == n)
        await say("resting", n)
        #expect(!line.silence())
        line.close()
        let q = path(), (_, old) = try self.line(q), d = Caller(q)
        d.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        _ = await d.hear()
        old.startCall()
        let m = try #require(await d.hear()["call"] as? Int)
        d.say(["id": 5, "do": "call", "call": m, "state": "speaking"])
        _ = await d.hear()
        #expect(old.call?.state == .speaking && !old.silence())
        d.say(["id": 6, "do": "call", "call": m, "state": "thinking"])
        _ = await d.hear()
        try #require(old.silence())
        #expect(await d.hear()["event"] as? String == "typing")
        old.close()
    }
    /// What the voice itself costs counts for the user's limits, and they read why it has no answer while the call goes on.
    @Test func whatItCostsAndWhyItIsSilent() async throws {
        let p = path(), (_, line) = try line(p), c = Caller(p)
        var all: [Double] = []
        line.spent = { all.append($0) }
        c.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        #expect((await c.hear()["can"] as? [String]) == ["rest", "spent", "answers"])
        for (n, d) in [0.0004321, 0, -1, 40, Double.infinity].enumerated() where d.isFinite { c.say(["id": 10 + n, "do": "spent", "dollars": d]) }
        var good = 0
        for _ in 0..<4 { if await c.hear()["ok"] as? Bool == true { good += 1 } }
        #expect(good == 2 && all.count == 1 && abs(all[0] - 0.0004321) < 1e-9)
        // It hears once that a limit is used up, and that there is room again. A voice that comes later hears it at the start.
        for l in ["day", "day", nil, "month"] as [String?] { line.limit = l }
        for l in ["day", nil, "month"] as [String?] { let e = await c.hear(); #expect(e["event"] as? String == "limit" && e["reached"] as? String == l, "\(e)") }
        c.say(["id": 20, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        #expect(await c.hear()["limit"] as? String == "month")
        line.limit = nil
        _ = await c.hear()
        line.startCall()
        let n = try #require(await c.hear()["call"] as? Int)
        c.say(["id": 2, "do": "call", "call": n, "state": "listening", "problem": "There is no connection to the internet."])
        _ = await c.hear()
        #expect(line.call?.problem == "There is no connection to the internet." && line.call?.isOpen == true && line.problem.isEmpty)
        c.say(["id": 3, "do": "call", "call": n, "state": "listening", "heard": "and now"])
        _ = await c.hear()
        #expect(line.call?.problem == "")
        c.say(["id": 4, "do": "call", "call": n, "state": "off", "problem": "The credit is used up."])
        _ = await c.hear()
        #expect(line.call == nil && line.problem == "The credit is used up.")
        line.close()
    }
    /// The first letter switches the microphone off, and the result is said all the same.
    @Test func typingInTheMiddleOfACall() async throws {
        let p = path(), (desk, line) = try line(p)
        line.wake = { true }
        line.startCall()
        let n = try #require(line.call?.number)
        line.typing()
        line.typing()
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        #expect(await c.hear()["listen"] as? Bool == true)
        let typing = await c.hear()
        #expect(typing["event"] as? String == "typing" && typing["call"] as? Int == n, "they began while it was still starting")
        c.say(["id": 2, "do": "call", "call": n, "state": "resting"])
        #expect(await c.hear()["ok"] as? Bool == true && line.call?.isOpen == false)
        let j = desk.add("open the news", from: "You", byUser: true).id
        line.typed(j)
        #expect(await c.hear()["event"] as? String == "typed")
        line.startCall()
        #expect(await c.hear()["event"] as? String == "listen")
        c.say(["id": 3, "do": "call", "call": n + 1, "state": "listening"])
        _ = await c.hear()
        line.typing()
        let second = await c.hear()
        #expect(second["event"] as? String == "typing" && second["call"] as? Int == n + 1 && line.call != nil)
        line.endCall()
        #expect(await c.hear()["event"] as? String == "hush")
        line.close()
        // One that knows nothing of it isn't asked to listen any more.
        let q = path(), (_, old) = try self.line(q)
        old.wake = { true }
        old.startCall()
        old.typing()
        let d = Caller(q)
        d.say(["id": 1, "do": "hello", "version": 5])
        #expect(await d.hear()["listen"] == nil && old.call == nil && old.problem.isEmpty)
        old.close()
    }

    /// A typed correction to a task the call already follows ends waiting for typing without subscribing twice.
    @Test func typedEditToFollowedTaskEndsTypingWithoutDuplicate() async throws {
        let p = path()
        var finish = false
        let desk = Desk(file: nil) { _, _ in
            while !finish, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(state: .done, answer: "Direct flights found.")
        }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        defer { line.close(); desk.stopAll() }
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5, "can": ["rest", "typing"]])
        _ = await c.hear()
        line.startCall()
        let n = try #require(await c.hear()["call"] as? Int)
        c.say(["id": 2, "do": "call", "call": n, "state": "listening"])
        _ = await c.hear()
        c.say(["id": 3, "do": "task", "goal": "Search flights"])
        let id = try #require(await c.hear()["task"] as? Int)
        line.typing()
        #expect(await c.hear()["event"] as? String == "typing")
        c.say(["id": 4, "do": "call", "call": n, "state": "resting"])
        _ = await c.hear()
        #expect(desk.tell(id, "only direct flights"))
        line.typed(id)
        let typed = await c.hear()
        #expect(typed["event"] as? String == "typed" && (typed["task"] as? [String: Any])?["task"] as? Int == id, "\(typed)")
        finish = true
        let done = await c.hear()
        #expect(done["event"] as? String == "done" && done["task"] as? Int == id, "\(done)")
        c.say(["id": 5, "do": "status"])
        #expect(await c.hear()["id"] as? Int == 5, "done was sent only once")
    }
    /// Talk Back is started for it, and its hello gets the call. Without an answer the microphone is off again.
    @Test func aCallThatHasToWakeTalkBack() async throws {
        let p = path(), (_, line) = try line(p, patience: 0.6)
        var woken = 0
        line.startCall()
        #expect(line.call == nil && line.problem.contains("type"), "it isn't there")
        line.wake = { woken += 1; return true }
        line.startCall()
        #expect(woken == 1 && line.call != nil)
        var c: Caller? = Caller(p)
        c!.say(["id": 1, "do": "hello", "version": 3])
        let hello = await c!.hear()
        #expect(hello["listen"] as? Bool == true && hello["call"] as? Int == line.call?.number)
        let hush = await c!.hear() // it never says that it listens
        #expect(hush["event"] as? String == "hush" && line.call == nil && !line.problem.isEmpty)
        line.startCall()
        let n = await c!.hear()["call"] as? Int
        c!.say(["id": 2, "do": "call", "call": n ?? 0, "state": "listening"])
        _ = await c!.hear()
        #expect(line.call?.state == .listening)
        shutdown(c!.fd, SHUT_RDWR)
        for _ in 0..<100 where line.call != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(line.call == nil && line.problem.contains("stopped"), "nothing shows a microphone that is off")
        c = Caller(p)
        c!.say(["id": 1, "do": "hello"])
        _ = await c!.hear()
        line.startCall()
        #expect(line.call == nil, "version 2 knows no calls")
        line.close()
    }

    /// What the user asked to see is open already, so it isn't read out. Behind the button when they said so, until they say "open it".
    @Test func openPagesAndThoseInTheBackground() async throws {
        let p = path(), desk = Desk(file: nil) { j, _ in .init(state: .done, answer: "Found it.", page: "https://example.com/", isOpen: j.background != true) }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        var shown: [Int] = []
        desk.changed = { line.update() }
        line.show = { shown.append($0); desk.wasOpened($0); return true }
        try line.open()
        let c = Caller(p)
        func ended() async -> [String: Any] { while true { let e = await c.hear(); if e["event"] as? String == "done" || e.isEmpty { return e } } }
        c.say(["id": 1, "do": "task", "goal": "Find me a video about cats"])
        #expect(await ended()["opened"] as? Bool == true)
        c.say(["id": 2, "do": "task", "goal": "Find me a video about cats, in the background"])
        let e = await ended(), id = try #require(e["task"] as? Int)
        #expect(e["opened"] == nil && e["background"] as? Bool == true && e["page"] as? String == "https://example.com/")
        c.say(["id": 3, "do": "status", "task": id])
        #expect(((await c.hear()["tasks"] as? [[String: Any]])?.first)?["background"] as? Bool == true)
        c.say(["id": 4, "do": "open", "task": id])
        #expect(await c.hear()["ok"] as? Bool == true && shown == [id] && desk.job(id)?.opened == true)
        let theirs = desk.add("x", from: "Codex", byUser: false).id
        c.say(["id": 5, "do": "open", "task": theirs])
        #expect(await c.hear()["error"] != nil && shown == [id], "not an agent's")
        let turn = desk.askForScreen(who: "Codex", reason: "x", minutes: 1)
        desk.answer(turn.id, true)
        c.say(["id": 7, "do": "open", "task": id])
        var r = await c.hear()
        while r["event"] != nil { r = await c.hear() }
        #expect(r["error"] != nil && shown == [id], "not over an agent that uses the screen")
        desk.end(turn.id, "done")
        c.say(["id": 6, "do": "task", "goal": "Find cats", "background": true])
        #expect(await ended()["opened"] == nil)
        line.close()
    }

    /// "Open it": they hear that it's open only when it is, that it's on its way when that takes long, and later that it didn't come.
    @Test(arguments: [true, false]) func openIsSaidOnlyOfWhatIsOpen(comes: Bool) async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "Found it.", page: "https://example.com/") }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        var takes = 0.0
        line.show = { _ in try? await Task.sleep(for: .seconds(takes)); return comes }
        line.untilOpen = 0.2
        try line.open()
        let c = Caller(p), id = desk.add("Find me a video about cats", from: "You", byUser: true).id
        for _ in 0..<300 where desk.job(id)?.state != .done { try await Task.sleep(for: .milliseconds(10)) }
        c.say(["id": 1, "do": "open", "task": id])
        let r = await c.hear()
        #expect(r["id"] as? Int == 1 && r["pending"] == nil && (r["ok"] as? Bool == true) == comes && (r["error"] is String) == !comes, "\(r)")
        takes = 0.6
        c.say(["id": 2, "do": "open", "task": id])
        let slow = await c.hear()
        #expect(slow["id"] as? Int == 2 && slow["pending"] as? Bool == true && slow["error"] == nil, "\(slow)")
        if !comes { let e = await c.hear(); #expect(e["event"] as? String == "unopened" && e["task"] as? Int == id, "\(e)") }
        try await Task.sleep(for: .milliseconds(600))
        c.say(["id": 3, "do": "status"])
        #expect(await c.hear()["id"] as? Int == 3, "each is answered once")
        line.close()
    }

    @Test func stoppingLimitsAndComingBack() async throws {
        let p = path(), desk = Desk(file: nil) { j, _ in
            do { try await Task.sleep(for: .seconds(j.goal == "quick" ? 0.2 : 30)) } catch {}
            return .init(state: .done, answer: "ready")
        }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let agents = desk.add("an agent's", from: "Claude", byUser: false)
        var c: Caller? = Caller(p)
        for i in 0..<VoiceLine.most { c!.say(["id": i, "do": "task", "goal": "slow \(i)"]); #expect(await c!.hear()["task"] is Int) }
        c!.say(["do": "task", "goal": "one too many"])
        #expect((await c!.hear()["error"] as? String)?.contains("in line already") == true)
        c!.say(["do": "stop"])
        var heard: [[String: Any]] = []
        for _ in 0..<(VoiceLine.most * 2) where heard.last?["stopped"] == nil { heard.append(await c!.hear()) }
        #expect(heard.contains { ($0["stopped"] as? [Int])?.count == VoiceLine.most } && heard.filter { $0["state"] as? String == "stopped" }.count == VoiceLine.most && !heard.contains { $0["event"] as? String == "started" }, "\(heard)")
        #expect(desk.job(agents.id)?.state == .working, "only what was spoken is stopped")
        c!.say(["do": "task", "goal": ""])
        #expect(await c!.hear()["error"] is String)
        // Talk Back goes away in the middle, and hears the result when it is back.
        c!.say(["do": "task", "goal": "quick"])
        let id = await c!.hear()["task"] as? Int
        c = nil
        try await Task.sleep(for: .milliseconds(500))
        let again = Caller(p)
        again.say(["do": "hello"])
        let hello = await again.hear(), late = await again.hear()
        #expect((hello["tasks"] as? [[String: Any]])?.first?["task"] as? Int == id && late["event"] as? String == "done" && late["task"] as? Int == id)
        line.close()
        desk.stopAll()
    }

    @Test func talkingDuringATask() async throws {
        let p = path(), step = 40
        weak var d: Desk?
        var heard: [String] = [], finish = false
        let desk = Desk(file: nil) { j, _ in
            d?.doing(j.id, "opening example.com")
            while !finish { do { try await d?.gate(j.id) } catch { return .init(state: .stopped, answer: "") }; heard += d?.readNews(j.id) ?? []; try? await Task.sleep(for: .milliseconds(step)) }
            return .init(state: .done, answer: "ready")
        }
        d = desk
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        func ask(_ a: [String: Any]) async -> [String: Any] { c.say(a.merging(["id": 9]) { x, _ in x }); while true { let r = await c.hear(); if r["id"] != nil || r.isEmpty { return r } } }
        let typed = desk.add("typed", from: "You", byUser: true).id, theirs = desk.add("an agent's", from: "Codex", byUser: false).id
        let a = try #require(await ask(["do": "task", "goal": "find a hotel"])["task"] as? Int)
        let r = await ask(["do": "task", "goal": "and book it", "after": a]), b = try #require(r["task"] as? Int)
        #expect(r["state"] as? String == "waiting" && r["line"] as? Int == 1 && (r["why"] as? String)?.contains("find a hotel") == true)
        try await Task.sleep(for: .milliseconds(100))
        var all = try #require(await ask(["do": "status"])["tasks"] as? [[String: Any]])
        #expect(all.map { $0["task"] as? Int } == [typed, a, b] && all[1]["doing"] as? String == "opening example.com" && all[1]["spoken"] as? Bool == true && all[0]["spoken"] as? Bool == false && all[1]["seconds"] is Int)
        #expect(await ask(["do": "tell", "task": a, "text": "only by the sea"])["ok"] as? Bool == true)
        for _ in 0..<500 where heard.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(heard == ["only by the sea"], "it is told once")
        for word in ["status", "tell", "pause", "stop", "move"] { #expect(await ask(["do": word, "task": theirs, "text": "x", "line": 1])["error"] is String, "an agent's task is none of its business") }
        #expect(await ask(["do": "pause", "task": a])["tasks"] as? [Int] == [a] && desk.job(a)?.state == .paused)
        #expect(await ask(["do": "resume"])["tasks"] as? [Int] == [typed, a, b] && desk.job(a)?.state == .working)
        let e = try #require(await ask(["do": "task", "goal": "third", "with": a])["task"] as? Int)
        #expect(desk.waiting.map(\.id) == [b] && desk.job(e)?.state == .working, "at once, whatever is going on")
        for wrong in [["do": "move", "task": a, "line": 1], ["do": "tell", "text": "x"], ["do": "task", "goal": "x", "after": 999]] as [[String: Any]] { #expect(await ask(wrong)["error"] is String, "\(wrong)") }
        finish = true
        var events: [[String: Any]] = []
        while !events.contains(where: { $0["event"] as? String == "done" && $0["task"] as? Int == b }), events.count < 30, case let h = await c.hear(), !h.isEmpty { events.append(h) }
        #expect(events.contains { $0["event"] as? String == "started" && $0["task"] as? Int == b })
        #expect(events.contains { $0["event"] as? String == "done" && ($0["goal"] as? String)?.contains("only by the sea") == true })
        #expect(!events.contains { $0["task"] as? Int == typed || $0["task"] as? Int == theirs }, "it reads out only what was spoken")
        all = await ask(["do": "status"])["tasks"] as? [[String: Any]] ?? []
        #expect(all.contains { $0["task"] as? Int == a && $0["answer"] as? String == "ready" }, "and can still say how it ended")
        line.close()
        desk.stopAll()
    }

    /// They have typed a task, and then change it by voice: from then on it belongs to the call, and they hear how it ends. Of the other typed one they don't.
    @Test func aTypedTaskThatIsChangedByVoice() async throws {
        let p = path()
        var finish = false
        let desk = Desk(file: nil) { _, _ in while !finish, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }; return .init(state: .done, answer: "Which one, the blue or the green?") }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let id = desk.add("find a chair", from: "You", byUser: true).id, other = desk.add("find a lamp", from: "You", byUser: true).id, c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        #expect((await c.hear()["tasks"] as? [[String: Any]])?.count == 2)
        for n in [2, 3] { c.say(["id": n, "do": "tell", "task": id, "text": "only blue ones"]); #expect(await c.hear()["ok"] as? Bool == true) }
        finish = true
        let e = await c.hear()
        #expect(e["event"] as? String == "done" && e["task"] as? Int == id && (e["answer"] as? String)?.hasPrefix("Which one, the blue or the green?") == true, "\(e)")
        for _ in 0..<300 where desk.job(other)?.state != .done { try await Task.sleep(for: .milliseconds(10)) }
        c.say(["id": 4, "do": "status"])
        #expect(await c.hear()["id"] as? Int == 4, "told once, and nothing of the other one")
        line.close()
    }

    /// Starting a previously typed kept or paused task by voice subscribes it to the call without touching unrelated typed tasks.
    @Test func typedTasksStartedBySpokenGoAnnounceTheirEnd() async throws {
        let p = path()
        var finish: Set<Int> = []
        let desk = Desk(file: nil) { j, _ in
            while !finish.contains(j.id), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(state: .done, answer: "Done \(j.goal).")
        }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        defer { line.close(); desk.stopAll() }
        let kept = desk.add("Find train times", from: "You", byUser: true, later: true).id
        let running = desk.add("Check the weather", from: "You", byUser: true).id
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        _ = await c.hear()
        c.say(["id": 2, "do": "resume", "task": kept])
        #expect((await c.hear()["tasks"] as? [Int]) == [kept])
        finish.insert(running); finish.insert(kept)
        let done1 = await c.hear()
        #expect(done1["event"] as? String == "done" && done1["task"] as? Int == kept, "\(done1)")
        for _ in 0..<300 where desk.job(running)?.state != .done { try await Task.sleep(for: .milliseconds(10)) }
        c.say(["id": 3, "do": "status"])
        #expect(await c.hear()["id"] as? Int == 3, "running typed task was not subscribed")
        // Starting all kept tasks with later: true subscribes each of them once.
        let k1 = desk.add("Check flights", from: "You", byUser: true, later: true).id
        let k2 = desk.add("Check hotels", from: "You", byUser: true, later: true).id
        let other = desk.add("Open Notes", from: "You", byUser: true).id
        c.say(["id": 4, "do": "resume", "later": true])
        #expect((await c.hear()["tasks"] as? [Int]) == [k1, k2])
        finish.formUnion([k1, k2, other])
        var got: [Int] = []
        while got.count < 2 {
            let e = await c.hear()
            if e["event"] as? String == "done", let t = e["task"] as? Int { got.append(t) }
            else if e.isEmpty { break }
        }
        #expect(Set(got) == [k1, k2], "\(got)")
        for _ in 0..<300 where desk.job(other)?.state != .done { try await Task.sleep(for: .milliseconds(10)) }
        c.say(["id": 5, "do": "status"])
        #expect(await c.hear()["id"] as? Int == 5, "unrelated typed task stays silent")
    }

    /// Saying "Go on" right after a restart resumes a cut-off chain in order instead of only its last step.
    @Test func spokenGoOnAfterRelaunchKeepsChainOrder() async throws {
        let p = path(), file = FileManager.default.temporaryDirectory.appendingPathComponent("us-goon-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        func make() -> Desk { Desk(file: file) { _, _ in try? await Task.sleep(for: .seconds(5)); return .init(state: .stopped, answer: "Stopped.") } }
        let before = make()
        let a = before.add("Find and open the museum site", from: "You", byUser: true)
        _ = before.add("Close this tab", from: "You", byUser: true, after: a.id)
        before.shutDown()
        let desk = make(), line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        defer { line.close(); desk.stopAll() }
        let c = Caller(p)
        c.say(["id": 1, "do": "task", "goal": "Go on"])
        let r = await c.hear()
        let first = try #require(r["task"] as? Int)
        #expect(desk.job(first)?.goal == a.goal && desk.cutOff.isEmpty)
        #expect(desk.active.map(\.goal) == [a.goal])
        #expect(desk.waiting.map(\.goal) == ["Close this tab"] && desk.waiting.first?.after == first)
    }

    /// "Go on" for a chain, said or typed during a call: the voice hears when the second one begins, and how each of them ends, once.
    @Test(arguments: ["said", "meant", "typed"]) func aChainThatGoesOnBelongsToTheCall(_ how: String) async throws {
        let p = path()
        var isDown = true, finish = false
        let desk = Desk(file: nil) { j, _ in
            if isDown { return .init(state: .failed, answer: "No connection.", isCut: true) }
            while !finish, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(state: .done, answer: "Done \(j.goal).")
        }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        defer { line.close(); desk.stopAll() }
        let a = desk.add("Open the museum site", from: "You", byUser: true), b = desk.add("Find its opening hours", from: "You", byUser: true, after: a.id)
        for _ in 0..<300 where desk.job(b.id)?.state.over != true { try await Task.sleep(for: .milliseconds(10)) }
        isDown = false
        let c = Caller(p)
        c.say(["id": 1, "do": "hello", "version": 5])
        _ = await c.hear()
        let last = b.id
        if how == "typed" {
            line.startCall()
            _ = await c.hear()
            desk.typed("Go on"); line.typed(since: last)
        } else {
            c.say(how == "said" ? ["id": 3, "do": "task", "goal": "Go on"] : ["id": 3, "do": "resume", "task": b.id])
            let r = await c.hear()
            #expect(how == "said" ? r["task"] as? Int == last + 1 : r["tasks"] as? [Int] == [last + 1, last + 2], "\(r)")
        }
        #expect(desk.jobs.filter { $0.id > last }.map(\.goal) == ["Open the museum site", "Find its opening hours"])
        finish = true
        var got: [String] = []
        while !got.contains("done \(last + 2)"), got.count < 20, case let e = await c.hear(), !e.isEmpty { got.append("\(e["event"] ?? "?") \(e["task"] as? Int ?? (e["task"] as? [String: Any])?["task"] as? Int ?? 0)") }
        #expect(got.filter { $0.hasPrefix("done") } == ["done \(last + 1)", "done \(last + 2)"], "\(got)")
        #expect(got.filter { $0 == "started \(last + 2)" }.count == 1, "\(got)")
        #expect(got.contains("started \(last + 1)") == (how == "meant"), "it can't know of that one otherwise: \(got)")
        #expect(got.filter { $0.hasPrefix("typed") } == (how == "typed" ? ["typed \(last + 1)", "typed \(last + 2)"] : []), "\(got)")
    }

    /// "When both are finished, close all tabs": not while one of the two is still at it, and not at all when one of them didn't work.
    @Test func whatComesAfterSeveral() async throws {
        let p = path(), file = FileManager.default.temporaryDirectory.appendingPathComponent("us-\(UInt32.random(in: 0...(.max))).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var end: [Int: Job.State] = [:]
        let desk = Desk(file: file) { j, _ in while end[j.id] == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }; return .init(state: end[j.id] ?? .stopped, answer: "") }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        func ask(_ a: [String: Any]) async -> [String: Any] { c.say(a.merging(["id": 9]) { x, _ in x }); while true { let r = await c.hear(); if r["id"] != nil || r.isEmpty { return r } } }
        func over(_ id: Int, _ s: Job.State) async { end[id] = s; for _ in 0..<300 where desk.job(id)?.state.over != true { try? await Task.sleep(for: .milliseconds(10)) }; #expect(desk.job(id)?.state == s) }
        func task(_ goal: String, _ more: [String: Any] = [:]) async throws -> Int { try #require(await ask(["do": "task", "goal": goal].merging(more) { x, _ in x })["task"] as? Int) }
        for fails in [false, true] {
            let slow = try await task("find a flight"), quick = try await task("find a hotel"), last = try await task("close all tabs", ["after": [slow, quick]])
            #expect(desk.job(last)?.state == .waiting && desk.job(last)?.why.contains("find a flight") == true)
            let own = try await task("play music")
            #expect(desk.job(own)?.state == .working, "it waits for none of them")
            await over(quick, .done)
            #expect(desk.job(last)?.state == .waiting && desk.job(last)?.started == nil, "the other one is still at it")
            // It is still known after a start of the app what it waits for.
            #expect(try JSONDecoder().decode([Job].self, from: Data(contentsOf: file)).first { $0.id == last }?.firsts == [slow, quick])
            await over(slow, fails ? .failed : .done)
            if fails { #expect(desk.job(last)?.state == .stopped && desk.job(last)?.started == nil) } else { #expect(desk.job(last)?.state == .working); await over(last, .done) }
            await over(own, .done)
        }
        #expect(await ask(["do": "task", "goal": "x", "after": [1, 999]])["error"] is String)
        line.close()
        desk.stopAll()
    }

    /// What the voice hears when a task steps aside for a newer one, and what is kept for later.
    @Test func atOnceAndLater() async throws {
        let p = path()
        weak var d: Desk?
        var end: Set<Int> = []
        let desk = Desk(file: nil) { j, _ in
            do { try await d?.take("app Drawing", for: j.id); while !end.contains(j.id) { try await d?.gate(j.id); try await Task.sleep(for: .milliseconds(20)) } } catch { return .init(state: .stopped, answer: "") }
            return .init(state: .done, answer: "ready")
        }
        d = desk
        desk.isFront = { _ in true }
        let line = VoiceLine(desk: desk, path: p) { _ in nil }
        line.untilAside = 0.1
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        var events: [[String: Any]] = []
        func ask(_ a: [String: Any]) async -> [String: Any] { c.say(a.merging(["id": 9]) { x, _ in x }); while true { let r = await c.hear(); if r["id"] != nil || r.isEmpty { return r }; events.append(r) } }
        /// The next thing it says about this task, other than what it is doing.
        func next(_ id: Int, _ what: String) async { while !events.contains(where: { $0["event"] as? String == what && $0["task"] as? Int == id }), case let h = await c.hear(), !h.isEmpty { events.append(h) }; events.removeAll { $0["task"] as? Int == id } }
        let a = try #require(await ask(["do": "task", "goal": "find a hotel"])["task"] as? Int)
        await next(a, "started")
        let r = await ask(["do": "task", "goal": "open the news"]), b = try #require(r["task"] as? Int)
        #expect(r["state"] as? String == "working" && r["later"] == nil)
        await next(a, "paused")
        let l = await ask(["do": "task", "goal": "find a flight", "later": true]), k = try #require(l["task"] as? Int)
        #expect(l["later"] as? Bool == true && l["state"] as? String == "waiting" && (l["why"] as? String)?.contains("it comes after") == true)
        #expect(await ask(["do": "move", "task": k, "line": 1])["error"] == nil && desk.job(k)?.later == nil)
        await next(b, "paused")
        end = [k]
        await next(k, "done")
        end = [k, b]
        await next(b, "done")
        await next(a, "started")
        end = [k, b, a]
        await next(a, "done")
        // Nothing else is going on, so it waits for their go.
        let m = await ask(["do": "task", "goal": "write to Grace", "later": true]), n = try #require(m["task"] as? Int)
        #expect(m["state"] as? String == "paused" && m["later"] as? Bool == true)
        _ = await ask(["do": "resume"])
        #expect(desk.isKept(n), "\"go on\" isn't about that")
        end.insert(n)
        #expect(await ask(["do": "resume", "later": true])["tasks"] as? [Int] == [n])
        await next(n, "done")
        line.close()
        desk.stopAll()
    }

    /// Talk Back says that the pill needs the user, whoever asks.
    @Test func hearsOfEveryQuestionThePillShows() async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, line = VoiceLine(desk: desk, path: p) { _ in nil }
        desk.changed = { line.update() }
        try line.open()
        let c = Caller(p)
        c.say(["do": "hello"])
        _ = await c.hear()
        let t = desk.askForScreen(who: "Codex", reason: "Turn the camera", minutes: 1)
        let q = await c.hear()
        #expect(q["kind"] as? String == "screen" && q["who"] as? String == "Codex" && q["task"] == nil && q["q"] as? Int == t.id && q["text"] == nil && q["detail"] == nil, "an agent's words are only for the screen")
        let login = Task { try await desk.ask(.login, who: "Claude", "To read the issue", "github.com") }
        let one = await c.hear(), two = await c.hear()
        #expect(one["event"] as? String == "answered" && one["q"] as? Int == t.id && two["kind"] as? String == "login", "the pill shows that one first")
        desk.answer(two["q"] as! Int, true)
        #expect(try await login.value)
        _ = await c.hear(); _ = await c.hear() // that one is answered, and the screen's again
        for k in [Question.Kind.loginOnce, .signIn] { // both are about a login, for Talk Back
            let t = Task { try await desk.ask(k, who: "Understudy", "To read the mail", "google.com") }
            _ = await c.hear()
            let q = await c.hear()
            #expect(q["kind"] as? String == "login" && q["event"] as? String == "question")
            desk.answer(q["q"] as! Int, false)
            #expect(try await !t.value)
            _ = await c.hear(); _ = await c.hear()
        }
        line.close()
        desk.stopAll()
    }

    @Test func nobodyElseGetsIn() async throws {
        let p = path(), desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        nonisolated(unsafe) var first = true
        let line = VoiceLine(desk: desk, path: p) { fd in defer { first = false }; return first ? nil : Peer.refusal(fd, identifier: "dev.understudy.voice", testModes: true) }
        try line.open()
        let good = Caller(p)
        good.say(["do": "hello"])
        #expect(await good.hear()["version"] as? Int == 3)
        let bad = Caller(p) // this test program, which isn't Talk Back
        #expect((await bad.hear()["error"] as? String)?.hasPrefix("refused") == true)
        bad.say(["do": "task", "goal": "read my mail"])
        #expect(await bad.hear().isEmpty && desk.jobs.isEmpty)
        good.say(["do": "warm"])
        #expect(await good.hear()["ok"] as? Bool == true, "the real one keeps its place")
        #expect(Peer.arguments(getpid()) == CommandLine.arguments.count)
        #expect(Peer.hasTestFolder(in: Data([1, 0, 0, 0] + Array("/a/b\0\0b\0UNDERSTUDY_HOME=/tmp/x\0".utf8))) && !Peer.hasTestFolder(in: Data([2, 0, 0, 0] + Array("/a/b\0b\0X=1\0MY_UNDERSTUDY_HOME=/x\0".utf8))))
        line.close()
    }
}

/// The voice as Understudy starts it itself. Small shell programs stand in for it: file 3 is the connection.
@MainActor @Suite(.serialized) struct HelperTests {
    /// Says hello, then does as `listen` and `hush` say. The number of the call is the last word of what it reads.
    private static func voice(listen: String, hush: String) -> String {
        """
        echo '{"id":1,"do":"hello","version":4}' >&3
        while read -r l <&3; do
          n=$(echo "$l" | sed -E 's/.*"call":([0-9]+).*/\\1/')
          case "$l" in *'"listen"'*) \(listen);; *'"hush"'*) \(hush);; esac
        done
        """
    }
    private static let hears = #"echo "{\"id\":2,\"do\":\"call\",\"call\":$n,\"state\":\"listening\",\"heard\":\"find me\"}" >&3; echo "{\"do\":\"level\",\"call\":$n,\"level\":0.5}" >&3"#
    private static let ends = #"echo "{\"id\":3,\"do\":\"call\",\"call\":$n,\"state\":\"ending\"}" >&3"#
    private func start(_ script: String, checks: @escaping @Sendable (Helper) -> String? = { _ in nil }) -> (VoiceLine, () -> [Helper]) {
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, line = VoiceLine(desk: desk, path: "/tmp/none", checks: checks) { _ in "no" }
        var all: [Helper] = []
        line.start = { let h = try Helper("/bin/sh", ["-c", script], environment: Helper.environment()); all.append(h); return h }
        return (line, { all })
    }
    private func until(_ what: Comment, _ seconds: Double = 5, _ f: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if f() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        Issue.record("never happened: \(what)")
    }

    @Test func aCallWithTheVoiceItHasStarted() async {
        let (line, all) = start(Self.voice(listen: Self.hears, hush: Self.ends))
        var levels: [Double] = []
        line.levelChanged = { levels.append($0) }
        line.startCall()
        await until("it listens") { line.call?.state == .listening && line.call?.heard == "find me" }
        await until("it hears") { levels == [0.5] }
        line.endCall()
        #expect(line.call == nil)
        try? await Task.sleep(for: .seconds(2.4))
        #expect(all().count == 1 && all()[0].isRunning, "it said that the microphone is off, and waits for the next call")
        line.stays = 0.3
        line.startCall()
        await until("again") { line.call?.state == .listening }
        #expect(all().count == 1)
        line.endCall()
        await until("nobody needs it any more") { !all()[0].isRunning }
        line.startCall()
        await until("a new one") { line.call?.state == .listening && all().count == 2 }
        line.close()
        await until("it ends with this app's end of the line") { !all()[1].isRunning }
    }
    /// The microphone must not stay on because the voice hangs.
    @Test func aVoiceThatDoesntStopIsEnded() async {
        let (line, all) = start(Self.voice(listen: Self.hears, hush: "sleep 60 & wait"))
        line.mayTake = 0.4
        line.startCall()
        await until("it listens") { line.call?.state == .listening }
        line.endCall()
        await until("ended", 2) { !all()[0].isRunning }
        line.startCall()
        await until("the next one works") { line.call?.state == .listening && all().count == 2 }
        all().last?.kill()
        await until("said") { line.call == nil && line.problem.contains("stopped") }
    }
    @Test func aCallInTheMomentTheVoiceEnds() async {
        let (line, all) = start(Self.voice(listen: Self.hears, hush: Self.ends))
        line.startCall()
        await until("it listens") { line.call?.state == .listening }
        line.endCall()
        all()[0].kill()
        while all()[0].isRunning { usleep(1000) } // nothing else gets its turn meanwhile, so nobody knows yet that its line has ended
        line.startCall()
        await until("a new one takes the call") { line.call?.state == .listening && all().count == 2 }
        line.endCall()
        line.close()
    }
    /// Pressed three times before the voice has said a word: it never heard of the first call, and can't say that it is over.
    @Test func quickPressesWhileItStarts() async {
        let (line, all) = start("sleep 0.5\n" + Self.voice(listen: Self.hears, hush: Self.ends))
        line.mayTake = 0.7
        line.startCall()
        line.endCall()
        line.startCall()
        await until("it listens") { line.call?.state == .listening }
        try? await Task.sleep(for: .seconds(1))
        #expect(line.call?.state == .listening && all().count == 1 && all()[0].isRunning)
        line.endCall()
        line.close()
    }
    /// The same when they begin to type.
    @Test func aVoiceThatGoesOnListeningIsEnded() async {
        let (line, all) = start(Self.voice(listen: Self.hears, hush: Self.ends).replacingOccurrences(of: #""do":"hello""#, with: #""do":"hello","can":["rest","typing"]"#))
        line.mayTake = 0.4
        line.startCall()
        await until("it listens") { line.call?.state == .listening }
        line.typing()
        #expect(line.call != nil)
        await until("ended", 2) { !all()[0].isRunning && line.call == nil }
        line.close()
    }
    /// The program with the microphone is one that the voice starts, and it has a group of its own.
    @Test func whatTheVoiceHasStartedEndsWithIt() async throws {
        let h = try Helper("/usr/bin/perl", ["-e", "if (!($c = fork)) { setpgrp; if (!($d = fork)) { setpgrp; sleep 60; exit } open O, '>&=3'; syswrite O, \"$$ $d\\n\"; sleep 60; exit } sleep 60"], environment: Helper.environment())
        var b = [UInt8](repeating: 0, count: 100)
        let n = read(h.line, &b, b.count), pids = String(decoding: b[0..<max(n, 0)], as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        #expect(pids.count == 2)
        await until("each has a group of its own") { pids.allSatisfy { kill($0, 0) == 0 && getpgid($0) == $0 } } // it says its number before it has one
        h.kill()
        await until("all are gone") { !h.isRunning && pids.allSatisfy { kill($0, 0) != 0 } }
        close(h.line)
    }
    @Test func onlyTheRightProgramIsHeard() async throws {
        let (line, all) = start(Self.voice(listen: Self.hears, hush: Self.ends)) { Peer.refusal($0.line, identifier: "dev.understudy.voice", child: $0.pid) }
        line.startCall()
        await until("refused") { !line.problem.isEmpty && line.call == nil }
        await until("ended") { !all()[0].isRunning }
    }
    /// By the Apple team, or by the very certificate that was made on this Mac. Without either nobody is let in.
    @Test func whatTheOtherSignatureHasToBe() throws {
        let made = String(repeating: "ab", count: 20)
        #expect(Ids.requirement("a.b", team: nil, certificate: nil) == nil)
        #expect(Ids.requirement("a.b", team: "TEAM", certificate: nil) == "anchor apple generic and identifier \"a.b\" and certificate leaf[subject.OU] = \"TEAM\"")
        #expect(Ids.requirement("a.b", team: nil, certificate: made) == "identifier \"a.b\" and certificate leaf = H\"\(made)\"")
        for r in [Ids.requirement("a.b", team: "TEAM", certificate: nil), Ids.requirement("a.b", team: nil, certificate: made)] {
            var rule: SecRequirement?, code: SecStaticCode?
            #expect(try SecRequirementCreateWithString(#require(r) as CFString, [], &rule) == errSecSuccess)
            // A program of macOS's own: validly signed, and by neither.
            #expect(SecStaticCodeCreateWithPath(URL(fileURLWithPath: "/bin/ls") as CFURL, [], &code) == errSecSuccess)
            let ls = try #require(code)
            #expect(SecStaticCodeCheckValidity(ls, [], nil) == errSecSuccess && SecStaticCodeCheckValidity(ls, [], rule) != errSecSuccess)
        }
    }
    /// Nothing that this app has open or was started with gets into it.
    @Test func itGetsOnlyWhatItNeeds() async throws {
        setenv("US_SECRET", "x", 1)
        let h = try Helper("/bin/sh", ["-c", "for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 20 30; do [ -e /dev/fd/$i ] && echo $i >&3; done; env | cut -d= -f1 >&3"], environment: Helper.environment())
        var all = Data(), b = [UInt8](repeating: 0, count: 4096)
        while case let n = read(h.line, &b, b.count), n > 0 { all += b[0..<n] }
        close(h.line)
        let words = Set(String(decoding: all, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init))
        #expect(words.isSuperset(of: ["HOME", "PATH"]) && !words.contains("US_SECRET") && words.compactMap { Int($0) }.sorted() == [0, 1, 2, 3], "\(words)")
    }
}
