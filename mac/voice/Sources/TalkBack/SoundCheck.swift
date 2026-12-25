#if MIC_TESTS
import AVFoundation
import Synchronization
import TalkCore

/// Opens the real microphone and speakers for three seconds, both ways, and prints whether sound flows. It plays silence and keeps no recording:
/// only levels are printed. Start it with `open`, so the app's own microphone permission counts.
enum SoundCheck {
    /// A real call without the window. Prints what happens, never what the key is or anything the transcript doesn't have.
    @MainActor static func call(_ folder: URL, seconds: Double) async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { print("the app isn't allowed to use the microphone yet"); return }
        let t = Date(); func say(_ s: String) { print(String(format: "%6.2f ", Date().timeIntervalSince(t)) + s) }
        do {
            var c: Call!; let line = UnderstudyLink.socket.map { UnderstudyLink($0) { n in _ = c?.news(n) } }; c = Call(link: line)
            try await c.start(test: folder, microphone: { say("microphone on") }, tell: { e in
                switch e {
                case .listening: say("listening"); case .thinking: say("thinking"); case .speaking(let s): say("speaking (\(s?.rawValue ?? "?"))"); case .interrupted: say("interrupted"); case .carriedOn: say("carried on")
                case .dropped(let x, _): say("reply given up: \(x)"); case .agent(let x, _): say("said: \(x)"); case .user(let x): say("answering: \(x)"); case .answered(let s): say(String(format: "first sound after %.2f s", s)); case .problem(let p): say("problem: \(p)")
                case .said(let l, _): say("wrote down \(l.person): \(l.text)"); case .notMeant: say("not meant for it"); case .task(let g): say("task: \(g)"); case .hearing, .saying: break; case .nobody: say("nobody has talked for two minutes"); case .goodbye: say("they ended the call"); case .rest: break; case .resting: say("microphone off"); case .awake: say("microphone on"); case .over: say("nothing left to do")
                }
            }, level: { _ in })
            say("call started"); try await Task.sleep(for: .seconds(seconds)); say("End"); await c.end(); say("ended")
        } catch { say("failed: \(error.localizedDescription)") }
    }

    @MainActor static func run() async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { print("the app isn't allowed to use the microphone yet"); return }
        for headphones in [false, true] {
            let mic = Mutex((samples: 0, peak: Float(0), first: Double?.none, all: [Float](), last: Double?.none, gaps: [String]())), t = Date()
            let s = SoundDevices(onMic: { x in mic.withLock { m in
                m.samples += x.count; m.all += x; for v in x { m.peak = max(m.peak, abs(v)) }
                let now = Date().timeIntervalSince(t); if m.first == nil { m.first = now }
                if let l = m.last, now - l > 0.08 { m.gaps.append(String(format: "%.2f-%.2f (then %d ms at once)", l, now, x.count / 16)) }; m.last = now
            } }, onTrouble: { print("trouble: \($0)") })
            s.pretendHeadphones = headphones
            print(headphones ? "headphones way:" : "speakers way:", terminator: " ")
            do {
                try s.start(); let ready = Date().timeIntervalSince(t)
                // As in a call: the models load while the microphone is on. They get none of its sound.
                let loading = Task { _ = try await Mouth.load(App.models()); let e = Ears(); try await e.start(); await e.stop(); return Date().timeIntervalSince(t) }
                try await Task.sleep(for: .seconds(3)); s.silence(); s.play([Float](repeating: 0, count: 12_000)); try await Task.sleep(for: .seconds(1))
                while !headphones, s.tookOver == nil, Date().timeIntervalSince(t) < 8 { try await Task.sleep(for: .milliseconds(50)) }
                if !headphones { try await Task.sleep(for: .seconds(1)) }
                let m = mic.withLock { $0 }, whole = Date().timeIntervalSince(t)
                print(String(format: "models ready at %.2f s, microphone sound without a gap: %@, voice processing took over at %.2f s;", try await loading.value,
                             abs(whole - (m.first ?? 0) - Double(m.samples) / 16_000) < 0.25 ? "yes" : "NO", s.tookOver?.timeIntervalSince(t) ?? -1), terminator: " ")
                print(String(format: "started in %.2f s, first microphone sound at %.2f s, %.2f s heard, loudest %.4f, %.2f s played, opened %d time(s)",
                             ready, m.first ?? -1, Double(m.samples) / 16_000, m.peak, Double(s.played) / 24_000, s.opened))
                print("  pauses in the microphone's sound: \(m.gaps.isEmpty ? "none" : m.gaps.joined(separator: ", ")); " + s.steps.map { String(format: "%@ %.2f", $0.0, $0.1.timeIntervalSince(t)) }.joined(separator: ", "))
                // What the turn taking makes of the room: a quiet room must not count as someone talking.
                var va = VoiceActivity(), line = ""
                for q in stride(from: 0, to: m.all.count - 4_000, by: 4_000) {
                    let part = m.all[q..<q + 4_000], voiced = stride(from: q, to: q + 3_840, by: 320).filter { va.isVoice(m.all[$0..<$0 + 320]) }.count
                    line += String(format: " %.4f/%d%%", (part.reduce(0) { $0 + $1 * $1 } / 4_000).squareRoot(), voiced * 100 / 12)
                }
                print("  level/voice every quarter second:" + line)
            } catch { print("failed: \(error.localizedDescription)") }
            print("  " + (await off(s)))
        }
    }
    /// Switches it off while voice processing is being opened, about when it starts, and when it runs: the microphone has to stay off. It is on for about ten seconds in all.
    @MainActor static func offCheck() async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { print("the app isn't allowed to use the microphone yet"); return }
        for after in [1.8, 3.1, 5.0] {
            let s = SoundDevices(onMic: { _ in }, onTrouble: { print("trouble: \($0)") }); s.pretendHeadphones = false
            do { try s.start() } catch { print("failed: \(error.localizedDescription)"); continue }
            try? await Task.sleep(for: .seconds(after)); print(String(format: "off %.2f s after the start: ", after) + (await off(s))); try? await Task.sleep(for: .seconds(0.3))
        }
    }
    /// As after a task, both ways: the microphone goes off while the loudspeaker stays, and comes back. The first time also while voice processing is still being opened. It plays silence. On for about twenty seconds in all.
    @MainActor static func restCheck() async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { print("the app isn't allowed to use the microphone yet"); return }
        for (headphones, after) in [(false, 1.8), (false, 6.5), (true, 1.5)] {
            let heard = Mutex((n: 0, last: Date.distantPast)), s = SoundDevices(onMic: { x in heard.withLock { $0.n += x.count; $0.last = Date() } }, onTrouble: { print("trouble: \($0)") }); s.pretendHeadphones = headphones
            print(headphones ? "headphones way," : "speakers way,", String(format: "microphone off %.1f s after the start:", after))
            do {
                try s.start(); try await Task.sleep(for: .seconds(after)); s.silence(); s.play([Float](repeating: 0, count: 2_400))
                let t = Date(); s.rest(); let took = Date().timeIntervalSince(t); s.silence(); s.play([Float](repeating: 0, count: 24_000)); var on = 0.0, spoke = 0.0
                while Date().timeIntervalSince(t) < 4 { let d = Date().timeIntervalSince(t); if let i = InputDevices.defaultInputID(), InputDevices.uint32(i, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1 { on = d }; if spoke == 0, s.played >= 24_000 { spoke = d }; try await Task.sleep(for: .milliseconds(10)) }
                print(String(format: "  that took %.3f s, macOS says it was on until %.2f s, last sound from it at %.2f s; one second of silence was played by %.2f s", took, on, heard.withLock { $0.last }.timeIntervalSince(t), spoke))
                let w = Date(), before = heard.withLock { $0.n }; try s.wake(); let opened = Date().timeIntervalSince(w); s.silence(); s.play([Float](repeating: 0, count: 12_000)); var first = 0.0; spoke = 0
                while Date().timeIntervalSince(w) < (headphones ? 2 : 7.5) { let d = Date().timeIntervalSince(w); if first == 0, heard.withLock({ $0.n }) > before { first = d }; if spoke == 0, s.played >= 12_000 { spoke = d }; try await Task.sleep(for: .milliseconds(10)) }
                print(String(format: "  on again after %.3f s, first sound from it at %.2f s, %.2f s heard in %.2f s; half a second of silence was played by %.2f s", opened, first, Double(heard.withLock { $0.n } - before) / 16_000, Date().timeIntervalSince(w), spoke))
            } catch { print("  failed: \(error.localizedDescription)") }
            print("  " + (await off(s))); try? await Task.sleep(for: .seconds(0.3))
        }
    }
    /// Switches it off and watches whether macOS still says that the microphone is on, for longer than opening takes.
    private static func off(_ s: SoundDevices) async -> String {
        let t = Date(); s.stop(); let took = Date().timeIntervalSince(t); var on = 0.0
        while Date().timeIntervalSince(t) < 2.5 { if let d = InputDevices.defaultInputID(), InputDevices.uint32(d, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1 { on = Date().timeIntervalSince(t) }; try? await Task.sleep(for: .milliseconds(10)) }
        return String(format: "stop took %.3f s, macOS says it was on until %.2f s after that began", took, on)
    }
}
#endif
