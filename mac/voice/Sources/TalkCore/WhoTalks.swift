import Foundation

/// Something one person said. Person 1 is whoever was heard first; 0 is a voice too short to tell yet.
public struct Line: Equatable, Sendable, Codable {
    public var person: Int, text: String
    /// When they started saying it, in ms since the call began.
    public var start: Int
    public init(person: Int, text: String, start: Int = 0) { self.person = person; self.text = text; self.start = start }

    /// The way the language models and the window get it. Labels only when there is more than one person.
    public static func render(_ lines: [Line], labels: Bool) -> String {
        labels ? lines.map { ($0.person == 0 ? "Someone" : "Person \($0.person)") + ": " + $0.text }.joined(separator: "\n") : lines.map(\.text).joined(separator: " ")
    }
    /// All of it in one piece, if one person said it. Otherwise nothing: nobody can tell then whose words count.
    public static func ofOne(_ lines: [Line]) -> String {
        let all = lines.filter { !$0.text.isEmpty }
        return Set(all.map(\.person)).count == 1 ? all.map(\.text).joined(separator: " ") : ""
    }
    /// What they answered: `carried` was meant for it and has had no answer yet, and `undecided` is what they said before a short pause, or somebody else. Among several people that stays out.
    public static func answer(_ carried: [Line], _ undecided: [Line], _ new: [Line], several: Bool) -> String { ofOne(carried + (several ? [] : undecided) + new) }
    /// What it says, without the numbers people are known by. They are only for the models, but now and then one says "Person 2" out loud.
    public static func withoutLabels(_ said: String) -> String {
        guard said.contains("Person ") else { return said }
        var t = said.replacing(#/^\s*Person \d+[,:!.]\s*/#, with: "").replacing(#/,\s*Person \d+(?=[,.!?;:—-]|\s*$)/#, with: "").replacing(#/\bPerson \d+\b/#, with: "one of you")
        if let a = said.first(where: { !$0.isWhitespace }), a.isUppercase, let b = t.first { t = b.uppercased() + t.dropFirst() }
        return t
    }
    /// One line per change of speaker.
    public static func joined(_ lines: [Line]) -> [Line] {
        lines.reduce(into: []) { r, l in
            if l.text.isEmpty { return }
            if let last = r.last, last.person == l.person { r[r.count - 1].text += " " + l.text } else { r.append(l) }
        }
    }
}

/// Who talks when, in ms since the call began, as the speaker tracker reports it.
public struct WhoTalks: Sendable {
    public struct Stretch: Equatable, Sendable {
        public var start: Int, end: Int, voice: Int
        public init(_ start: Int, _ end: Int, _ voice: Int) { self.start = start; self.end = end; self.voice = voice }
        public var length: Int { end - start }
        func overlap(_ o: Stretch) -> Int { max(0, min(end, o.end) - max(start, o.start)) }
    }

    /// The tracker has judged everything up to here.
    public private(set) var judged = 0
    public private(set) var stretches: [Stretch] = []
    /// The tracker's voices that are surely a person, in the order they became one. A cough or an echo can look like a new voice for a moment.
    public private(set) var people: [Int] = []
    public init() {}

    public var several: Bool { people.count > 1 }
    public func person(_ voice: Int) -> Int { (people.firstIndex(of: voice) ?? -1) + 1 }

    /// The tracker sends the last minute every time: what's older is settled.
    public mutating func update(judged: Int, lastMinute: [Stretch]) {
        self.judged = judged
        stretches.removeAll { $0.end > judged - 60_000 }
        stretches += lastMinute
        for v in Set(lastMinute.map(\.voice)).sorted() where !people.contains(v) {
            if stretches.filter({ $0.voice == v }).reduce(0, { $0 + $1.length }) >= 1_000 { people.append(v) }
        }
    }

    public func someone(from a: Int, to b: Int) -> Bool { stretches.contains { $0.start < b && $0.end > a } }
    /// Someone is talking right at the point judged last. Since when?
    public var talkingSince: Int? { stretches.filter { $0.end >= judged - 20 }.map(\.start).min() }
    public var lastVoice: Int? { stretches.map(\.end).max() }
    /// Since then others have been talking for a second or more, or a video, and none of these voices have said a thing.
    public func onlyOthers(than voices: Set<Int>, since t: Int) -> Bool {
        guard !voices.isEmpty else { return false }
        func time(_ s: [Stretch]) -> Int { s.reduce(0) { $0 + max(0, $1.end - max($1.start, t)) } }
        return time(stretches.filter { voices.contains($0.voice) }) < 150 && time(stretches.filter { !voices.contains($0.voice) }) >= 1_000
    }
    /// Since then others have been talking for a second or more, or a video, and this voice hasn't said a thing.
    public func onlyOthers(than voice: Int, since t: Int) -> Bool { onlyOthers(than: [voice], since: t) }

