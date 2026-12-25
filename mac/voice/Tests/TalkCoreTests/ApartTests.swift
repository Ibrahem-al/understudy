import Testing
@testable import TalkCore

struct ApartTests {
    /// A test version crashed in every real group call: a turn's end plus its margin lay beyond the end of the sound.
    @Test func turnsMayReachPastBothEndsOfTheSound() {
        let n = 16_000, mix = (0..<n).map { Float($0 % 80) / 800 }
        for r in [n - 100..<n, n - 100..<n + 9_000, n + 5_000..<n + 9_000, -9_000 ..< -5_000, -9_000..<100, 0..<0, -9_000..<n + 9_000] {
            let y = Apart.part(of: 1, mix, [1: [0..<n], 2: [r]], pulled: [1: mix, 2: mix]), z = Apart.part(of: 2, mix, [1: [0..<n], 2: [r]], pulled: [:])
            #expect(y.count == n && z.count == n && (y + z).allSatisfy(\.isFinite))
        }
    }

    @Test func anySoundAndAnyTurnsAreFine() {
        var dice = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            let n = [0, 1, 300, 1_700, 12_000].randomElement(using: &dice)!, mix = (0..<n).map { _ in Float.random(in: -0.1...0.1, using: &dice) }
            let talk = Dictionary(uniqueKeysWithValues: (1...3).map { v in (v, (0..<Int.random(in: 0...3, using: &dice)).map { _ in let a = Int.random(in: -8_000...n + 8_000, using: &dice); return a..<a + Int.random(in: 0...9_000, using: &dice) }) })
            for v in 1...4 { let y = Apart.part(of: v, mix, talk, pulled: [2: mix]); #expect(y.count == n && y.allSatisfy(\.isFinite)) }
        }
    }

    @Test func aloneItStaysAsItIsAndWhereSomebodyDoesNotTalkItIsSilent() {
        let n = 48_000, mix = (0..<n).map { Float($0 % 80) / 800 }, y = Apart.part(of: 1, mix, [1: [0..<16_000], 2: [32_000..<48_000]], pulled: [:])
        #expect(y[4_000..<12_000].elementsEqual(mix[4_000..<12_000])); #expect(y[36_000...].allSatisfy { $0 == 0 })
    }
}
