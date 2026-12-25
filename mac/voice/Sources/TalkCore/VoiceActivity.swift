import Foundation

/// Voice or no voice, one answer per 20 ms of 16 kHz audio.
public struct VoiceActivity {
    private var activity = SpeechActivity(sampleRate: 16_000), frames = 0
    public init() {}

    public mutating func isVoice(_ frame: ArraySlice<Float>) -> Bool {
        // A microphone that is still warming up sends nothing at all, which says nothing about the room.
        guard frames > 0 || frame.contains(where: { abs($0) > 0.00002 }) else { return false }
        frame.withUnsafeBufferPointer { activity.add($0) }
        frames += 1
        // The first 0.3 s only show how loud the room is.
        return frames > 15 && activity.heardSomething && activity.quietFor == 0
    }
}
