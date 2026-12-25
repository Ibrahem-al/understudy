import Accelerate
import CoreML

/// Pulls one person's voice out of a mix of voices, given a few seconds of that person alone (PS4, on the CPU).
/// 16 kHz mono in and out, and everything stays where it was in time.
final class OneVoice: @unchecked Sendable {
    private let embedder: MLModel, separator: MLModel
    /// How much sound the separator takes at once: 4 s.
    let chunk: Int; private let frames: Int
    private static let bins = 257, size = 512, hop = 128
    private static let hann: [Float] = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(size)) }

    init(folder: URL) throws {
        let c = MLModelConfiguration(); c.computeUnits = .cpuOnly
        embedder = try MLModel(contentsOf: folder.appending(path: "PS4Voice.mlmodelc"), configuration: c)
        separator = try MLModel(contentsOf: folder.appending(path: "PS4Separator4s.mlmodelc"), configuration: c)
        frames = separator.modelDescription.inputDescriptionsByName["spectrum_ri"]?.multiArrayConstraint?.shape.last?.intValue ?? 501; chunk = (frames - 1) * Self.hop
    }

    /// What someone's voice is like.
    struct Print: @unchecked Sendable { fileprivate let values: MLMultiArray }
    /// From at least half a second of them alone. More, up to 8 s, is better.
    func voice(of alone: [Float]) throws -> Print? {
        guard alone.count >= 8_000 else { return nil }
        // Always the same length, the newest 8 s, or less than that over and over. Core ML keeps up to 40 MB for every length it has seen.
        let whole = 16_000 * 8, new = Array(alone.suffix(whole)), f = Self.bands((0..<whole).map { new[$0 % new.count] })
        let n = f.count / 80, a = try MLMultiArray(shape: [1, n as NSNumber, 80], dataType: .float16)
        a.withUnsafeMutableBufferPointer(ofType: Float16.self) { p, st in for t in 0..<n { for b in 0..<80 { p[t * st[1] + b * st[2]] = Float16(f[t * 80 + b]) } } }
        return try embedder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["fbank": a])).featureValue(for: "speaker_embedding")?.multiArrayValue.map(Print.init)
    }

    /// That person's part of `mix`. Works in pieces of 4 s, so 4 s costs as much as 1 s. One piece at a time, whoever asks: each takes a good
    /// 100 MB while it's worked on.
    func extract(_ mix: [Float], voice: Print) async throws -> [Float] {
        let fade = 16_000, step = chunk - fade, last = max(0, mix.count - chunk)
        var out = [Float](repeating: 0, count: mix.count)
        // Every piece but the first starts a second before the one before it ends, and the last one ends with the mix.
        for (n, s) in (Array(stride(from: 0, to: last, by: step)) + [last]).enumerated() {
            let part = Array(mix[s..<min(mix.count, s + chunk)])
            let p: [Float] = try await withCheckedThrowingContinuation { done in
                queue.async { let r = Result { try autoreleasepool { try self.piece(part, voice.values) } }; malloc_zone_pressure_relief(nil, 0); done.resume(with: r) }
            }
            let from = n * step       // from where on this piece counts
            for i in max(from, s)..<min(mix.count, s + chunk) { let k = n == 0 ? 1 : min(1, Float(i - from) / Float(fade)); out[i] = out[i] * (1 - k) + p[i - s] * k }
        }
        return out
    }
    private let queue = DispatchQueue(label: "dev.understudy.voice.onevoice", qos: .userInitiated)

    private func piece(_ x: [Float], _ voice: MLMultiArray) throws -> [Float] {
        let half = Self.size / 2, y = x + [Float](repeating: 0, count: chunk - x.count)
        let padded = (0..<half).map { y[half - $0] } + y + (0..<half).map { y[chunk - 2 - $0] }
        let spec = try MLMultiArray(shape: [1, 2, Self.bins as NSNumber, frames as NSNumber], dataType: .float16)
        let fwd = try vDSP.DiscreteFourierTransform(count: Self.size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        let zero = [Float](repeating: 0, count: Self.size)
        spec.withUnsafeMutableBufferPointer(ofType: Float16.self) { p, st in
            for t in 0..<frames {
                let r = fwd.transform(real: vDSP.multiply(padded[t * Self.hop..<t * Self.hop + Self.size], Self.hann), imaginary: zero)
                for b in 0..<Self.bins { p[b * st[2] + t * st[3]] = Float16(r.real[b]); p[st[1] + b * st[2] + t * st[3]] = Float16(r.imaginary[b]) }
            }
        }
        guard let est = try separator.prediction(from: MLDictionaryFeatureProvider(dictionary: ["spectrum_ri": spec, "speaker_embedding": voice])).featureValue(for: "estimated_spectrum_ri")?.multiArrayValue else { return x }
        let inv = try vDSP.DiscreteFourierTransform(count: Self.size, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
        var out = [Float](repeating: 0, count: chunk + Self.size), weight = out
        est.withUnsafeBufferPointer(ofType: Float16.self) { p in
            let st = est.strides.map(\.intValue); var re = zero, im = zero
            for t in 0..<frames {
                for b in 0..<Self.bins { re[b] = Float(p[b * st[2] + t * st[3]]); im[b] = Float(p[st[1] + b * st[2] + t * st[3]]); if b > 0, b < half { re[Self.size - b] = re[b]; im[Self.size - b] = -im[b] } }
                im[0] = 0; im[half] = 0
                let r = inv.transform(real: re, imaginary: im).real
                for i in 0..<Self.size { out[t * Self.hop + i] += r[i] / Float(Self.size) * Self.hann[i]; weight[t * Self.hop + i] += Self.hann[i] * Self.hann[i] }
            }
        }
        return (0..<chunk).map { out[$0 + half] / max(weight[$0 + half], 1e-6) }
    }

    /// 80 mel bands every 8 ms, made exactly the way they were for its training, each band centred on zero.
    private static func bands(_ x: [Float]) -> [Float] {
        guard x.count > size, let dft = try? vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let half = size / 2, n = x.count / hop + 1, y = x.indices.map { x[$0] - 0.97 * x[$0 == 0 ? 1 : $0 - 1] }
        let padded = (0..<half).map { y[half - $0] } + y + (0..<half).map { y[y.count - 2 - $0] }
        let window = (0..<size).map { 0.54 - 0.46 * cos(2 * .pi * Float($0) / Float(size)) }, zero = [Float](repeating: 0, count: size)
        func mel(_ f: Float) -> Float { 2595 * log10(1 + f / 700) }
        let lo = mel(20), step = (mel(8_000) - lo) / 81, edge = (0..<82).map { 700 * (powf(10, (lo + Float($0) * step) / 2595) - 1) }
        let bank = (0..<80).map { b in (0..<bins).map { k in let f = Float(k) * 31.25; return max(0, min((f - edge[b]) / (edge[b + 1] - edge[b]), (edge[b + 2] - f) / (edge[b + 2] - edge[b + 1]))) } }
        var out = [Float](); out.reserveCapacity(n * 80)
        for t in 0..<n {
            let r = dft.transform(real: vDSP.multiply(padded[t * hop..<t * hop + size], window), imaginary: zero)
            let power = (0..<bins).map { r.real[$0] * r.real[$0] + r.imaginary[$0] * r.imaginary[$0] }
            for b in bank { out.append(log(vDSP.dot(b, power) + 1e-8)) }
        }
        for b in 0..<80 { var s: Float = 0; for t in 0..<n { s += out[t * 80 + b] }; s /= Float(n); for t in 0..<n { out[t * 80 + b] -= s } }
        return out
    }
}
