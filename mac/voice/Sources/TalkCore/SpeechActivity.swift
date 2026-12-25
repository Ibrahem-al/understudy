import Foundation

/// (How loud you talk also caps what counts as the room. A call has minutes
/// with only the room to hear, and a fan would pass for a voice once the last words are long enough ago.) Tells whether you're talking or pausing, also in a noisy room.
///
/// Fans and traffic are mostly a low rumble, which can be louder than a soft voice. Without the rumble, what's left of
/// the noise is weak and steady, so the quietest 0.1 s of the last seconds shows how loud the room itself is, and even a
/// soft last word stands out from it.
///
/// Every answer looks back at those seconds with what's known by now: a soft word can pass for silence right after
/// loud ones, but not anymore once the actual silence was heard.
public struct SpeechActivity: Sendable {
    private static let frame = 0.02
    /// Frames to look back: 10 s.
    private static let memory = 500
    /// Frames that are also judged together: 0.1 s. Noise is even steadier over that time, a voice isn't.
    private static let window = 5
    /// Quieter than this is silence in any room.
    private static let floor: Float = 0.0008

    public let sampleRate: Double
    private let frameLength: Int
    private var filter: HighPass
    /// The frame that isn't complete yet.
    private var energy: Float = 0
    private var count = 0
    /// Energy of the latest frames, oldest first.
    private var recent: [Float] = []
    /// A microphone starts with silence and a short fade-in, which say nothing about the room.
    private var starting = 5
    /// How loud you talk: follows louder sound within a few syllables (a click barely moves it), fades slowly.
    private var speech: Float = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        frameLength = max(1, Int(sampleRate * Self.frame))
        filter = HighPass(cutoff: 300, sampleRate: sampleRate)
        recent.reserveCapacity(Self.memory * 2)
    }

    public mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        for sample in samples {
            let value = filter.next(sample)
            energy += value * value
            count += 1
            if count == frameLength { endFrame() }
        }
    }

    /// How long it has been quiet, up to now. Looks back 10 s at most.
    public var quietFor: TimeInterval { Double(quietFrames) * Self.frame }

    /// Whether nothing was said in the last `samples` samples. False if that's too long ago to know.
    public func isQuiet(last samples: Int) -> Bool {
        let frames = (max(0, samples - count) + frameLength - 1) / frameLength
        return frames == 0 ? energy / Float(frameLength) < limits.frame : quietFrames >= frames
    }

    /// Whether that quiet is surely the room, and not a soft word that's still going on: it was as quiet a few times
    /// before, or it's so quiet that nothing could change the answer anymore, or it stays the same for longer than any
    /// word (0.7 s).
    public var knowsRoom: Bool {
        let windows = windows, limits = limits
        guard !windows.isEmpty, limits != self.limits(room: 0) else { return !windows.isEmpty }
        let quiet = quietFrames
        return quiet >= 35 || windows.dropLast(quiet).count { $0 < Double(limits.window) } >= 3
    }

    /// Whether anything was said in the last 10 s.
    public var heardSomething: Bool { quietFrames < min(recent.count, Self.memory) }

    private var quietFrames: Int {
        let limits = limits, frames = recent.suffix(Self.memory)
        // The frame under way counts as soon as it's too loud for a quiet one.
        guard energy / Float(frameLength) < limits.frame else { return 0 }
        var quiet = 0, sum = 0.0
        for i in frames.indices.reversed() {
            guard frames[i] < limits.frame else { break }
            sum += Double(frames[i])
            if quiet >= Self.window { sum -= Double(frames[i + Self.window]) }
            if quiet >= Self.window - 1, sum >= Double(limits.window) * Double(Self.window) {
                // Too loud together: the quiet starts after the last one that's to blame.
                let last = frames[i..<i + Self.window].lastIndex { $0 >= limits.window } ?? i
                return quiet - (last - i)
            }
            quiet += 1
        }
        return quiet
    }

    /// The most energy a quiet frame, and a quiet window on average, can have.
    private var limits: (frame: Float, window: Float) { limits(room: Float(max(0, windows.min() ?? 0))) }

    private func limits(room: Float) -> (frame: Float, window: Float) {
        func limit(_ overRoom: Float, _ least: Float) -> Float {
            let level = max(Self.floor, room.squareRoot() * overRoom, speech * least)
            return level * level
        }
        return (limit(2, 0.03), limit(1.4, 0.02))
    }

    /// The average energy of every 0.1 s in the last 10 s.
    private var windows: [Double] {
        let frames = recent.suffix(Self.memory)
        var windows: [Double] = [], sum = 0.0, inARow = 0
        windows.reserveCapacity(frames.count)
        for i in frames.indices {
            // A microphone that's muted or cuts out says nothing about the room.
            guard frames[i] > 1e-10 else { (sum, inARow) = (0, 0); continue }
            sum += Double(frames[i])
            inARow += 1
            if inARow > Self.window { sum -= Double(frames[i - Self.window]) }
            if inARow >= Self.window { windows.append(sum / Double(Self.window)) }
        }
        return windows
    }

    private mutating func endFrame() {
        let mean = energy / Float(count), loudness = mean.squareRoot()
        energy = 0
        count = 0
        if starting > 0 {
            if loudness > 1e-5 { starting -= 1 }
            return
        }
        if recent.count == Self.memory * 2 { recent.removeFirst(Self.memory) }
        recent.append(mean)
        speech += (loudness - speech) * (loudness > speech ? 0.065 : 0.0007) // within 0.3 s, over 30 s
    }

    /// Second-order Butterworth.
    private struct HighPass: Sendable {
        private let gain, b1, b2: Double
        private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        init(cutoff: Double, sampleRate: Double) {
            let w = tan(.pi * cutoff / sampleRate), q = 2.0.squareRoot()
            gain = 1 / (1 + q * w + w * w)
            b1 = 2 * (w * w - 1) * gain
            b2 = (1 - q * w + w * w) * gain
        }

        mutating func next(_ sample: Float) -> Float {
            let x = Double(sample)
            let y = gain * (x - 2 * x1 + x2) - b1 * y1 - b2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return Float(y)
        }
    }
}
