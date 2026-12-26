import AVFoundation
import PhononTTS
import Synchronization
import TalkCore

/// One call, as the app sees it. The call itself runs in a second process of this app that ends with it: that gives back all of its memory
/// (macOS keeps a good 100 MB of what an app has let go of), and if the window's process dies, the transcript still gets finished.
@MainActor final class Call {
    enum Report: Codable { case microphone, started, deaf, failed(String), level(Float), event(Conversation.Event), task(DeskRelay.Order), memory(Conversation.Memory), spent(Double) }

    private var engine: Child?
    private var ending = false, isUp = false, reading: Task<Void, Never>?
    /// The engine is gone although nobody ended the call.
    var lost: (() -> Void)?
    /// For spoken tasks, while they are switched on.
    private let link: UnderstudyLink?
    private var isOn = false
    /// What was said in it, once it is over.
    private(set) var memory: Conversation.Memory?

    /// Exhausted sound-device retries leave the call deaf, so tell the user why and end the call.
    nonisolated static func soundFailed(_ why: String, tell: @escaping @MainActor (Conversation.Event) -> Void) {
        let message = why.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            tell(.problem(message.isEmpty ? "The sound device stopped working." : message))
            tell(.over)
        }
    }

    init(link: UnderstudyLink?) { self.link = link }
    /// They go on with this earlier conversation.
    func remember(_ m: Conversation.Memory) { earlier = m; if isUp { word(.memory(m)); earlier = nil } }
    /// Not handed over yet.
    private(set) var earlier: Conversation.Memory?
    /// The user's key was pressed again: the microphone goes on if it was off.
    func wake() { wish("wake") }
    /// They have begun to type: the microphone goes off, and the call goes on.
    func rest() { wish("rest") }
    func micOff() { wish("micOff") }
    /// The key was pressed while it was talking. While it is still loading it says nothing yet.
    func quiet() { if !ending, engine != nil { order("quiet") } }
    /// The call's own process may still be loading, or not even have begun.
    private func wish(_ w: String) { if ending { return }; if engine == nil { early = w } else { order(w) } }
    private var early: String?

    /// Returns when the models are loaded too. `microphone`: it is on, and from now on nothing that is said is lost.
    /// `test`: keep the transcript and the sound there, whatever the settings say. `sound`: with a test, a file to hear instead of the microphone.
    func start(test: URL? = nil, sound: URL? = nil, microphone: @escaping @MainActor () -> Void = {}, tell: @escaping @MainActor (Conversation.Event) -> Void, level: @escaping @MainActor (Float) -> Void) async throws {
        if sound == nil { guard await AVCaptureDevice.requestAccess(for: .audio) else { throw TalkError("\(App.name) needs the microphone. Allow it in System Settings › Privacy & Security › Microphone.") } }
        if ending { throw CancellationError() }
        let (reports, feed) = AsyncStream.makeStream(of: Report.self), name = App.path(getpid()).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let e = try Child(name, ["--engine"] + [test, test == nil ? nil : sound].compactMap { $0?.path }), from = e.output; engine = e; if early == "rest" { order("rest") }; early = nil
        Task.detached { for await l in Lines.of(from) { if let r = try? JSONDecoder().decode(Report.self, from: Data(l.utf8)) { feed.yield(r) } }; feed.finish() }
        var started = false
        for await r in reports {
            if case .started = r { started = true; break }
            if case .microphone = r { microphone() }
            if case .failed(let why) = r { throw TalkError(why) }
            if case .event(let e) = r { tell(e) }
        }
        if ending { throw CancellationError() }
        guard started else { throw TalkError("The call couldn't be started.") }
        isUp = true
        reading = Task { [weak self] in
            for await r in reports { switch r { case .level(let v): level(v); case .event(let e): tell(e); case .task(let o): await self?.handOver(o); case .memory(let m): self?.memory = m; case .deaf: self?.isOff(); case .spent(let d): self?.link?.spent(d); default: break } }
            if let self, !self.ending { tell(.problem("The call stopped by itself. What was said until then is in the transcript.")); self.lost?() }
        }
        if let earlier { remember(earlier) }
        connect()
    }

    private func connect() {
        let on = Settings.spokenTasks && link != nil; if on == isOn { return }
        isOn = on; word(.on(on)); if on { link?.greet() }
    }
    /// Something from Understudy. False: this call doesn't take it.
    func news(_ n: Understudy.News) -> Bool { if isUp, isOn, !ending { word(.news(n)); return true } else { return false } }
    private func word(_ w: DeskRelay.Word) { if let d = try? JSONEncoder().encode(w) { order(String(decoding: d, as: UTF8.self)) } }
    /// Doesn't wait for the answer: the reports have to go on.
    private func handOver(_ o: DeskRelay.Order) {
        Task {
            switch o {
            case .warm: link?.warm()
            case .ask(let id, let order): do { guard let link else { throw UnderstudyLink.Missing() }; word(.reply(id, try await link.ask(order))) } catch { word(.missing(id)) }
            }
        }
    }

    private func order(_ what: String) { try? engine?.input.write(contentsOf: Data((what + "\n").utf8)) }
    /// The settings have changed.
    func settings() { order("settings"); connect() }
    /// The microphone goes off at once, and `off` is called as soon as that is certain. Returns when the transcript is finished; that takes a second or two, but never for ever.
    func end(off: @escaping @MainActor () -> Void = {}) async {
        ending = true; lost = nil; whenOff = off
        // Still loading: nothing has been written down yet, so there is nothing to finish.
        guard isUp else { engine?.stop(SIGTERM); await gone(); isOff(); return }
        order("end")
        // If it hangs, it has to go. What was said until then is in the transcript.
        let quick = Task { [engine] in try await Task.sleep(for: .seconds(1.2)); if whenOff != nil { engine?.stop(SIGKILL) } }
        let limit = Task { [engine] in try await Task.sleep(for: .seconds(30)); engine?.stop(SIGKILL) }
        await reading?.value; quick.cancel(); limit.cancel()
        if whenOff != nil { await gone(); isOff() }
    }
    private var whenOff: (@MainActor () -> Void)?
    private func isOff() { let w = whenOff; whenOff = nil; w?() }
    /// Waits until its process has ended.
    private func gone() async {
        for n in 0..<200 where engine?.isRunning == true { if n == 50 { engine?.stop(SIGKILL) }; try? await Task.sleep(for: .milliseconds(10)) }
    }
}

