import AppKit
import AVFoundation
import CoreAudio
import TalkCore

/// The app's one call, whoever asked for it: the button in the window, or the user's key, through Understudy. It needs no window.
@MainActor final class Calls {
    /// `resting`: the microphone is off, but tasks go on, and what comes of them is said.
    enum Look { case off, starting, listening, thinking, speaking, resting, finishing }
    private(set) var look = Look.off { didSet { sign?.show(look != .off, ending: look == .finishing, resting: look == .resting); changed?(); show() } }
    /// For the window, while there is one.
    var changed: (() -> Void)?, told: ((Conversation.Event) -> Void)?, level: ((Float) -> Void)?

    /// In the menu bar, for as long as the microphone may be on. Not in a test, which has no microphone.
    private var sign: CallSign?
    private var call: Call?, link: UnderstudyLink?, endings: [ObjectIdentifier: (number: Int?, work: Task<Void, Never>)] = [:]
    /// The call Understudy asked for, by its number. Its box, or its pill, shows how that one goes.
    private var asked: (number: Int?, at: Date)?, box = Understudy.Showing(.off), shown: Understudy.Showing?, shownAt = Date.distantPast, later: Task<Void, Never>?
    /// Whether the user pressed the key is being checked. Not in a test, which has no microphone.
    private var key: OwnKey?, checking: (number: Int?, work: Task<Void, Never>)?
    /// Results that came while nobody was there to be told.
    private var missed: [(at: Date, what: Understudy.News)] = []
    /// They have pressed the key again, and the microphone isn't on yet. The call mustn't end now.
    private var waking = false
    /// What was said in the last call. Whoever starts the next one within ten minutes goes on with it.
    private var last: (at: Date, what: Conversation.Memory)?
    /// A test of the whole way, with a private Understudy: everything is kept in the folder, and the call hears the file instead of the microphone.
    private let test: (folder: URL, sound: URL)?

    /// `line`: this is the voice inside Understudy, which shows and starts everything itself. It ends with that line.
    init(test: (folder: URL, sound: URL)? = nil, line: Int32? = nil, open: @escaping () -> Void = {}) {
        self.test = test
        if let line {
            link = UnderstudyLink(line: line, lost: { [weak self] in let left = self?.finish(); Task { await left?.value; exit(0) } }) { [weak self] in self?.got($0) }
            return
        }
        if test == nil { if !UnderstudyLink.isPrivate { key = OwnKey() }; sign = CallSign(end: { [weak self] in self?.finish() }, open: open) }
        link = UnderstudyLink.socket.map { UnderstudyLink($0, lost: { [weak self] in self?.lineLost() }) { [weak self] in self?.got($0) } }
    }

    var isOn: Bool { call != nil }
    var isConnected: Bool { link?.isConnected == true }
    /// The private Understudy or the real one has come back just now.
    func reconnect() { link?.greet() }
    /// The user's key started it, so there may be no window that shows it.
    var isAsked: Bool { call != nil && asked != nil }

    // MARK: Understudy

