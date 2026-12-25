import Foundation

/// Where a long piece of speech can be cut without going through a word.
public enum QuietSpot {
    /// The end if it is quiet there, and otherwise the quietest tenth of a second in the last five seconds. In samples at 16 kHz.
    public static func last(in sound: [Float]) -> Int {
        let long = 1_600, step = 320
        guard sound.count >= 2 * long else { return sound.count }
        func strength(_ a: Int) -> Float { (sound[a..<(a + long)].reduce(0) { $0 + $1 * $1 } / Float(long)).squareRoot() }
        let end = sound.count - long, starts = stride(from: end, through: max(0, sound.count - 80_000), by: -step).map { ($0, strength($0)) }
        guard let quietest = starts.min(by: { $0.1 < $1.1 }), let loudest = starts.map(\.1).max() else { return sound.count }
        // Barely louder than the quietest, or next to nothing beside the voice.
        return starts[0].1 <= max(quietest.1 * 1.5, loudest * 0.05) ? sound.count : quietest.0 + long / 2
    }
}
