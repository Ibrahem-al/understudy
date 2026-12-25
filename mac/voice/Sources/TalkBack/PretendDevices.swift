import AVFoundation
import Synchronization

/// For tests of a whole call without a sound and without the microphone: hears a file at normal speed, and then silence. What the agent says goes into another file.
/// While the "microphone" is off, the file waits, so what comes next in it is what they say when they have opened it again.
final class PretendDevices: CallDevices, @unchecked Sendable {
    private let hears: [Float], keeps: URL, onMic: @Sendable ([Float]) -> Void, tape = Simulation.Tape(), running = Mutex(false), off = Mutex(false)
    init(hears: [Float], keeps: URL, onMic: @escaping @Sendable ([Float]) -> Void) { (self.hears, self.keeps, self.onMic) = (hears, keeps, onMic) }

    func start() {
        running.withLock { $0 = true }
        Thread.detachNewThread { [self] in
            let began = Date(); var at = 0
            for n in 0... {
                Thread.sleep(until: began.addingTimeInterval(Double(n + 1) * 0.02))
                guard running.withLock({ $0 }) else { return }
                // A real room is never fully silent.
                if !off.withLock({ $0 }) { onMic((at..<at + 320).map { ($0 < hears.count ? hears[$0] : 0) + .random(in: -0.0008...0.0008) }); at += 320 }; tape.advance(480)
            }
        }
    }
    func stop() {
        guard running.withLock({ let was = $0; $0 = false; return was }) else { return }
        let all = tape.track(), f = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        guard !all.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(all.count)), let file = try? AVAudioFile(forWriting: keeps, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]) else { return }
        b.frameLength = AVAudioFrameCount(all.count); all.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: all.count) }; try? file.write(from: b)
    }
    var failed: Bool { false }
    func rest() { off.withLock { $0 = true } }
    func wake() { off.withLock { $0 = false } }
    func play(_ samples: [Float]) { tape.play(samples) }
    func silence() { tape.silence() }
    func volume(_ v: Float) { tape.volume(v) }
    var played: Int { tape.played }
}
