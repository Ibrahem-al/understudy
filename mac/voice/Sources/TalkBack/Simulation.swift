import AVFoundation
import PhononTTS
import Synchronization
import TalkCore

/// Plays recorded speech into the real conversation code at normal speed, as a microphone would, and records what comes out.
///   TalkBack --simulate OUT_DIR AUDIO_DIR [latency,interrupt,mmhm,pause]
enum Simulation {
    /// Speakers that only keep time: sound plays from the moment it is queued, at 24 kHz.
    final class Tape: Loudspeaker {
        private struct State { var queue: [Float] = [], position = 0, played = 0, track: [Float] = [], volume: Float = 1, stops: [Double] = [], starts: [Double] = [], quiet = true }
        private let state = Mutex(State())
        func play(_ s: [Float]) { state.withLock { $0.queue += s } }
        func silence() { state.withLock { if $0.position < $0.queue.count { $0.stops.append(Double($0.track.count) / 24_000) }; $0.queue = []; $0.position = 0; $0.played = 0 } }
        func volume(_ v: Float) { state.withLock { $0.volume = v } }
        var played: Int { state.withLock { $0.played } }
        var stops: [Double] { state.withLock { $0.stops } }
        var starts: [Double] { state.withLock { $0.starts } }
        func track() -> [Float] { state.withLock { $0.track } }
        func advance(_ n: Int) {
            state.withLock { s in
                let k = min(n, s.queue.count - s.position)
                for i in 0..<n { s.track.append(i < k ? s.queue[s.position + i] * s.volume : 0) }
                if k > 0, s.quiet { s.starts.append(Double(s.track.count - n) / 24_000) }
                s.quiet = k == 0
                s.position += k; s.played += k
            }
        }
    }

