import AVFoundation
import CoreML
import Speech
import Synchronization
import TalkCore

protocol WordReader: AnyObject, Sendable {
    func transcribe(_ samples: [Float], limit: Double) async throws -> String
    func stop()
}
extension VoiceEngine: WordReader {}

/// Live speech recognition on this Mac, with NVIDIA's Parakeet model, or Apple's if Parakeet isn't there or fails. It keeps the last 40
/// seconds or more of 16 kHz mono sound and reads a whole utterance in one go whenever the words are needed. That hears every word in its context and costs nothing in silence. (Streaming the sound in and
/// asking for early results cuts sentences up and loses words at the cuts.) With Apple's model every reading gets its own analyzer: a
/// shared one carries words over from one reading to the next.
///
/// It also follows who is talking, for the whole call. Every person's part is read on its own, for the transcript and, with more than one
/// person, for the question. Where people talk at once it first pulls each voice out of the mix.
actor Ears {
    private var parakeet: (any WordReader)?
    private let restart: @Sendable () throws -> any WordReader, fallback: @Sendable (Ears) async throws -> Void
    private var failed: (@Sendable () -> Void)?, restarted = false
    private var switching: Task<Void, Error>?

    init(parakeet: (any WordReader)? = nil, restart: @escaping @Sendable () throws -> any WordReader = { try VoiceEngine.words() },
         fallback: @escaping @Sendable (Ears) async throws -> Void = { try await $0.startApple() }) {
        self.parakeet = parakeet; self.restart = restart; self.fallback = fallback
    }
    func onFailure(_ report: @escaping @Sendable () -> Void) { failed = report }

    /// Which model listens. `useApple` is for comparing them in a simulated call.
    private(set) var name = "Apple"
    private var useApple = false
    func compareWithApple() { useApple = true }

    private var locale = Locale(identifier: "en_US"), format: AVAudioFormat!
    /// The analyzer for the next reading, prepared ahead so nobody waits for it.
    private var spare: Task<Reading, Error>?

    private var ring: [Float] = [], ringStart = 0, begin: Int?
    private var now: Int { ringStart + ring.count }
    /// Words of a very long utterance that are settled already, so it isn't read from the start every time (`begin` moves on, `first` stays).
    private var settled = "", first: Int?

    private struct Reading { let analyzer: SpeechAnalyzer, transcriber: SpeechTranscriber }

    func start() async throws {
        do { people = try VoiceEngine.people() } catch { NSLog("Talk Back: can't tell people apart: \(error.localizedDescription)") }
        if !useApple {
            do {
                let p = try VoiceEngine.words()
                _ = try await p.transcribe([Float](repeating: 0, count: 1_600), limit: 15)      // the first load from disk can take seconds
                parakeet = p; name = "Parakeet"; Task { await startSecond() }; return
            } catch { NSLog("Talk Back: listening with Apple's model instead: \(error.localizedDescription)") }
        }
        try await startApple()
    }

    private func startApple() async throws {
        name = "Apple"
        locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) ?? locale
        let t = transcriber()
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await install.downloadAndInstall() }
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]), f.commonFormat == .pcmFormatInt16, f.sampleRate == 16_000 else {
            throw TalkError("Apple's speech recognition isn't available on this Mac.")
        }
        try Task.checkCancellation()
        format = f
        prepare(); _ = try await spare?.value
    }

    func stop() async {
        failed = nil; switching?.cancel(); switching = nil
        ring = []; ringStart = 0; followed = 0; breaks = []; first = nil; samples = [:]; read = [:]; splitter = nil; cuts = []; write = nil
        people?.stop(); people = nil; parakeet?.stop(); parakeet = nil; second?.stop(); second = nil; isReady = false; lastRead = nil; let last = spare; spare = nil; begin = nil; await (try? last?.value)?.analyzer.cancelAndFinishNow()
    }

    private func transcriber() -> SpeechTranscriber { SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: []) }
    private func prepare() {
        let t = transcriber(), f = format
        spare = Task {
            let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
            try await a.prepareToAnalyze(in: f)
            return Reading(analyzer: a, transcriber: t)
        }
    }

    /// When the microphone went on, if that was before the first call of `hear`.
    func micOn(_ since: Date) { began = since }
    /// Returns who has been talking as far as is known by now.
    @discardableResult func hear(_ samples: [Float]) -> WhoTalks {
        if began == nil { began = Date(timeIntervalSinceNow: -Double(samples.count) / 16_000) }
        ring += samples
        // Two minutes are 8 MB. What hasn't been read by then is lost.
        if ring.count > 16_000 * 130 || ring.count > 16_000 * 50 && writtenTo * 16 > now - 16_000 * 40 { let n = ring.count - 16_000 * 40; ring.removeFirst(n); ringStart += n }
        if !following, now - followed >= 1_600, people != nil { following = true; Task { await follow() } }
        return who
    }

    /// Someone started talking, `seconds` ago.
    func utteranceBegan(_ seconds: Double) { begin = max(ringStart, now - Int((seconds + 0.35) * 16_000)); first = begin; settled = "" }
    func forget() { begin = nil; first = nil; settled = "" }

    /// Everything said since the utterance began. `pause`: that may have been all, so the second reading, which takes longer, starts at the same moment.
    func words(pause: Bool = false) async -> String {
        let mark = begin, before = settled, end = now
        guard let from = mark.map({ max($0, ringStart) }), end - from > 1_600 else { return before }
        let sound = Array(ring[(from - ringStart)..<(end - ringStart)])
        // With several people it isn't known yet whether all of it is one person's.
        let again = pause && !who.several ? readAgain(sound) : nil, said = Self.tidy(await transcribe(sound))
        let all = [before, said].filter { !$0.isEmpty }.joined(separator: " ")
        // When only silence has come since, what is being read again already is enough.
        if again != nil || lastRead?.again == nil || lastRead!.sound.lowerBound != from || !TurnTaker.same(lastRead!.words, all) { lastRead = (all, before, from..<end, again) }
        if sound.count > 16_000 * 15 {
            // They are still speaking, so it goes on from the last gap between two words and not from the middle of one.
            let cut = QuietSpot.last(in: sound), piece = cut == sound.count ? said : Self.tidy(await transcribe(Array(sound[..<cut])))
            // If that comes back empty although there are words in it, all of it is read again next time.
            if begin == mark, settled == before, !piece.isEmpty || said.isEmpty { settled = [before, piece].filter { !$0.isEmpty }.joined(separator: " "); begin = from + cut }
        }
        return all
    }

    // MARK: - The second reading

    /// Cohere Transcribe 2.0. It loads after everything else, and the call doesn't wait for it: until it is ready, or when it has failed, the first reading counts at once.
    private var second: VoiceEngine?, isReady = false
    /// What `words` read last: all the words, those of them that were settled before, the sound of the others, and their second reading if that has begun.
    private var lastRead: (words: String, before: String, sound: Range<Int>, again: Task<String, Never>?)?
    private func startSecond() async {
        guard parakeet != nil, let file = SecondReading.file(in: .homeDirectory) else { return }
        do {
            let s = try VoiceEngine.second(file); second = s
            _ = try await s.transcribe([Float](repeating: 0, count: 1_600), limit: 30); isReady = second === s
        } catch { endSecond(error) }
    }
    private func endSecond(_ error: Error) {
        if second != nil { NSLog("Talk Back: no second reading any more: \(error.localizedDescription)") }
        second = nil; isReady = false
    }
    /// Empty if it fails.
    private func readAgain(_ sound: [Float]) -> Task<String, Never>? {
        guard isReady, let second else { return nil }
        return Task { do { return Self.tidy(try await second.transcribe(sound, limit: 5)) } catch { endSecond(error); return "" } }
    }
    /// The same sound that `words` read last.
    private func readAgain(_ words: String) -> Task<String, Never>? {
        guard let l = lastRead, TurnTaker.same(l.words, words), l.sound.lowerBound >= ringStart, l.sound.upperBound <= now, let again = l.again ?? readAgain(Array(ring[(l.sound.lowerBound - ringStart)..<(l.sound.upperBound - ringStart)])) else { return nil }
        return l.before.isEmpty ? again : Task { let rest = await again.value; return rest.isEmpty ? "" : l.before + " " + rest }
    }
    private static func best(_ first: String, _ again: Task<String, Never>?, by: Date, asked: Bool) async -> String {
        guard let again else { return first }
        return SecondReading.best(first, await SecondReading.inTime(again, by: by) ?? "", asked: asked)
    }

    // MARK: - Who is talking

    private var people: VoiceEngine?, who = WhoTalks(), following = false, followed = 0
    private var splitter: OneVoice?, samples: [Int: Sample] = [:], sampledUntil = 0
    /// The turns read so far, or being read.
    private var read: [String: Task<Heard, Never>] = [:], reading = false
    /// One turn as it was read first, and its second reading, if there is one.
    private struct Heard { var text = "", again: Task<String, Never>? }
    /// Gets every person's words, in order, a second or so after they said them. That goes on whether or not anybody gets an answer.
    private var write: (@Sendable (Line, Date) async -> Void)?, written: [Int: Int] = [:], writtenTo = 0, ending = false, began: Date?
    func record(_ write: @escaping @Sendable (Line, Date) async -> Void) { self.write = write }
    func date(_ ms: Int) -> Date { (began ?? Date()).addingTimeInterval(Double(ms) / 1000 + breaks.reduce(0) { $0 + ($1.at <= ms ? $1.seconds : 0) }) }
    /// Where the microphone was off for a while. Nothing was heard then, so that time doesn't count here.
    private var breaks: [(at: Int, seconds: Double)] = []
    func missed(_ seconds: Double) { if began != nil { breaks.append((now / 16, seconds)) } }

    /// A person's voice while nobody else talks, to know it by in a mix.
    private struct Sample { var sound: [Float] = [], print: OneVoice.Print?, printedAt = 0 }

    /// Tells the speaker tracker everything new, a tenth of a second or more at a time.
    private func follow() async {
        defer { following = false }
        while let people, now - followed >= 1_600 {
            let from = max(followed, ringStart), to = now, gap = from - followed
            do {
                let news = try await people.follow([Float](repeating: 0, count: gap) + ring[(from - ringStart)..<(to - ringStart)])
                followed = to
                who.update(judged: news.judged, lastMinute: news.lastMinute)
            } catch {
                if self.people != nil { NSLog("Talk Back: can't tell people apart any more: \(error.localizedDescription)") }
                self.people = nil; return
            }
            collectSamples()
            if !reading { reading = true; Task { await readOn() } }
        }
    }
    /// For simulated calls that run faster than real time.
    func caughtUp() async { while people != nil, following || reading || now - followed >= 1_600 { if !following, now - followed >= 1_600 { following = true; await follow() } else { await Task.yield() } } }

    static func sampleRanges(_ who: WhoTalks, voice: Int, from: Int, to: Int, ringStart: Int, count: Int) -> [Range<Int>] {
        // A trim needn't land on a whole millisecond. Use only complete ones still in the ring.
        let first = max(from, (ringStart + 15) / 16), last = min(to, (ringStart + count) / 16)
        guard first < last else { return [] }
        return who.alone(voice, from: first, to: last).map { part in
            (part.lowerBound * 16 - ringStart)..<(part.upperBound * 16 - ringStart)
        }
    }

    private func collectSamples() {
        // Half a second behind, when it's settled who that was.
        let until = who.judged - 500; guard until - sampledUntil >= 500 else { return }
        for v in Set(who.stretches.filter { $0.end > sampledUntil }.map(\.voice)) {
            for part in Self.sampleRanges(who, voice: v, from: sampledUntil, to: until, ringStart: ringStart, count: ring.count) {
                samples[v, default: Sample()].sound += ring[part]
            }
            if let n = samples[v]?.sound.count, n > 160_000 { samples[v]!.sound.removeFirst(n - 160_000) }
        }
        sampledUntil = until
        // Loading it takes a moment, so do that before voices collide.
        if who.several, splitter == nil, let folder = Bundle.main.url(forResource: "Speakers", withExtension: nil) { splitter = try? OneVoice(folder: folder) }
    }

    /// The voice of one person, as `OneVoice` wants it. Made again when there is clearly more to go by.
    private func print(of voice: Int) -> OneVoice.Print? {
        guard let splitter, var s = samples[voice], s.sound.count >= 16_000 else { return nil }
        if s.print == nil || s.sound.count > s.printedAt + 32_000 { s.print = try? splitter.voice(of: s.sound); s.printedAt = s.sound.count; samples[voice] = s }
        return s.print
    }

    /// The utterance as it is now, to read later on.
    struct Span: Sendable {
        let from: Int, to: Int
        /// In ms since the call began.
        var start: Int { from / 16 }; var end: Int { to / 16 }
    }
    func span() -> Span? { first.map { Span(from: $0, to: now) } }

    /// Who said what in it. `words`: the whole utterance, as `words()` read it. When pulling voices apart takes longer than `limit` seconds,
    /// it goes by the sound as it is from there on. `asked`: something waits for a yes (`SecondReading.best`).
    func lines(_ span: Span?, words: String, limit: Double? = 1.5, asked: Bool = false) async -> [Line] {
        // With several people it isn't known yet whether all of it is one person's.
        let began = Date(), early = who.several ? nil : readAgain(words)
        func whole() async -> String { await Self.best(words, early ?? readAgain(words), by: (early == nil ? Date() : began).addingTimeInterval(SecondReading.limit), asked: asked) }
        guard let span, people != nil else { return [Line(person: 1, text: await whole())] }
        let by = limit.map { Date().addingTimeInterval($0) }
        // The tracker is a third of a second behind. The utterance ends with some silence, so that's a short wait or none.
        let wait = Date(); while who.judged < span.end - 250, people != nil, Date().timeIntervalSince(wait) < 0.4 { try? await Task.sleep(for: .milliseconds(15)) }
        let turns = who.turns(from: span.start, to: span.end), voices = Set(turns.map(\.voice))
        guard who.several || voices.count > 1 else { return [Line(person: 1, text: await whole())] }
        if voices.count == 1 { return [Line(person: who.person(voices.first!), text: await whole())] }
        var parts: [(person: Int, heard: Heard)] = []
        for t in turns { parts.append((who.person(t.voice), await heard(t, by: by))) }
        let joined = Line.joined(parts.map { Line(person: $0.person, text: $0.heard.text) }), got = SpokenText.words(Line.render(joined, labels: false)).count, all = SpokenText.words(words).count
        // If the parts miss most of what was heard, rather have all of it from an unknown person.
        if got * 2 >= all, got > 0 {
            let by = Date().addingTimeInterval(SecondReading.limit); var lines: [Line] = []
            for p in parts { lines.append(Line(person: p.person, text: await Self.best(p.heard.text, p.heard.again, by: by, asked: asked))) }
            return Line.joined(lines)
        }
        NSLog("Talk Back: sorting by person kept only \(got) of \(all) words, so it isn't used"); return [Line(person: 0, text: words)]
    }

    /// The tracker took nothing in this for a voice, or there is no tracker.
    func missed(_ span: Span) async -> Bool {
        while people != nil, !ending, who.judged < span.end { try? await Task.sleep(for: .milliseconds(100)) }
        return people == nil || who.turns(from: span.start, to: span.end).isEmpty
    }

    /// Reads turns as soon as they are over, while people still talk, and writes them down in the order they began.
    private func readOn() async {
        defer { reading = false }
        while true {
            let new = who.turns(from: writtenTo).filter { $0.start >= written[$0.voice] ?? 0 }
            // What's still being said can only begin after this.
            writtenTo = new.first?.start ?? max(writtenTo, who.judged - 1_000)
            guard let next = new.first(where: { over($0) && read[Self.key($0)] == nil }) ?? new.first, over(next) else { return }
            let heard = await heard(next)
            guard next == new[0] else { continue }
            // Nobody waits for this.
            written[next.voice] = next.end; let text = await SecondReading.best(heard.text, heard.again?.value ?? "", asked: false)
            if !text.isEmpty { await write?(Line(person: who.person(next.voice), text: text), date(next.start)) }
        }
    }
    /// The tracker still moves the end of a turn a little while it is close to it, and a short pause doesn't end one.
    private func over(_ t: WhoTalks.Stretch) -> Bool { ending || who.judged > t.end + 700 }
    private static func key(_ t: WhoTalks.Stretch) -> String { "\(t.voice) \(t.start) \(t.end)" }

    /// The call is over: reads and writes down everything that was heard.
    func finish() async {
        hear([Float](repeating: 0, count: 16_000)); await caughtUp()
        ending = true
        if people != nil, !reading { reading = true; await readOn() }
        while reading { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func heard(_ t: WhoTalks.Stretch, by: Date? = nil) async -> Heard {
        // When many voices collide on a busy Mac, reading falls behind. Then rather have the words with some of the others' in between.
        let key = Self.key(t), known = read[key], late = now / 16 - t.end > 45_000, work = known ?? Task { await listen(to: t, split: !late) }
        if known == nil, over(t) { if read.count > 300 { read.removeAll() }; read[key] = work }
        guard let by else { return await work.value }
        if let heard = await SecondReading.inTime(work, by: by) { return heard }
        NSLog("Talk Back: pulling voices apart took too long for a quick answer"); return await listen(to: t, split: false)
    }
    private func listen(to t: WhoTalks.Stretch, split: Bool) async -> Heard {
        let (from, to, _) = sound(of: t), others = who.turns(from: from / 16, to: to / 16).filter { $0.voice != t.voice }; guard to - from > 1_600 else { return Heard() }
        var sound = Array(ring[(from - ringStart)..<(to - ringStart)])
        if split, WhoTalks.collides(t, in: others), let splitter, let own = cut(t, splitter) {
            // The others' voices are needed too, to tell them from this one.
            let talk = who.talk(from: from, to: to), near = who.turns(from: from / 16 - 15_000, to: to / 16 + 1_000)
            let all = [(t.voice, own)] + others.filter { WhoTalks.collides($0, in: near) }.compactMap { o in cut(o, splitter).map { (o.voice, $0) } }
            var pulled: [Int: [Float]] = [:]
            for (v, c) in all {
                guard let y = await c.voice.value else { continue }
                var track = pulled[v] ?? sound
                for i in max(from, c.from)..<max(from, c.from, min(to, c.from + y.count)) { track[i - from] = y[i - c.from] }
                pulled[v] = track
            }
            if pulled[t.voice] != nil { sound = Apart.part(of: t.voice, sound, talk, pulled: pulled) }
        }
        let text = Self.tidy(await transcribe(sound)); return Heard(text: text, again: text.isEmpty ? nil : readAgain(sound))
    }

    /// One turn's voice, cut out of the mix, and where it starts. Each is worked out once, however many turns it collides with.
    private struct Cut { let speaker: Int, from: Int, to: Int, voice: Task<[Float]?, Never> }
    private var cuts: [Cut] = []
    private func cut(_ t: WhoTalks.Stretch, _ splitter: OneVoice) -> Cut? {
        let (from, to, whole) = sound(of: t)
        // The tracker still moves the ends of a turn a little when it's over. That isn't worth doing it again.
        if let c = cuts.last(where: { $0.speaker == t.voice && $0.from <= from + 1_600 && $0.to >= to - 1_600 }) { return c }
        guard to - from > 1_600, let print = print(of: t.voice) else { return nil }
        // It works on a few seconds at a time, so let it hear what came before as well.
        let wide = max(ringStart, min(from, to - splitter.chunk)), mix = Array(ring[(wide - ringStart)..<(to - ringStart)])
        let c = Cut(speaker: t.voice, from: from, to: to, voice: Task { (try? await splitter.extract(mix, voice: print)).map { Array($0[(from - wide)...]) } })
        if whole { cuts.append(c); if cuts.count > 24 { cuts.removeFirst() } }
        return c
    }
    /// Where a turn starts and ends, with a little more on both sides, but not into the same person's turn before or after. `whole`: all of it has been heard.
    private func sound(of t: WhoTalks.Stretch) -> (from: Int, to: Int, whole: Bool) {
        let mine = who.turns(from: t.start - 1_000, to: t.end + 1_000).filter { $0.voice == t.voice && $0 != t }
        let start = max(t.start - 200, mine.last { $0.end <= t.start }.map { ($0.end + t.start) / 2 } ?? 0), end = min(t.end + 250, mine.first { $0.start >= t.end }.map { ($0.start + t.end) / 2 } ?? .max)
        if start * 16 < ringStart { NSLog("Talk Back: too late for \(ringStart / 16 - start) ms of talk") }
        return (max(ringStart, start * 16), min(now, end * 16), end * 16 <= now)
    }

    private func transcribe(_ sound: [Float]) async -> String {
        while let current = parakeet {
            do { return try await current.transcribe(sound, limit: 3) } catch {
                // Another reading may already have restarted it, or the call may be over.
                guard parakeet === current else { continue }
                current.stop(); parakeet = nil
                if !restarted, let next = try? restart() {
                    restarted = true; parakeet = next
                    continue
                }
                // The transcript and the live conversation share one switch to Apple.
                switching = Task { try await fallback(self) }
            }
        }
        if let switching {
            do { try await switching.value } catch { cannotHear(); return "" }
            self.switching = nil
        }
        return await readWithApple(sound)
    }

    private func cannotHear() {
        let report = failed; failed = nil; report?()
    }

    private static func tidy(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters.subtracting(CharacterSet(charactersIn: "?!.,…'\"-"))))
        return t.contains { $0.isLetter || $0.isNumber } ? String(t.drop { !($0.isLetter || $0.isNumber || $0 == "'") }) : ""
    }

    private func readWithApple(_ sound: [Float]) async -> String {
        guard let ready = spare,
              let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count + Self.pad)) else { return "" }
        let n = sound.count
        b.frameLength = AVAudioFrameCount(n + Self.pad)
        let out = b.int16ChannelData![0]
        for i in 0..<n { out[i] = Int16(max(-1, min(1, sound[i])) * 32767) }
        for i in n..<n + Self.pad { out[i] = 0 }
        prepare()
        guard let r = try? await ready.value else { cannotHear(); return "" }
        let input = AnalyzerInput(buffer: b)
        // Never wait longer than a second, whatever happens in there.
        let limit = Task { try await Task.sleep(for: .seconds(1)); await r.analyzer.cancelAndFinishNow() }
        let work = Task {
            let (sound, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
            feed.yield(input); feed.finish()
            try await r.analyzer.start(inputSequence: sound)
            try await r.analyzer.finalizeAndFinishThroughEndOfInput()
        }
        var text = ""
        do { for try await part in r.transcriber.results { text += String(part.text.characters) } } catch { NSLog("Talk Back: a reading failed: \(error)") }
        limit.cancel(); _ = await work.result
        return text
    }
    /// A little silence at the end, so a last word isn't held back.
    private static let pad = 1_600
}

struct TalkError: LocalizedError { let message: String; init(_ m: String) { message = m }; var errorDescription: String? { message } }
