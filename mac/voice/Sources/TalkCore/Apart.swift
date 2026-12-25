import Accelerate

/// Makes the most of what `OneVoice` got for everybody who talks at the same time. It often lets some of the others through, or gives the same voice
/// for two people. So all the results compete for every frequency, and the rest goes by who talks when.
public enum Apart {
    /// Where everybody talks, in samples from the start of the sound.
    public typealias Talk = [Int: [Range<Int>]]

    /// One person's part of `mix`: as it is where they talk alone, silent where they don't talk, and their share where several do.
    /// `pulled`: everybody's voice as `OneVoice` got it, as long as `mix`. Anybody missing counts with the sound as it is.
    public static func part(of voice: Int, _ mix: [Float], _ talk: Talk, pulled: [Int: [Float]]) -> [Float] {
        let n = mix.count, on = talk.mapValues { gate($0, n, margin: 2_400) }
        func alone(_ v: Int) -> [Float] { vDSP.multiply(on[v]!, gate(talk.filter { $0.key != v }.flatMap(\.value), n, margin: 1_600).map { 1 - $0 }) }
        /// a where w is 0, b where it is 1.
        func blend(_ a: [Float], _ b: [Float], _ w: [Float]) -> [Float] { vDSP.add(a, vDSP.multiply(vDSP.subtract(b, a), w)) }
        let voices = talk.keys.sorted(); guard let mine = voices.firstIndex(of: voice) else { return mix }
        let tracks = voices.map { v in vDSP.multiply(blend(pulled[v] ?? mix, mix, alone(v)), on[v]!) }
        return vDSP.multiply(blend(share(mix, tracks, mine), mix, alone(voice)), on[voice]!)
    }

    /// 1 in these ranges and `margin` around them, with soft edges of 60 ms.
    private static func gate(_ ranges: [Range<Int>], _ n: Int, margin: Int) -> [Float] {
        var out = [Float](repeating: 0, count: n), whole: [Range<Int>] = []
        for r in ranges.map({ $0.lowerBound - margin..<$0.upperBound + margin }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let l = whole.last, r.lowerBound <= l.upperBound { whole[whole.count - 1] = l.lowerBound..<max(l.upperBound, r.upperBound) } else { whole.append(r) }
        }
        func edge(_ at: Int, _ sign: Float) {
            for i in max(0, min(n, at - 480))..<max(0, min(n, at + 480)) { let u = Float(i - at) / 480; out[i] += sign * 0.5 * (1 + u + sin(.pi * u) / .pi) }
            if at + 480 < n { for i in max(0, at + 480)..<n { out[i] += sign } }
        }
        for r in whole { edge(r.lowerBound, 1); edge(r.upperBound, -1) }
        return vDSP.clip(out, to: 0...1)
    }

    /// `mix` with every frequency turned down to what track number `mine` has of it, compared with all tracks.
    private static func share(_ mix: [Float], _ tracks: [[Float]], _ mine: Int) -> [Float] {
        let size = 512, hop = 128, half = size / 2, n = mix.count, frames = n / hop + 2
        guard let fwd = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self),
              let inv = try? vDSP.DiscreteFourierTransform(count: size, direction: .inverse, transformType: .complexComplex, ofType: Float.self) else { return tracks[mine] }
        let hann = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(size)) }, zero = [Float](repeating: 0, count: size)
        func padded(_ x: [Float]) -> [Float] { [Float](repeating: 0, count: half) + x + [Float](repeating: 0, count: size + hop) }
        let x = padded(mix), t = tracks.map(padded); var out = [Float](repeating: 0, count: n + 2 * size + hop), weight = out
        for f in 0..<frames {
            let at = f * hop, r = at..<at + size
            func strength(_ s: [Float]) -> [Float] { let z = fwd.transform(real: vDSP.multiply(s[r], hann), imaginary: zero); return vDSP.hypot(z.real, z.imaginary) }
            let sizes = t.map(strength), all = sizes.reduce([Float](repeating: 1e-4, count: size)) { vDSP.add($0, $1) }, gain = vDSP.divide(sizes[mine], all)
            let z = fwd.transform(real: vDSP.multiply(x[r], hann), imaginary: zero)
            let y = vDSP.multiply(inv.transform(real: vDSP.multiply(z.real, gain), imaginary: vDSP.multiply(z.imaginary, gain)).real, hann)
            for i in 0..<size { out[at + i] += y[i] / Float(size); weight[at + i] += hann[i] * hann[i] }
        }
        return (0..<n).map { out[$0 + half] / max(weight[$0 + half], 1e-6) }
    }
}