    /// Memory of the app alone (not the helpers), in MB, now and at most since the last reset: before a call, during one of several people, and after.
    private static func memory(_ audio: URL) async throws {
        func size() -> String {
            var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
            _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
            return "\(i.phys_footprint >> 20) MB, at most \(i.ledger_phys_footprint_peak >> 20) MB"
        }
        func call() async throws {
            let phonon = try await Mouth.load(App.models()); print("voice loaded:", size())
            let ears = Ears(), brain = Brain(), tape = Tape(), mouth = Mouth(phonon, tape), talk = Conversation(ears: ears, brain: brain, mouth: mouth, speaker: tape) { _ in }
            try await mouth.use(voice: Settings.voice); try await ears.start(); await talk.start(); print("call started:", size())
            let f = try AVAudioFile(forReading: audio.appendingPathComponent("talks/room5.wav")), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: b); let a = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), began = Date()
            for i in stride(from: 0, to: a.count - 320, by: 320) {
                await talk.hear(Array(a[i..<i + 320])); tape.advance(480)
                let early = Double(i) / 16_000 - Date().timeIntervalSince(began); if early > 0 { try await Task.sleep(for: .seconds(early)) }
                if i % 160_000 == 0 { print("\(i / 16_000) s:", size()) }
            }
            await talk.stop(); await ears.stop(); print("call ended:", size())
        }
        func voiceOnly() async throws { let p = try await Mouth.load(App.models()); print("voice loaded:", size()); try await p.speak("Hello there, how are you today?") { _ in }; print("spoke:", size()) }
        print("before:", size()); try await voiceOnly(); malloc_zone_pressure_relief(nil, 0); print("voice let go:", size())
        try await voiceOnly(); malloc_zone_pressure_relief(nil, 0); print("voice let go again:", size())
        if CommandLine.arguments.contains("voice") { try await Task.sleep(for: .seconds(20)); return }
        try await call()
        for s in [1, 4] { try await Task.sleep(for: .seconds(s)); malloc_zone_pressure_relief(nil, 0); print("after \(s) s:", size()) }
    }

    @MainActor private static func link(_ c: Conversation) async -> UnderstudyLink? {
        guard let path = UnderstudyLink.socket else { print("no private Understudy for this test"); return nil }
        let l = UnderstudyLink(path) { n in print("Understudy:", n); Task { await c.heard(n) } }
        await c.use(TaskDesk(ask: { try await l.ask($0) }, warm: { Task { @MainActor in l.warm() } })); return l
    }

    static let cost = Mutex(0.0)
    static func run(_ args: [String]) async throws {
        let out = URL(fileURLWithPath: args[0]), audio = URL(fileURLWithPath: args[1]), groups = (args.count > 2 ? args[2] : "latency,interrupt,mmhm,pause").split(separator: ",").map(String.init)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if groups == ["memory"] { return try await memory(audio) }
        let t = Date(), phonon = try await Mouth.load(App.models()), ears = Ears(), brain = Brain()
        if args.contains("apple") { await ears.compareWithApple() }
        try await ears.start(); print("listening with", await ears.name)
        if let key = KeyStore.load(), !args.contains("offline") { let h = Haiku(key: key, spent: { d in Self.cost.withLock { $0 += d } }); try await h.connect(); await brain.use(h, closer: args.contains("closer")) }
        try await Mouth(phonon, Tape()).use(voice: Settings.voice)
        print(String(format: "ready in %.1f s", Date().timeIntervalSince(t)))
        func wav(_ n: String) throws -> [Float] {
            let f = try AVAudioFile(forReading: audio.appendingPathComponent(n + ".wav")), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: b); return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        }
        /// Where the voice in a clip starts and ends, in seconds.
        func span(_ a: [Float]) -> (Double, Double) {
            let loud = stride(from: 0, to: a.count - 160, by: 160).filter { i in a[i..<i + 160].reduce(0) { $0 + $1 * $1 } / 160 > 0.00012 }
            return (Double(loud.first ?? 0) / 16_000, Double((loud.last ?? 0) + 160) / 16_000)
        }

        final class Log: Sendable {
            let events = Mutex<[(Double, Conversation.Event)]>([]), resting = Mutex(false)
            func texts(_ pick: (Conversation.Event) -> String?) -> [String] { events.withLock { $0.compactMap { pick($0.1) } } }
        }
        final class Trial {
            let tape = Tape(), log = Log(), talk: Conversation, began = Date(); var fed = 0, user: [Float] = []
            init(_ ears: Ears, _ brain: Brain, _ phonon: Phonon, _ transcript: CallTranscript? = nil, answersAll: Bool = false) {
                let log = log, t0 = began
                talk = Conversation(ears: ears, brain: brain, mouth: Mouth(phonon, tape), speaker: tape, onlyWhenSpokenTo: { !answersAll }) { e in transcript?.note(e); if case .rest = e { log.resting.withLock { $0 = true }; transcript?.note(.resting) }; log.events.withLock { $0.append((Date().timeIntervalSince(t0), e)) } }
            }
            var time: Double { Double(fed) / 16_000 }
            func feed(_ a: [Float]) async throws {
                for i in stride(from: 0, to: a.count, by: 320) {
                    // A real room is never fully silent.
                    var f = Array(a[i..<min(i + 320, a.count)]); f += [Float](repeating: 0, count: 320 - f.count); for j in 0..<320 { f[j] += Float.random(in: -0.0008...0.0008) }
                    // With the microphone off, they press the key half a second before they go on.
                    if !CommandLine.arguments.contains(where: { $0.hasPrefix("elsewhere") || $0 == "staysoff" }), log.resting.withLock({ $0 }), a[i..<min(i + 8_000, a.count)].contains(where: { abs($0) > 0.03 }) { log.resting.withLock { $0 = false }; await talk.wake() }
                    user += f; if log.resting.withLock({ $0 }) { await talk.idle(0.02) } else { await talk.hear(f) }; tape.advance(480); fed += 320
                    let early = time - Date().timeIntervalSince(began); if early > 0 { try await Task.sleep(for: .seconds(early)) }
                }
            }
            func quiet(_ s: Double) async throws { try await feed([Float](repeating: 0, count: Int(s * 16_000))) }
            func until(_ max: Double, _ done: () -> Bool) async throws { let end = time + max; while !done(), time < end { try await quiet(0.1) } }
            var replies: [String] { log.texts { if case .agent(let t, _) = $0 { t } else { nil } } }
            var sources: [String] { log.texts { if case .agent(_, let s) = $0 { s?.rawValue ?? "?" } else { nil } } }
            var users: [String] { log.texts { if case .user(let t) = $0 { t } else { nil } } }
            func times(_ pick: (Conversation.Event) -> Bool) -> [Double] { log.events.withLock { $0.filter { pick($0.1) }.map { ($0.0 * 10).rounded() / 10 } } }
            /// When the microphone would have gone off.
            var over: Double? { log.events.withLock { $0.first { if case .goodbye = $0.1 { true } else { false } }?.0 } }
            var problems: [String] { log.texts { if case .problem(let t) = $0 { t } else { nil } } }
        }
        func save(_ name: String, _ tr: Trial, _ extra: [String: Any]) throws {
            var d = extra; d["id"] = name; d["heard"] = tr.users; d["reply"] = tr.replies; d["by"] = tr.sources; if !tr.problems.isEmpty { d["problems"] = tr.problems }
            let line = try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
            let file = out.appendingPathComponent("results.jsonl")
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(line); try h.close() } else { try line.write(to: file) }
            print(String(data: line, encoding: .utf8)!.prefix(420), terminator: line.count > 420 ? "\n" : "")
            // Left: the person. Right: the agent.
            let mic = tr.user, voice = tr.tape.track(), f = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 2)!, n = voice.count
            let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!; b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { b.floatChannelData![0][i] = mic[min(mic.count - 1, i * 2 / 3)]; b.floatChannelData![1][i] = voice[i] }
            try AVAudioFile(forWriting: out.appendingPathComponent(name + ".wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]).write(from: b)
        }
        func trial() async throws -> Trial { await ears.forget(); let t = Trial(ears, brain, phonon); await t.talk.start(); try await t.quiet(1.0); return t }
        func round(_ x: Double?) -> Any { x.map { (($0 * 1000).rounded() / 1000) as Any } ?? NSNull() }

        for g in groups {
            switch g {
            case "ears":         // hearing only: the words at three moments of each clip, and how long each reading took
                for n in ["q01", "q11", "long1", "long2", "long3", "cut1", "cut2", "cut3", "bc1", "bc2", "bc3", "half1a", "half1b", "half3a"] {
                    let a = try wav(n); await ears.hear([Float](repeating: 0, count: 8_000)); await ears.utteranceBegan(0); var said: [String] = [], from = 0
                    for part in [0.35, 0.8, Double(a.count) / 16_000 + 0.2] {
                        let to = Int(part * 16_000); await ears.hear((from..<max(from, to)).map { $0 < a.count ? a[$0] : 0 }); from = max(from, to)
                        let t = Date(), w = await ears.words(); said.append(String(format: "%@ (%.0f ms)", w, Date().timeIntervalSince(t) * 1000))
                    }
                    print(n, said.joined(separator: " | "))
                }
            case "human":        // real recordings, faster than real time: every clip in one go, then through the turn taking as in a call
                for kind in ["clean", "room"] {
                    var whole: [String: String] = [:], turnsText: [String: String] = [:], count: [String: Int] = [:]
                    let names = try FileManager.default.contentsOfDirectory(atPath: audio.appendingPathComponent(kind).path).filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.sorted()
                    for n in names {
                        let a = try wav(kind + "/" + n)
                        await ears.hear([Float](repeating: 0, count: 8_000)); await ears.utteranceBegan(0); await ears.hear(a); whole[n] = await ears.words(); await ears.forget()
                        var turns = TurnTaker(), voice = VoiceActivity(), said: [String] = [], todo: [TurnTaker.Action] = []
                        await ears.hear([Float](repeating: 0, count: 16_000))
                        for i in stride(from: 0, to: a.count - 320, by: 320) {
                            await ears.hear(Array(a[i..<i + 320])); let t = Double(i + 320) / 16_000
                            todo = turns.frame(voice: voice.isVoice(a[i..<i + 320]), at: t)
                            while !todo.isEmpty {
                                switch todo.removeFirst() {
                                case .began: await ears.utteranceBegan(0.1)
                                case .check: todo += turns.heard(await ears.words(), at: t)
                                case .commit(let x): said.append(x); await ears.forget()
                                case .dismissed: await ears.forget()
                                default: break
                                }
                            }
                        }
                        turnsText[n] = said.joined(separator: " "); count[n] = said.count
                    }
                    try JSONSerialization.data(withJSONObject: ["whole": whole, "turns": turnsText, "count": count], options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("human-\(kind).json"))
                    print(kind, "turns per clip:", names.map { String(count[$0]!) }.joined(separator: " "))
                }
            case "people":       // conversations of several people, faster than real time: when it would answer, and who said what
                let some = args.dropFirst(3).filter { $0.hasPrefix("chaos") || $0.hasPrefix("room") && $0 != "room" || $0.hasPrefix("loud") && $0 != "loud" }
                let names = !some.isEmpty ? Array(some) : args.contains("quick") ? ["room1", "loud1"] : ["room", "loud"].filter { args.contains($0) }.flatMap { k in (1...6).map { k + String($0) } }
                for n in names {
                    let a = try wav("talks/" + n) + [Float](repeating: 0, count: 16_000), ears = Ears(); try await ears.start()
                    let kept = Mutex<[String]>([]); await ears.record { l, d in kept.withLock { $0.append("00:00:00  " + (l.person == 0 ? "Someone" : "Person \(l.person)") + ": " + l.text + "\n") } }
                    var turns = TurnTaker(), voice = VoiceActivity(), gate = VoiceGate(), who = WhoTalks(), said: [[String: Any]] = [], slow: [Double] = [], noisy = 0
                    for i in stride(from: 0, to: a.count - 320, by: 320) {
                        who = await ears.hear(Array(a[i..<i + 320])); if i % 1_600 == 0 { await ears.caughtUp() }
                        let t = Double(i + 320) / 16_000, g = gate.judge(loud: voice.isVoice(a[i..<i + 320]), at: t, who); noisy += gate.noisy ? 1 : 0
                        var todo = turns.frame(voice: g.voice, at: t, since: g.since)
                        while !todo.isEmpty {
                            switch todo.removeFirst() {
                            case .began: await ears.utteranceBegan(gate.noisy ? who.talkingSince.map { t - Double($0) / 1000 } ?? 0.1 : 0.1)
                            case .check: todo += turns.heard(await ears.words(), at: t)
                            case .dismissed: await ears.forget()
                            case .commit(let x):
                                let s = Date(), lines = await ears.lines(await ears.span(), words: x); slow.append(Date().timeIntervalSince(s)); await ears.forget()
                                said.append(["t": t, "all": x, "lines": lines.map { ["person": $0.person, "text": $0.text] }])
                            default: break
                            }
                        }
                    }
                    let e = Date(); await ears.finish(); print(n, String(format: "rest of the transcript: %.2f s", Date().timeIntervalSince(e)))
                    try kept.withLock { $0.joined() }.write(to: out.appendingPathComponent("\(n).txt"), atomically: true, encoding: .utf8)
                    try JSONSerialization.data(withJSONObject: ["said": said, "people": who.people.count, "noisy": Double(noisy) * 320 / Double(a.count), "slow": slow], options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("people-\(n).json"))
                    print(n, "answers", said.count, "people", who.people.count, String(format: "noisy %.0f%%, sorting out who said what: %.2f s at most", Double(noisy) * 32000 / Double(a.count), slow.max() ?? 0)); await ears.stop()
                }
            case "call", "group":        // call: saved calls, by name. group: a conversation of several people as a real call, at normal speed, with its transcript
                for n in args.dropFirst(3).filter({ g == "call" && !["offline", "end", "everything", "tasks", "late"].contains($0) && !$0.hasPrefix("elsewhere") || $0.hasPrefix("room") || $0.hasPrefix("loud") || $0.hasPrefix("chaos") || $0.hasPrefix("spoken") || $0.hasPrefix("file") || $0.hasPrefix("task") && $0 != "tasks" }) {
                    let t = CallTranscript(folder: out, wanted: { true }, trouble: { print($0) }), e = Ears(); try await e.start()
                    let tr = Trial(e, brain, phonon, t, answersAll: args.contains("everything")), tape = CallSound(beside: t.file, wanted: { true }, trouble: { print($0) }), a = try wav((g == "call" ? "" : "talks/") + n); await tr.talk.start()
                    // "tasks": spoken tasks go to a private copy of Understudy. Without `UNDERSTUDY_HOME` there is no socket for a test.
                    if args.contains("late") { await brain.takes(8) }        // every answer from Haiku comes eight seconds late
                    let line = args.contains("tasks") ? await link(tr.talk) : nil
                    // "elsewhere20": 20 s after the start they begin to dictate in another app.
                    if let s = args.first(where: { $0.hasPrefix("elsewhere") }).flatMap({ Double($0.dropFirst(9)) }) { Task { [talk = tr.talk] in try? await Task.sleep(for: .seconds(s)); await talk.talkingElsewhere() } }
                    tape.add(a); tape.end(); try await tr.feed(a); if !args.contains("end") { try await tr.quiet(8) }; let end = Date(); await tr.talk.stop(); await line?.close(); let took = Date().timeIntervalSince(end)
                    try save("group_\(n)", tr, ["quiet_at": tr.times { if case .notMeant = $0 { true } else { false } }, "spoke_at": tr.times { if case .answered = $0 { true } else { false } }, "ending_took_s": round(took), "goodbye_at": round(tr.over), "file": t.file.path, "waits": tr.log.texts { if case .answered(let s) = $0 { String(format: "%.2f", s) } else { nil } }]); t.end(); await e.stop()
                }
            case "addressed":    // text only: does it know when it's spoken to? The files of bench/people/addressed-*.json, by name; "from-to" picks some
                struct Case: Codable { let id: Int, kind: String, lines: [Addressed.Said], to: String }
                for n in args.dropFirst(3).filter({ $0.hasPrefix("addressed") }) {
                    var all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: audio.appendingPathComponent(n + ".json"))), wrong = ["agent": 0, "people": 0], slow: [Double] = []
                    if let r = args.last?.split(separator: "-").compactMap({ Int($0) }), r.count == 2 { all = all.filter { $0.id >= r[0] && $0.id <= r[1] } }
                    for c in all {
                        if args.contains("unsure"), Addressed.called(c.lines.last!.text) == true { continue }
                        let t = Date(); let (meant, sure) = args.contains("unsure") ? (true, false) : await brain.isMeant(c.lines); var got = meant ? "agent" : "people"; slow.append(Date().timeIntervalSince(t))
                        if args.contains("both") {
                            let t = Date(); async let one = brain.look(Addressed.closerLooks[0], c.lines), two = brain.look(Addressed.closerLooks[1], c.lines); let each = [await one, await two].map { $0 == true ? "y" : $0 == false ? "n" : "-" }.joined(), took = Date().timeIntervalSince(t), small = await brain.seemsMeant(c.lines)
                            print("BOTH", n, c.id, c.to, small ? "agent" : "people", each, String(format: "%.2f %.2f", slow.last!, took), got, Addressed.mayBe(c.lines) ? "maybe" : "local")
                        }
                        // "second": also the closer look that comes with the answer. "unsure": only that one.
                        if got == "agent", args.contains("second") {
                            var past: [Turn] = [], lines: [Line] = []
                            for l in c.lines { if l.who == Addressed.agent { past.append(Turn(user: Line.render(lines, labels: true), agent: l.text, byHaiku: true)); lines = [] } else { lines.append(Line(person: Int(l.who.split(separator: " ").last ?? "") ?? 0, text: l.text)) } }
                            let quiet = Mutex(false); try await brain.reply(to: Line.render(lines, labels: true), history: past, several: true, owed: sure, errands: Errands()) { if case .notMeant = $0 { quiet.withLock { $0 = true } } }
                            if quiet.withLock({ $0 }) { got = "people"; print("  second look: quiet") }
                        }
                        if got != c.to { wrong[c.to]! += 1; print("  meant for the \(c.to):", c.lines.suffix(3).map { $0.who + ": " + $0.text }.joined(separator: " | ")) }
                    }
                    print(n, "answers although it isn't meant: \(wrong["people"]!) of \(all.count { $0.to == "people" }), stays quiet although it is: \(wrong["agent"]!) of \(all.count { $0.to == "agent" }),", String(format: "%.2f s usually, %.2f s at most", slow.sorted()[slow.count / 2], slow.max()!))
                }
            case "wordings":     // text only, on this Mac: compares instructions for the question whether it is meant. wordings FILE.json addressed-dev …; the cases it can tell by itself are left out
                struct Wording: Codable { let name: String, when: String, lines: Int, plain: Bool, instructions: String, examples: [Example] }; struct Example: Codable { let talk: String, meant: Bool }
                struct Case: Codable { let id: Int, lines: [Addressed.Said], to: String }
                let part = args.last!.split(separator: "/").compactMap { Int($0) }, ways = try JSONDecoder().decode([Wording].self, from: Data(contentsOf: audio.appendingPathComponent(args[3])))
                for n in args.dropFirst(4).filter({ $0.hasPrefix("addressed") }) {
                    for c in try JSONDecoder().decode([Case].self, from: Data(contentsOf: audio.appendingPathComponent(n + ".json"))) where part.count < 2 || c.id % part[1] == part[0] {
                        let after = c.lines.dropLast().last?.who == Addressed.agent; if Addressed.called(c.lines.last!.text) == true || after && Addressed.goesOn(c.lines.last!.text) { continue }
                        for w in ways where w.when == (after ? "after" : "alone") {
                            let t = Date(), yes = await brain.onMac(w.instructions, w.examples.map { ($0.talk.replacingOccurrences(of: " | ", with: "\n"), $0.meant) }, c.lines.suffix(w.lines).map { $0.who + ": " + $0.text }.joined(separator: "\n"), plain: w.plain)
                            print("WAY", n, c.id, c.to, w.when, w.name, yes.map { $0 ? "agent" : "people" } ?? "nothing", Addressed.mayBe(c.lines) ? "maybe" : "local", String(format: "%.2f", Date().timeIntervalSince(t)))
                        }
                    }
                }
            case "errands":      // text only, with Claude: what people want from Understudy. "owed" in a group: it was surely said to it. Nothing is handed over. The files of bench/people/errands*.json, by name
                struct Case: Codable { let say: String, want: String; var history: [[String]]?, running: String?, tasks: [Understudy.Job]?, result: String?, asks: String?, several: Bool?, can: Set<Understudy.Can>?, missing: String?, owed: Bool? }
                for n in args.dropFirst(3).filter({ $0.hasPrefix("errands") }) + (args.count == 3 ? ["errands"] : []) {
                    var right = 0, slow: [Double] = []; let all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: audio.appendingPathComponent(n + ".json")))
                    for c in all {
                        var e = Errands(); e.full = true; e.opens = true; e.can = c.can ?? []; e.missing = c.missing; e.open = c.tasks ?? c.running.map { [.init(task: 7, goal: $0)] } ?? []; if let r = c.result { e.results = [.init(task: 5, goal: c.history?.first?[0] ?? "", state: c.asks ?? "done", answer: r, told: true, asks: c.asks != nil)] }
                        struct Got { var kinds: [String] = [], text = "", by = "", word: Double?, task: Double? }
                        let got = Mutex(Got()), history = (c.history ?? []).map { Turn(user: $0[0], agent: $0[1], byHaiku: true, fromTask: $0.count > 2 && $0[2] != "note" && !$0[2].hasPrefix("done: "), done: $0.count > 2 && $0[2].hasPrefix("done: ") ? String($0[2].dropFirst(6)) : nil, note: $0.count > 2 && $0[2] == "note" ? $0[1] : nil) }, t = Date()
                        try await brain.reply(to: c.say, history: history, several: c.several ?? false, owed: c.owed ?? false, errands: e) { x in
                            got.withLock { v in
                                func all(_ t: Int?) -> String { t.map { " \($0)" } ?? "" }
                                let at = Date().timeIntervalSince(t)
                                switch x { case .text, .acting: v.word = v.word ?? at; case .order: v.task = v.task ?? at; v.word = v.word ?? at; default: break }
                                switch x {
                                case .text(let s): v.text += s
                                case .source(let s): v.by = s == .mac ? "mac" : "haiku"
                                case .fromTask: v.kinds.append("result")
                                case .problem(let p): v.text += "[\(p)]"
                                case .acting: break
                                case .ends: v.kinds.append("end")
                                case .order(.settings): v.kinds.append("settings")
                                case .asksAgain(let q, _): v.kinds.append("asks again"); v.text += " " + q
                                case .notMeant: v.kinds.append("quiet")
                                case .order(.start(let goal, let name, let after, let previous, let later, let file, let hidden)): v.kinds.append("task" + (file == nil ? "" : " with file") + (after.isEmpty ? "" : " after \(after.map(String.init).joined(separator: " and "))") + (previous > 1 ? " after those" : previous > 0 ? " after that" : "") + (later ? " later" : "") + (hidden ? " in background" : "")); v.text += " <\(goal) (\(name))\(file.map { " file “\($0.name)” in “\($0.folder)” kind “\($0.kind)”" } ?? "")>"
                                case .order(.answer(let t, let words, let whole, let later, let hidden)): v.kinds.append("answers \(t)" + (later ? " later" : "") + (hidden ? " in background" : "")); v.text += " <\(words)> or else <\(whole)>"
                                case .order(.change(let t, let what)): v.kinds.append("change \(t)"); v.text += " <\(what)>"
                                case .order(.pause(let t)): v.kinds.append("pause" + all(t))
                                case .order(.resume(let t)): v.kinds.append("resume" + all(t))
                                case .order(.first(let t)): v.kinds.append("first \(t)")
                                case .order(.stop(let t)): v.kinds.append("stop" + all(t))
                                case .order(.status): v.kinds.append("status")
                                case .order(.open(let t)): v.kinds.append("open \(t)")
                                case .order(.confirm): v.kinds.append("confirm")
                                }
                            }
                        }
                        let g = got.withLock { $0 }, kind = g.kinds.isEmpty ? "answer" : g.kinds.joined(separator: " + "), ok = c.want.components(separatedBy: " | ").contains(kind); right += ok ? 1 : 0; slow.append(Date().timeIntervalSince(t))
                        print(ok ? "ok   " : "WRONG", String(format: "%.1f s", slow.last!), String(format: "word %.2f task %.2f", g.word ?? -1, g.task ?? -1), g.by, "|", kind, "|", c.say.replacingOccurrences(of: "\n", with: " / "), "=>", g.text)
                    }
                    try? await Task.sleep(for: .seconds(1)); print(String(format: "COST %.5f for %d", Self.cost.withLock { let c = $0; $0 = 0; return c }, all.count))
                    print("\(n) right: \(right) of \(all.count), median", String(format: "%.1f s", slow.sorted()[slow.count / 2]))
                }
            case "speed":        // text only, with Claude: how long each part of a request takes. speed FILE.json TIMES
                guard let key = KeyStore.load() else { print("no key"); break }
                struct Case: Codable { let say: String }
                let e: Errands = { var e = Errands(); e.full = true; e.opens = true; e.can = [.front, .tabs, .media, .apps, .rest]; return e }()
                let cost = Mutex(0.0), all = try JSONDecoder().decode([Case].self, from: Data(contentsOf: audio.appendingPathComponent(args[3])))
                for round in 0..<(Int(args[4]) ?? 1) { for c in all {
                    let marks = Mutex<[(String, Double)]>([]); var h = Haiku(key: key) { d in cost.withLock { $0 += d } }; h.trace = { w, s in marks.withLock { $0.append((w, s)) } }
                    try await h.connect(); await brain.use(h); let began = Date(); let first = Mutex<Double?>(nil); let got = Mutex("")
                    try await brain.reply(to: c.say, history: [], errands: e) { x in got.withLock { switch x { case .order(.start(let g, _, _, _, _, _, _)): $0 += "<\(g)>"; first.withLock { $0 = $0 ?? Date().timeIntervalSince(began) }; case .text(let s): $0 += s; default: break } } }
                    print("TASK", String(format: "%.2f", first.withLock { $0 } ?? .nan), "|", c.say)
                    let m = marks.withLock { $0 }; func at(_ w: String) -> Double { m.first { $0.0.contains(w) }?.1 ?? .nan }
                    let u = m.filter { $0.0.contains("\"usage\"") }.map(\.0).joined(); func n(_ k: String) -> String { u.ranges(of: k + "\":").last.map { String(u[$0.upperBound...].prefix { $0.isNumber }) } ?? "?" }
                    print("SPEED", String(format: "headers %.2f start %.2f block %.2f tool %.2f delta %.2f ended %.2f stop %.2f", at("answers"), at("message_start"), at("content_block_start"), at("tool_use"), at("input_json_delta"), at("content_block_stop"), at("message_stop")), m.contains { $0.0.contains("\"thinking\"") } ? "thought" : "-", "in", n("input_tokens"), "read", n("cache_read_input_tokens"), "write", n("cache_creation_input_tokens"), "out", n("output_tokens"), "|", c.say, "=>", got.withLock { $0 })
                } }
                print(String(format: "cost %.4f", cost.withLock { $0 }))
            case "switch":       // text only: that the user's switch for Claude counts in the middle of a call
                guard let key = KeyStore.load() else { print("no key"); break }
                let on = Mutex(true); await brain.use(Haiku(key: key)) { on.withLock { $0 } }
                for state in [true, false, true] {
                    on.withLock { $0 = state }; let got = Mutex("nobody")
                    // The session for the next question is made ready before it is known what the switch will say then.
                    try await brain.reply(to: "What came first, the Vienna State Opera or the Eiffel Tower, and by how many years?", history: []) { if case .source(let s) = $0 { got.withLock { $0 = s.rawValue } } }
                    let by = got.withLock { $0 }; print((by == Brain.Source.haiku.rawValue) == state ? "ok   " : "WRONG", state ? "on: " : "off:", by); on.withLock { $0 = !state }; await brain.prepare([])
                }
            case "retell":       // text only, with Claude: how long results are told
                struct Case: Codable { let goal: String, state: String, answer: String }
                for c in try JSONDecoder().decode([Case].self, from: Data(contentsOf: audio.appendingPathComponent("results.json"))) {
                    let t = Date(), first = Mutex(0.0), said = await brain.retell(c.goal, c.answer) { _ in first.withLock { $0 = Date().timeIntervalSince(t) } } ?? "—"
                    print(String(format: "first sentence %.2f, all %.2f s, %d words", first.withLock { $0 }, Date().timeIntervalSince(t), SpokenText.words(said).count), "| \(c.goal.prefix(100)) =>", said)
                }
            case "routing":      // text only: who answers what
                let mac = ["Hey, how's it going?", "I'm feeling a bit nervous about my job interview tomorrow.", "Good morning!", "Thanks, that was really helpful.", "I just got back from a run and I'm exhausted.", "What's your name?", "Ha, that's funny.", "Can you hear me?", "I had such a long day at work.", "I got a new puppy yesterday!"]
                let online = ["What is the capital of Canada?", "Why is the sky blue?", "What's 17×6?", "Can you recommend a good book for a long flight?", "If it's 3 p.m. in New York, what time is it in Los Angeles?", "Tell me about the history of the Roman Empire.", "Can you explain how a car engine works?", "Tell me a short story about a dragon.", "Should I pay off my car loan early or invest the money?", "Rasheeda lies. Fletcher says Rasheeda lies. Does Fletcher tell the truth?"]
                var right = 0, history: [Turn] = []
                for (want, qs) in [(Brain.Source.mac, mac), (.haiku, online), (.mac, ["Cool, thanks!"]), (.haiku, ["And what about Toronto?", "What's 12 percent of 80?"])] {
                    for q in qs {
                        await brain.prepare(history)
                        final class Box: Sendable { let v = Mutex<(Brain.Source?, String, Double, Double)>((nil, "", 0, 0)) }
                        let box = Box(), t = Date()
                        try await brain.reply(to: q, history: history) { e in
                            box.v.withLock { v in
                                switch e { case .source(let s): v.0 = s; v.2 = Date().timeIntervalSince(t); case .text(let x): v.1 += x; case .problem(let p): v.1 += "[\(p)]"; case .order, .fromTask, .acting, .notMeant, .ends, .asksAgain: break }
                                v.3 = Date().timeIntervalSince(t)
                            }
                        }
                        let (who, text, first, done) = box.v.withLock { $0 }
                        if who == want { right += 1 }
                        print(who == want ? "ok   " : "WRONG", String(format: "%.2f %.2f", first, done), who?.rawValue ?? "nobody", "|", q, "=>", text)
                        history.append(Turn(user: q, agent: text, byHaiku: who == .haiku))
                    }
                }
                print("routed right: \(right) of \(mac.count + online.count + 3)")
            case "latency", "short":
                for i in g == "short" ? [1, 11, 12] : Array(1...12) {
                    let a = try wav(String(format: "q%02d", i)), tr = try await trial(), end = tr.time + span(a).1
                    try await tr.feed(a); try await tr.until(30) { !tr.replies.isEmpty }
                    try save("latency_\(i)", tr, ["first_sound_s": round(tr.tape.starts.first.map { $0 - end })]); await tr.talk.stop()
                }
            case "interrupt":
                for (i, after) in [1.0, 2.5, 4.0].enumerated() {
                    let tr = try await trial(); try await tr.feed(wav("long\(i + 1)")); try await tr.until(15) { !tr.tape.starts.isEmpty }; try await tr.quiet(after)
                    let c = try wav("cut\(i + 1)"), on = tr.time + span(c).0, end = tr.time + span(c).1, before = tr.tape.stops.count
                    try await tr.feed(c); try await tr.until(20) { tr.replies.count >= 2 }
                    let stop = tr.tape.stops.dropFirst(before).first
                    try save("interrupt_\(i + 1)", tr, ["stopped_after_s": round(stop.map { $0 - on }), "next_sound_s": round(tr.tape.starts.first { $0 > (stop ?? .infinity) }.map { $0 - end })]); await tr.talk.stop()
                }
            case "mmhm":
                for i in 1...3 {
                    let tr = try await trial(); try await tr.feed(wav("long\(i)")); try await tr.until(15) { !tr.tape.starts.isEmpty }; try await tr.quiet(2)
                    let before = tr.tape.stops.count, was = tr.replies.count
                    try await tr.feed(wav("bc\(i)")); try await tr.quiet(1.5)
                    try save("mmhm_\(i)", tr, ["kept_talking": tr.tape.stops.count == before && tr.replies.count == was]); await tr.talk.stop()
                }
            case "pause":
                for (i, gap) in [(1, 0.7), (2, 0.7), (3, 0.7), (1, 1.2), (2, 1.2), (3, 1.2)] {
                    let tr = try await trial(); try await tr.feed(wav("half\(i)a")); try await tr.quiet(gap)
                    let cutIn = !tr.tape.starts.isEmpty, b = try wav("half\(i)b"), end = tr.time + span(b).1
                    try await tr.feed(b); try await tr.until(20) { tr.replies.contains { !$0.isEmpty } }
                    try save("pause_\(i)_\(gap)", tr, ["spoke_in_pause": cutIn, "first_sound_s": round(tr.tape.starts.last { $0 > end }.map { $0 - end })]); await tr.talk.stop()
                }
            default: break
            }
        }
        print("finished")
    }
}