    private func got(_ n: Understudy.News) {
        switch n {
        case .listen(let number):
            // Without the real Understudy at the other end nobody but the window's button may switch the microphone on.
            if UnderstudyLink.isPrivate, test == nil { link?.show(number, .init(.off, problem: "This is a private copy, so it doesn't open the microphone.")); return }
            // It may say so more than once, until it has heard how the call goes.
            if call != nil, let asked, asked.number == number { shown = nil; show(); return }
            if let checking, checking.number == number { return }
            if number != nil, endings.values.contains(where: { $0.number == number }) { return }
            checking?.work.cancel(); checking = nil
            guard let key else { take(number); return }
            checking = (number, Task {
                let pressed = await key.wasPressed(); if Task.isCancelled { return }
                checking = nil
                if pressed { take(number) } else { link?.show(number, .init(.off, problem: "The microphone stayed off, because I didn't see you press the key.")) }
            })
        case .hush(let number):
            key?.forget()
            if let c = checking, number == nil || number == c.number { c.work.cancel(); checking = nil; link?.show(c.number, .init(.off)) }
            // About the press before, while the newer one is still being checked.
            if number != nil, let c = checking, c.number != number { return }
            if let a = asked, number == nil || number == a.number { finish() }
        case .quiet(let number):
            key?.forget()
            if let a = asked, number == nil || number == a.number { call?.quiet() }
        case .micOff(let number):
            if let a = asked, number == nil || number == a.number { call?.micOff() }
        case .typing(let number):
            // They have begun to type: the microphone goes off, also while the call is still loading.
            if let a = asked, number == nil || number == a.number { stopListening() }
        default:
            if case .here(_, _, let can, _) = n { knowsRest = can.contains(.rest); key?.watch(); show() }
            let taken = call?.news(n) == true
            // Typed while the call is still loading. It hears of the task itself later.
            if case .typed = n, !taken, asked != nil, knowsRest { stopListening() }
            if taken { if case .here = n { for m in missed where m.at.timeIntervalSinceNow > -600 { _ = call?.news(m.what) }; missed = [] } } else if case .done = n { missed = (missed + [(Date(), n)]).suffix(5) }
        }
    }
    /// They are typing. An Understudy that doesn't know a call with the microphone off never gets one: then the call ends.
    private func stopListening() { if knowsRest { call?.rest() } else { finish() } }
    private var knowsRest = false
    /// The user's key was pressed: a new call, or the one that is on is shown there too.
    private func take(_ number: Int?) {
        if call == nil { begin((number, Date()), test: test?.folder, sound: test?.sound) } else { asked = (number, Date()); shown = nil; waking = look == .resting; call?.wake(); show() }
    }
    /// Nobody could switch the microphone off any more.
    private func lineLost() { key?.leave(); checking?.work.cancel(); checking = nil; if isAsked { finish() } }

    /// The box gets every change, but words that are still coming in only a few times a second.
    private func show() {
        // A call that is ending tells about itself, see `finish`.
        guard let asked, look != .finishing else { return }
        // Once Understudy has heard `resting` for a number, it ends the call when that number listens again. So it doesn't hear that of the new one while the microphone comes on.
        box.state = switch look { case .off: .off; case .starting: .starting; case .listening: .listening; case .thinking: .thinking; case .speaking: .speaking; case .resting: waking ? .starting : .resting; case .finishing: .ending }
        if box == shown { return }
        let wait = shownAt.timeIntervalSinceNow + 0.15
        if box.state == shown?.state, wait > 0 { if later == nil { later = Task { try? await Task.sleep(for: .seconds(wait)); later = nil; show() } }; return }
        guard link?.show(asked.number, box) == true else { return }
        shown = box; shownAt = Date(); if box.state == .off { self.asked = nil }
    }

    /// For the voice inside Understudy: how loud the user is, about ten times a second. Nothing while it stays quiet.
    private var loud = (peak: Float(0), at: Date.distantPast, sent: 0.0)
    private func wave(_ v: Float) {
        guard Voice.isOn, let n = asked?.number else { return }
        guard look == .listening else { loud.peak = 0; return }
        loud.peak = max(loud.peak, v); guard loud.at.timeIntervalSinceNow < -0.09 else { return }
        let l = Voice.loudness(loud.peak); loud.peak = 0
        if l > 0 || loud.sent > 0 { link?.level(n, l); loud.sent = l; loud.at = Date() }
    }

    // MARK: The call