/// The process a call runs in. It gets its orders from standard input and reports on standard output, one JSON object a line.
enum Engine {
    @MainActor static func run(test: URL?, sound: URL?) async {
        let send: @Sendable (Call.Report) -> Void = { r in if let d = try? JSONEncoder().encode(r) { try? FileHandle.standardOutput.write(contentsOf: d + Data("\n".utf8)) } }
        // Only the app itself may start this, and while it isn't listening to the app yet, it goes when the app goes. Later the orders end, and the
        // transcript gets finished; the rest is for when that hangs.
        let app = getppid(), ready = Mutex(false), deaf = Mutex(false), gone = DispatchSource.makeProcessSource(identifier: app, eventMask: .exit, queue: .global())
        gone.setEventHandler {
            if !ready.withLock({ $0 }) { _exit(1) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if !deaf.withLock({ $0 }) { _exit(1) } }; DispatchQueue.global().asyncAfter(deadline: .now() + 40) { _exit(1) }
        }
        gone.resume(); defer { gone.cancel() }
        // First what it is now, then whether it was that already when it started this process. Otherwise a program could start this one, turn into the app and listen.
        guard App.isOwn(app), Peer.isStillStarter(app), getppid() == app else { exit(1) }
        #if !MIC_TESTS
        guard (test == nil) == (sound == nil) else { exit(1) }        // a test only with a file to hear
        #endif
        do {
            // When the app is gone, the orders end, and so does the call. The microphone goes off at once, whatever is being done at the time.
            let (lines, feed) = AsyncStream.makeStream(of: String.self), mic = FirstWishes(send)
            Task.detached { for await l in Lines.of(.standardInput) { if l == "end" { break }; if !mic.took(l) { feed.yield(l) } }; mic.stop(); deaf.withLock { $0 = true }; send(.deaf); feed.finish() }
            let c = try await LiveCall(test: test, sound: sound, mic: mic, tell: { send(.event($0)) }, level: { send(.level($0)) }, spent: { send(.spent($0)) }), desk = DeskRelay { send(.task($0)) }; send(.started)
            ready.withLock { $0 = true }
            for await l in lines { if l == "settings" { await c.settings { send(.event($0)) } } else if l == "wake" { c.wake() } else if l == "rest" { c.typing() } else if l == "micOff" { c.micOff() } else if l == "quiet" { c.quiet() } else if let w = try? JSONDecoder().decode(DeskRelay.Word.self, from: Data(l.utf8)) { await desk.got(w, c.conversation) } }
            await c.end(); if let m = await c.conversation.memory { send(.memory(m)) }
        } catch { send(.failed(error.localizedDescription)) }
        exit(0)
    }
}