    /// What everybody said, one entry per person and turn, by start time. Short breaks inside a sentence don't end a turn, but a long one is
    /// cut at a pause every 12 s or so, so that it can be read while they still talk. Only what is near the end can still change.
    public func turns(from a: Int = 0, to b: Int = .max) -> [Stretch] {
        var out: [Stretch] = [], latest: [Int: (index: Int, end: Int)] = [:]
        for s in stretches.sorted(by: { ($0.start, $0.voice) < ($1.start, $1.voice) }) {
            var s = s
            if let l = latest[s.voice], s.start - l.end < 700, max(s.end, l.end) - out[l.index].start <= 12_000 { out[l.index].end = max(l.end, s.end); latest[s.voice]!.end = out[l.index].end; continue }
            while s.length > 20_000 { out.append(Stretch(s.start, s.start + 15_000, s.voice)); s.start += 15_000 }
            out.append(s); latest[s.voice] = (out.count - 1, s.end)
        }
        return out.filter { $0.length > 150 && $0.start < b && $0.end > a }.sorted { ($0.start, $0.voice) < ($1.start, $1.voice) }
    }
    /// Where everybody talks between two samples of the call, in samples from the first.
    public func talk(from a: Int, to b: Int) -> [Int: [Range<Int>]] {
        stretches.reduce(into: [:]) { r, s in let x = max(a, s.start * 16), y = min(b, s.end * 16); if y > x { r[s.voice, default: []].append(x - a..<y - a) } }
    }
    /// Someone else talks at the same time as this turn, for more than a moment.
    public static func collides(_ turn: Stretch, in turns: [Stretch]) -> Bool { turns.contains { $0.voice != turn.voice && $0.overlap(turn) > 250 } }

    /// The parts between two moments where only this voice is heard, with a margin to the others.
    public func alone(_ voice: Int, from a: Int, to b: Int) -> [Range<Int>] {
        var free = stretches.filter { $0.voice == voice && $0.start < b && $0.end > a }.map { max(a, $0.start)..<min(b, $0.end) }
        for o in stretches where o.voice != voice && o.end + 100 > a && o.start - 100 < b {
            let lo = o.start - 100, hi = o.end + 100
            free = free.flatMap { r in [r.lowerBound..<max(r.lowerBound, min(r.upperBound, lo)), min(r.upperBound, max(r.lowerBound, hi))..<r.upperBound].filter { !$0.isEmpty } }
        }
        return free.filter { $0.count >= 100 }
    }
}

/// Decides what counts as somebody talking. In a quiet room any clear sound does, at once. In a noisy one (music, a café) only what the
/// speaker tracker takes for a voice nearby, a third of a second later.
public struct VoiceGate {
    private var waiting: [(t: Int, loud: Bool)] = [], empty: [(t: Int, loud: Bool)] = []
    public private(set) var noisy = false
    private var full = false, found = false, quiet = 0, looked: (words: String, at: Double, began: Double)?
    public init() {}

    /// A sound goes on, or comes again and again, and the speaker tracker has noticed nobody in 0.4 s of it, or in a whole second if it hasn't noticed anybody since it began. Then the ears should look.
    /// What it hasn't judged yet says nothing: they may have gone on speaking after a pause. `began`: when the sound began.
    public func isDoubtful(since began: Double, _ who: WhoTalks) -> Bool {
        let from = Int(began * 1000), n = (who.lastVoice ?? 0) > from ? 20 : 50, last = empty.suffix(n)
        return !noisy && quiet < 25 && last.count == n && last.first!.t >= max(from, who.judged - 300 - n * 20) && last.count { $0.loud } * 5 >= n
    }
    /// What the ears have found then. No words, or twice the same, half a second apart, and somebody whom the tracker has noticed: then it is a noise from now on, until it has been quiet for half a second.
    /// Words of somebody the tracker hasn't noticed at all are a soft voice, and then it says nothing about when they stopped.
    /// Without this it takes some seconds until the room counts as noisy.
    public mutating func isNoise(_ words: String, at t: Double, since began: Double, _ who: WhoTalks) -> Bool {
        if !words.isEmpty {
            guard let l = looked, l.began == began, TurnTaker.same(words, l.words) else { looked = (words, t, began); return false }
            guard t - l.at >= 0.45, (who.lastVoice ?? 0) > Int(began * 1000) else { return false }
        }
        looked = nil; found = true; noisy = true; return true
    }

    /// One 20 ms reading. `since`: in a noisy room, when the last person stopped talking.
    public mutating func judge(loud: Bool, at t: Double, _ who: WhoTalks) -> (voice: Bool, since: Double?) {
        let ms = Int(t * 1000)
        waiting.append((ms, loud)); quiet = loud ? 0 : quiet + 1; if quiet >= 25 { found = false }
        // Without a tracker, or when it has fallen behind, loudness has to do.
        guard who.judged > 0, ms - who.judged < 1_500 else { if waiting.count > 100 { waiting.removeFirst() }; full = false; found = false; noisy = false; return (loud, nil) }
        // How loud is it while nobody talks?
        var n = 0
        while n < waiting.count, waiting[n].t <= who.judged - 200 { if !who.someone(from: waiting[n].t - 200, to: waiting[n].t + 200) { empty.append(waiting[n]) }; n += 1 }
        waiting.removeFirst(n)
        if let old = empty.first, old.t < who.judged - 20_000 { empty.removeFirst() }
        full = empty.count >= 25 && Double(empty.count { $0.loud }) > Double(empty.count) * (full ? 0.12 : 0.25); noisy = full || found
        guard noisy else { return (loud, nil) }
        return (who.talkingSince != nil, who.lastVoice.map { Double($0) / 1000 })
    }
}
