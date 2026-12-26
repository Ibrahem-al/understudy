import AVFoundation
import Synchronization

/// The microphone and the speakers of a call.
protocol CallDevices: Loudspeaker {
    func start() throws
    func stop()
    /// The microphone goes off, and is off when this returns, but what the agent says can still be heard. `wake` opens it again.
    func rest()
    func wake() throws
    /// They couldn't be opened any more, so nothing can be said or heard.
    var failed: Bool { get }
}

/// The real microphone and speakers.
///
/// With headphones on, the agent can't hear itself, so it listens through the Mac's own microphone and leaves the headset alone: opening
/// a Bluetooth headset's microphone would turn its sound into call quality. Through speakers, Apple's voice processing removes the
/// agent's voice from what the microphone picks up, so it can still be interrupted.
final class SoundDevices: CallDevices, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.understudy.voice.sound", qos: .userInteractive)
    private let onMic: @Sendable ([Float]) -> Void, onTrouble: @Sendable (String) -> Void
    private var engine: AVAudioEngine?, node: AVAudioPlayerNode?, capture: MicrophoneCapture?, sink: AVAudioSinkNode?, framer: Framer?
    private var observers: [NSObjectProtocol] = [], running = false, restarting = false
    private var converter: AVAudioConverter?
    private static let voice = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private static let ear = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private struct Count { var played = 0, round = 0 }
    private let count = Mutex(Count())
    private(set) var usesEchoCancellation = false
    /// For the sound check: which way to open the devices whatever is plugged in, and how often they were opened.
    var pretendHeadphones: Bool?
    private(set) var opened = 0
    private let marks = Mutex([(String, Date)]())
    var steps: [(String, Date)] { marks.withLock { $0 } }
    private func mark(_ s: String) { marks.withLock { $0.append((s, Date())) } }
    var silent = false

    init(onMic: @escaping @Sendable ([Float]) -> Void, onTrouble: @escaping @Sendable (String) -> Void) { self.onMic = onMic; self.onTrouble = onTrouble }

    /// The plain microphone comes first: that takes a twentieth of a second, and voice processing gives its first sound after almost five. What is said meanwhile isn't lost, and
    /// the agent can't talk yet, so there is no voice of its own to take away. Returns as soon as it listens.
    func start() throws {
        try queue.sync { running = true; stopped.withLock { $0 = false }; do { try openMicrophone() } catch { close(); running = false; throw error } }
        queue.async { [self] in openRest() }
    }
    /// The microphone is off when this returns, even while the rest is still opening: then that isn't started any more.
    func stop() {
        stopped.withLock { $0 = true }
        let runs = live.withLock { $0 }         // waits if it is just being started
        micQueue.sync { capture?.stop(); capture = nil }
        // Nothing takes long on `queue` once the devices are open.
        if runs { queue.sync { running = false; close() } } else { queue.async { [self] in running = false; close() } }
    }
    /// The engine with voice processing has a microphone of its own, so it makes room for one that can only play.
    func rest() {
        resting.withLock { $0 = true }
        let runs = live.withLock { $0 }         // as in `stop`
        micQueue.sync { capture?.stop(); capture = nil }
        if runs { queue.sync { onlyPlay() } } else { queue.async { [self] in onlyPlay() } }
    }
    private func onlyPlay() { guard running, usesEchoCancellation else { return }; usesEchoCancellation = false; closeRest(); openRest() }
    func wake() throws {
        try queue.sync {
            if stopped.withLock({ $0 }) { return }
            guard running else { throw TalkError("The microphone can't be opened right now.") }
            guard resting.withLock({ let was = $0; $0 = false; return was }) else { return }
            if !(pretendHeadphones ?? Self.headphones()) { closeRest() }
            do { try openMicrophone() } catch { resting.withLock { $0 = true }; usesEchoCancellation = false; openRest(); throw error }
        }
        queue.async { [self] in openRest() }
    }
    private let resting = Mutex(false), dead = Mutex(false)
    var failed: Bool { dead.withLock { $0 } }
    /// Whether the engine runs, which has a microphone of its own through speakers.
    private let live = Mutex(false)

    /// The plain microphone has a queue of its own, so that it can be closed at any time. Nothing on it ever waits for `queue`.
    private let micQueue = DispatchQueue(label: "dev.understudy.voice.plain-microphone", qos: .userInteractive), stopped = Mutex(false)
    private func openMicrophone() throws {
        // Another device has turned up while the microphone is off.
        if resting.withLock({ $0 }) { usesEchoCancellation = false; return }
        usesEchoCancellation = !(pretendHeadphones ?? Self.headphones()); handover.withLock { $0 = .init() }
        try micQueue.sync {
            capture?.stop(); capture = nil; if stopped.withLock({ $0 }) || resting.withLock({ $0 }) { return }
            let c = MicrophoneCapture(queue: micQueue)
            try c.start(deviceUID: nil, beforeCallMode: { true }, lost: { [weak self] in self?.queue.async { self?.restart() } }, handler: { [weak self] in if let self, !handover.withLock({ $0.done }) { heard($0) } })
            capture = c
        }
    }
    /// Retries an audio-device operation on `queue` until it succeeds, stops, or runs out of tries.
    static func retry(_ tries: Int, delay: TimeInterval = 0.4, on queue: DispatchQueue, active: @escaping @Sendable () -> Bool, work: @escaping @Sendable () throws -> Void, failed: @escaping @Sendable (Error) -> Void) {
        guard active() else { return }
        do { try work() } catch {
            if tries > 1 { queue.asyncAfter(deadline: .now() + delay) { retry(tries - 1, delay: delay, on: queue, active: active, work: work, failed: failed) } }
            else { failed(error) }
        }
    }
    /// The device may still be busy, for example right after another call.
    private func openRest(tries: Int = 4) {
        Self.retry(tries, on: queue, active: { [weak self] in guard let self else { return false }; return running && !restarting && engine == nil && !stopped.withLock { $0 } }, work: { [weak self] in
            guard let self else { return }
            do {
                try open()
                if !usesEchoCancellation { playWaiting() } else { let e = engine; queue.asyncAfter(deadline: .now() + 4) { [weak self] in if let self, self.engine === e { self.playWaiting() } } }      // no sound from voice processing: talk anyway
            } catch { closeRest(); throw error }
        }, failed: { [weak self] error in
            guard let self else { return }
            close(); running = false; dead.withLock { $0 = true }; onTrouble(error.localizedDescription)
        })
    }
    /// From the plain microphone to the one with voice processing, which gives nothing or silence at first and may stop once more: it takes over when it has run for a quarter
    /// of a second and gives sound (or after a second, if the microphone is muted). Until then the agent doesn't talk, because it would hear itself.
    private struct Handover { var since: Date?, last = Date.distantPast, sounded = false, done = false }
    private let handover = Mutex(Handover()), hearing = NSLock()
    private(set) var tookOver: Date?
    private func processed(_ b: AVAudioPCMBuffer) {
        let sounds = UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)).contains { $0 != 0 }
        let (mine, first) = handover.withLock { h -> (Bool, Bool) in
            if h.done { return (true, false) }
            let now = Date(); if h.since == nil || now.timeIntervalSince(h.last) > 0.1 { h.since = now; mark("it gives something") }; h.last = now; if sounds, !h.sounded { h.sounded = true; mark("it gives sound") }
            let runs = now.timeIntervalSince(h.since!); h.done = runs > (sounds ? 0.25 : 1); return (h.done, h.done)
        }
        if first {
            tookOver = Date(); micQueue.async { [self] in if handover.withLock({ $0.done }) { capture?.stop(); capture = nil } }
            queue.async { [self] in playWaiting() }
        }
        if mine { heard(b) }
    }

    /// Whether the sound goes to something worn on the ears.
    static func headphones() -> Bool {
        guard let out = InputDevices.defaultOutputID() else { return false }
        func read(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
            var a = AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain), v = UInt32(0), n = UInt32(4)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : 0
        }
        if read(out, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) == 0x6864_706E { return true }      // 'hdpn', the headphone jack
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain), n = UInt32(0)
        guard AudioObjectGetPropertyDataSize(out, &a, 0, nil, &n) == noErr, n > 0 else { return false }
        var streams = [AudioStreamID](repeating: 0, count: Int(n) / 4)
        guard AudioObjectGetPropertyData(out, &a, 0, nil, &n, &streams) == noErr else { return false }
        return streams.contains { read($0, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal) == kAudioStreamTerminalTypeHeadphones }
    }

    private func open() throws {
        let e = AVAudioEngine(), n = AVAudioPlayerNode()
        opened += 1
        e.attach(n)
        if usesEchoCancellation {
            let input = e.inputNode
            mark("opening"); try input.setVoiceProcessingEnabled(true); mark("processing on")
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            // Mono: the finished voice only, not the separate microphones. And the speaker side must run at the microphone's rate, or
            // voice processing won't start (error -10875); left alone, the mixer picks 44.1 kHz.
            let rate = input.outputFormat(forBus: 0).sampleRate
            guard rate > 0, let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1), let framer = Framer(sampleRate: rate, handler: { [weak self] in self?.processed($0) }) else { throw TalkError("No microphone is available.") }
            // A sink instead of a tap: a tap hands sound over in tenths of a second, which would delay every reaction.
            let s = AVAudioSinkNode { _, _, list in framer.push(list); return noErr }
            e.attach(s); e.connect(input, to: s, format: f)
            e.connect(e.mainMixerNode, to: e.outputNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
            self.framer = framer; sink = s
        }
        e.connect(n, to: e.mainMixerNode, format: Self.voice)
        e.prepare(); mark("prepared"); 
        try live.withLock { l in if stopped.withLock({ $0 }) || usesEchoCancellation && resting.withLock({ $0 }) { throw CancellationError() }; try e.start(); n.play(); l = true }
        mark("engine runs")
        engine = e; node = n
        observers = [NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self, weak e] _ in self?.queue.async { if let self, let e, self.engine === e { self.changed() } } }]
        if !e.isRunning { throw TalkError("The sound device changed.") }        // before anybody was listening for that
    }

    private func close() {
        micQueue.sync { capture?.stop(); capture = nil }
        // What the loudspeaker drops now hasn't been played: the transcript says how far it got.
        count.withLock { $0.round += 1 }
        closeRest(); hearing.withLock { converter = nil }; waiting = []
        // Whatever was queued is gone, and nothing may wait for it. At the end of the call nothing does.
        if running { count.withLock { $0.played = .max / 2 } }
    }

    private func closeRest() {
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        node?.stop(); engine?.stop(); engine = nil; node = nil; sink = nil; framer = nil; mayTalk = false; live.withLock { $0 = false }
    }

    /// Something about the loudspeaker changed. While the plain microphone listens, it stays on.
    private func changed() {
        guard running, !restarting else { return }
        guard micQueue.sync(execute: { capture != nil }), usesEchoCancellation == !(pretendHeadphones ?? Self.headphones()) else { return restart() }
        closeRest(); if waiting.isEmpty { count.withLock { $0.round += 1; $0.played = .max / 2 } }
        handover.withLock { $0 = .init() }
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.openRest() }
    }

    /// Headphones were put on or taken off, or a device went away.
    private func restart() {
        guard running, !restarting else { return }
        restarting = true
        close()
        reopen(tries: 5)
    }

    private func reopen(tries: Int) {
        queue.asyncAfter(deadline: .now() + 0.4) { [self] in
            Self.retry(tries, on: queue, active: { [self] in if !running { restarting = false; return false }; return true }, work: { [self] in
                try openMicrophone(); restarting = false; openRest()
            }, failed: { [self] error in
                restarting = false; close(); running = false; dead.withLock { $0 = true }; onTrouble(error.localizedDescription)
            })
        }
    }

    /// To 16 kHz mono, with one converter for the whole stream so nothing clicks between portions.
    private func heard(_ b: AVAudioPCMBuffer) {
        if stopped.withLock({ $0 }) || resting.withLock({ $0 }) { return }
        hearing.lock(); defer { hearing.unlock() }
        if converter?.inputFormat != b.format { converter = AVAudioConverter(from: b.format, to: Self.ear) }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: Self.ear, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 16_000 / b.format.sampleRate) + 64) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return b
        }
        if out.frameLength > 0 { onMic(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))) }
    }

    // MARK: - Loudspeaker

    var played: Int { count.withLock { $0.played } }

    func play(_ samples: [Float]) {
        queue.async { [self] in
            if running, !mayTalk { waiting.append(samples) } else { schedule(samples) }
        }
    }
    /// What was to be played before the loudspeaker was ready.
    private var waiting: [[Float]] = [], mayTalk = false
    private func playWaiting() { guard node != nil else { return }; mayTalk = true; let w = waiting; waiting = []; w.forEach(schedule) }
    private func schedule(_ samples: [Float]) {
        guard let node, !samples.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: Self.voice, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        b.frameLength = AVAudioFrameCount(samples.count)
        if silent { b.floatChannelData![0].update(repeating: 0, count: samples.count) } else { samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) } }
        let round = count.withLock { $0.round }
        node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.count.withLock { if $0.round == round { $0.played += samples.count } } }
    }

    func silence() {
        count.withLock { $0.round += 1; $0.played = 0 }
        queue.async { [self] in
            waiting = []
            guard let node else { return }
            let v = node.volume
            for i in 1...4 { node.volume = v * (1 - Float(i) / 4); usleep(6_000) }      // a very short fade, so stopping doesn't click
            node.stop(); node.volume = 1; node.play()
        }
    }

    func volume(_ v: Float) {
        queue.async { [self] in
            guard let node, node.volume != v else { return }
            let from = node.volume
            for i in 1...5 { node.volume = from + (v - from) * Float(i) / 5; usleep(8_000) }
        }
    }
}