/// The microphone while the rest of the call still loads. It is on before anything else, so that no word is lost. When they begin to type at that moment, it goes off without waiting for the rest.
private final class FirstWishes: Sendable {
    private struct State { var sound: (any CallDevices)?, rests = false, ready = false, over = false }
    private let state = Mutex(State()), send: @Sendable (Call.Report) -> Void
    init(_ send: @escaping @Sendable (Call.Report) -> Void) { self.send = send }

    func open(_ s: any CallDevices) throws {
        try state.withLock { st in
            if st.over { throw CancellationError() }
            st.sound = s; if st.rests { s.rest() }
            try s.start(); if !st.rests { send(.microphone) }
        }
    }
    /// False: the call is up, so that's for the conversation.
    func took(_ line: String) -> Bool {
        guard line == "rest" || line == "wake" else { return false }
        return state.withLock { st in
            if st.ready { return false }
            st.rests = line == "rest"
            if st.rests { st.sound?.rest(); send(.event(.resting)) } else if let s = st.sound { do { try s.wake(); send(.event(.awake)) } catch { st.rests = true; send(.event(.problem(error.localizedDescription))); send(.event(.resting)) } }
            return true
        }
    }
    /// From now on the conversation decides. True: the microphone is off.
    func ready() -> Bool { state.withLock { $0.ready = true; return $0.rests } }
    func stop() { state.withLock { $0.over = true; return $0.sound }?.stop() }
}

/// The microphone, the ears, the brain and the voice of one call.
@MainActor private final class LiveCall {
    let sound: any CallDevices
    private let ears = Ears(), brain = Brain(), mouth: Mouth, transcript: CallTranscript, recording: CallSound?
    let conversation: Conversation
    private let spent: @Sendable (Double) -> Void
    private let mic: AsyncStream<[Float]>.Continuation, pump: Task<Void, Never>, others: Task<Void, Never>
    /// Whether the microphone is wanted on or off: one change after the other, however fast they come. `typing`: they have begun to type, so the conversation has to stop listening first.
    private enum Wish { case on, off, typing, micOff, quiet }
    private let wishes: AsyncStream<Wish>.Continuation, switching: Task<Void, Never>