    /// For the window.
    func start(test: URL? = nil) { begin(nil, test: test, sound: nil) }
    private func begin(_ by: (number: Int?, at: Date)?, test: URL?, sound: URL?) {
        guard call == nil else { return }
        // The call before this one may still be ending. Its number mustn't stand for this one.
        if let old = asked, by == nil || by?.number != old.number { link?.show(old.number, .init(.off)) }
        asked = by; shown = nil; waking = false; box = .init(.off); loud = (0, .distantPast, 0); began = Date()
        let c = Call(link: link); call = c; look = .starting
        if let last, last.at.timeIntervalSinceNow > -600 { c.remember(last.what) }; last = nil
        // This object lives as long as the app.
        Task {
            // The first time, macOS asks the user. They may take as long as they like to answer; `start` looks at what they said.
            if sound == nil { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            // The microphone is on while the models load, so that mustn't go on for ever where nobody sees the window.
            let limit = Task { try await Task.sleep(for: .seconds(60)); if self.call === c, self.asked != nil { self.finish("It took too long to get ready.") } }
            defer { limit.cancel() }
            do {
                try await c.start(test: test, sound: sound, microphone: { if self.call === c { self.waking = false; self.look = .listening } }, tell: { self.got($0, c) }, level: { if self.call === c { self.level?($0); self.wave($0) } })
                c.lost = { [weak c] in if let c, self.call === c { self.call = nil; self.look = .off; if !self.endings.isEmpty { self.look = .finishing } } }
            } catch where call === c { call = nil; if let e = c.earlier { last = (Date(), e) }; box.problem = error.localizedDescription; told?(.problem(error.localizedDescription)); look = .off; if !endings.isEmpty { look = .finishing } } catch {}
        }
    }

    /// Ends the call if there is one. The work that is left, if any.
    @discardableResult func finish(_ problem: String? = nil) -> Task<Void, Never>? {
        if let c = call {
            var last = box; last.problem = problem ?? box.problem
            let by = asked, id = ObjectIdentifier(c)
            let begun = began; asked = nil; call = nil; look = .finishing
            endings[id] = (by?.number, Task {
                // "Ending" means that the microphone is off, so it is said only then. Understudy ends this program if it doesn't hear it within two seconds.
                let t = Date()
                await c.end { if let by { last.state = .ending; self.link?.show(by.number, last) }; if self.test == nil { self.checkOff(t, begun) } }
                if let by { last.state = .off; link?.show(by.number, last) }
                // They may be in the next one already.
                if let m = c.memory ?? c.earlier { if let call { call.remember(m) } else { self.last = (Date(), m) } }
                endings[id] = nil; if call == nil, endings.isEmpty { look = .off }
            })
        }
        let left = endings.values.map(\.work); return left.isEmpty ? nil : Task { for t in left { await t.value } }
    }
    /// When the call that is on was begun.
    private var began = Date()
    /// Writes to the log how fast the microphone went off, and whether it stayed off. Only times, nothing of the call.
    private func checkOff(_ t: Date, _ begun: Date) {
        let took = Date().timeIntervalSince(t), lasted = t.timeIntervalSince(begun)
        Task {
            try? await Task.sleep(for: .seconds(3)); if call != nil { return }
            let on = InputDevices.defaultInputID().flatMap { InputDevices.uint32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) }
            logTimes("Talk Back: call ended after %.1f s, microphone off %.2f s later; 3 s after that macOS says it is %@", lasted, took, on.map { $0 == 1 ? "on, for this or another app" : "off" } ?? "unknown")
        }
    }
    /// The same after a task was given: the microphone has to stay off until the key is pressed again.
    private func checkRest() {
        let n = asked?.number
        Task {
            try? await Task.sleep(for: .seconds(3)); guard look == .resting, asked?.number == n else { return }
            let on = InputDevices.defaultInputID().flatMap { InputDevices.uint32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) }
            logTimes("Talk Back: microphone off after a task; 3 s after that macOS says it is %@", on.map { $0 == 1 ? "on, for this or another app" : "off" } ?? "unknown")
        }
    }
    func settings() { call?.settings() }

    private func got(_ e: Conversation.Event, _ c: Call) {
        guard call === c else { if call == nil, case .problem = e { told?(e) }; return }
        // Until the microphone is on again, nothing else may be shown.
        if look == .resting {
            switch e {
            case .awake: waking = false; box.said = ""; look = .listening
            case .saying(let t): box.said = t; show()
            case .listening, .interrupted: box.said = ""; show()
            case .problem(let p): box.problem = p; show()
            // The key was pressed, but the microphone couldn't come on.
            case .resting: waking = false; show()
            case .over: if !waking { finish(box.problem) }
            default: break
            }
            told?(e); return
        }
        switch e {
        case .listening, .interrupted: look = .listening
        case .resting: box.heard = ""; box.said = ""; look = .resting; if test == nil { checkRest() }
        case .over: finish(box.problem)
        case .hearing(let t): box.heard = t; show()
        case .user(let t): box.heard = t; box.said = ""; box.problem = nil; show()
        case .thinking: look = .thinking
        case .speaking: box.said = ""; look = .speaking
        case .saying(let t), .agent(let t, _): box.said = t; show()
        case .problem(let p): box.problem = p; show()
        // The user's key opened the microphone, and there may be no window: it mustn't stay open when they have left.
        // They wanted that, and the goodbye is over.
        case .goodbye: finish()
        case .nobody: if let asked, asked.at.timeIntervalSinceNow < -120 { finish() }
        case .carriedOn, .answered, .said, .dropped, .notMeant, .task, .rest, .awake: break
        }
        told?(e)
    }
}