    /// `test`: keep the transcript and the sound there, whatever the settings say. `file`: heard instead of the microphone, and then nothing is played either.
    init(test: URL? = nil, sound file: URL? = nil, mic first: FirstWishes, tell: @escaping @MainActor (Conversation.Event) -> Void, level: @escaping @MainActor (Float) -> Void, spent: @escaping @Sendable (Double) -> Void) async throws {
        self.spent = spent
        let (stream, mic) = AsyncStream.makeStream(of: [Float].self); self.mic = mic
        let since = Mutex<Date?>(nil), onMic: @Sendable ([Float]) -> Void = { s in since.withLock { if $0 == nil { $0 = Date(timeIntervalSinceNow: -Double(s.count) / 16_000) } }; mic.yield(s) }
        // Two ways to test with the real devices. Echo cancellation takes away everything this Mac plays, so voices played from it are only
        // heard without it, and then the agent has to be silent. Or it speaks up and gets its questions mixed into the microphone's sound.
        #if MIC_TESTS
        let options = test == nil ? [:] : ProcessInfo.processInfo.environment
        #else
        let options: [String: String] = [:]
        #endif
        if let test, let file { sound = PretendDevices(hears: try Self.read(file.path), keeps: test.appending(path: "answers.wav"), onMic: onMic) } else {
            let s = SoundDevices(onMic: onMic, onTrouble: { m in Call.soundFailed(m, tell: tell) }); if options["TEST_MICROPHONE"] == "raw" { s.pretendHeadphones = true; s.silent = true }; sound = s
        }
        // The microphone first. What is said while the models load waits in the stream.
        try first.open(sound)
        // Everything it needs at the same time, so that it can answer as soon as the slowest of them is there.
        let hearing = Task.detached(priority: .userInitiated) { [ears] in try await ears.start() }
        await Self.useHaiku(brain, spent, tell)
        let phonon: Phonon
        do { phonon = try await Mouth.load(App.models()) } catch { _ = await hearing.result; await ears.stop(); throw error }
        mouth = Mouth(phonon, sound)
        let mix = try options["TEST_MIX"].map { try Self.read($0) } ?? []
        let trouble: @Sendable (String) -> Void = { m in Task { @MainActor in tell(.problem(m)) } }
        let t = test.map { CallTranscript(folder: $0, wanted: { true }, trouble: trouble) } ?? CallTranscript(trouble: trouble); transcript = t
        let r = test != nil ? CallSound(beside: t.file, wanted: { true }, trouble: trouble) : Settings.saveSound ? CallSound(beside: t.file, trouble: trouble) : nil; recording = r
        let (wanted, wishes) = AsyncStream.makeStream(of: Wish.self); self.wishes = wishes
        let report: @Sendable (Conversation.Event) -> Void = { e in t.note(e); Task { @MainActor in tell(e) } }
        let c = Conversation(ears: ears, brain: brain, mouth: mouth, speaker: sound) { e in if case .rest = e { wishes.yield(.off) } else { report(e) } }
        conversation = c
        switching = Task.detached(priority: .userInitiated) { [sound] in
            var idle: Task<Void, Never>?
            for await wish in wanted {
                switch wish {
                case .typing: await c.typing()
                case .micOff: await c.rest(keepsReply: true)
                case .quiet: await c.quiet()
                case .off:
                    // They pressed the key at that very moment.
                    guard await c.isResting else { continue }
                    sound.rest(); report(.resting); idle?.cancel(); await idle?.value
                    // The conversation's clock runs on the microphone's sound. Now this takes its place.
                    idle = Task { var last = Date(); while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)); let now = Date(); await c.idle(now.timeIntervalSince(last)); last = now; if sound.failed { report(.over); break } } }
                case .on:
                    idle?.cancel(); await idle?.value; idle = nil; await c.wake()
                    do { try sound.wake(); report(.awake) } catch { report(.problem(error.localizedDescription)); report(.resting); report(.over) }
                }
            }
            idle?.cancel()
        }
        do { try await mouth.use(voice: Settings.voice); try await hearing.value } catch { _ = await hearing.result; await ears.stop(); throw error }
        await ears.onFailure {
            Task { @MainActor in
                tell(.problem("Speech recognition stopped working. Please start a new call."))
                tell(.over)
            }
        }
        await c.start()
        if first.ready() { await c.typing() }
        // One that begins now switches this microphone off. With one that was there before, like a call they are in, it goes off soon after a task.
        others = Task.detached(priority: .utility) {
            var before = OtherMicrophones.inUse(); await c.others(listen: !before.isEmpty)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.7)); let now = OtherMicrophones.inUse(); if now == before { continue }
                await c.others(listen: !now.isEmpty); if !now.isSubset(of: before) { await c.talkingElsewhere() }; before = now
            }
        }
        pump = Task.detached(priority: .userInitiated) { [ears] in
            var n = 0, peak: Float = 0, at = 0, begun = false
            for await var s in stream {
                if !begun { begun = true; if let d = since.withLock({ $0 }) { await ears.micOn(d) } }
                if at < mix.count { for i in s.indices where at + i < mix.count { s[i] += mix[at + i] }; at += s.count }
                r?.add(s); await c.hear(s)
                for x in s { peak = max(peak, abs(x)) }
                n += s.count; if n >= 800 { let p = peak; Task { @MainActor in level(p) }; n = 0; peak = 0 }
            }
        }
    }

    private static func read(_ path: String) throws -> [Float] {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: path)), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b); return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    private static func useHaiku(_ brain: Brain, _ spent: @escaping @Sendable (Double) -> Void, _ tell: @escaping @MainActor (Conversation.Event) -> Void) async {
        guard let key = KeyStore.load() else { await brain.use(nil); return }
        // The switch counts at once, also in the middle of a call and when Understudy's window sets it.
        let h = Haiku(key: key, spent: spent); await brain.use(h, closer: Settings.closerLook) { Settings.askHaiku }
        guard Settings.askHaiku else { return }
        // Opens the connection now, so the first question doesn't have to wait for it.
        Task { do { try await h.connect() } catch let e as Haiku.Failure { tell(.problem(Brain.explain(e))) } catch {} }
    }

    func settings(_ tell: @escaping @MainActor (Conversation.Event) -> Void) async { await Self.useHaiku(brain, spent, tell); try? await mouth.use(voice: Settings.voice) }

    func wake() { wishes.yield(.on) }
    func typing() { wishes.yield(.typing) }
    func micOff() { wishes.yield(.micOff) }
    func quiet() { wishes.yield(.quiet) }

    func end() async {
        others.cancel(); sound.stop(); wishes.finish(); await conversation.quit()
        // What the microphone has picked up so far still counts.
        mic.finish(); await pump.value
        await conversation.stop(); transcript.end(); recording?.end(); await ears.stop()
    }
}
