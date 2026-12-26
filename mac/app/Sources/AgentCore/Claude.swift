import Foundation

/// A model, and how much it thinks before it answers. All of these think a little; none can be told not to.
package struct Model: Sendable, Equatable {
    package let id: String, effort: String
    /// Dollars per million tokens: input, cache write, cache read, output (platform.claude.com pricing).
    package let price: (Double, Double, Double, Double)
    package static let haiku = Model(id: "claude-haiku-5-5", effort: "low", price: (0.10, 0.125, 0.01, 0.50))
    package static let sonnet = Model(id: "claude-sonnet-5-6", effort: "low", price: (2, 2.5, 0.10, 10))
    package static let opus = Model(id: "claude-opus-5-6", effort: "low", price: (4, 5, 0.20, 20))
    package func at(_ effort: String) -> Model { Model(id: id, effort: effort, price: price) }
    package static func == (a: Model, b: Model) -> Bool { a.id == b.id && a.effort == b.effort }
}

package struct Reply {
    package var blocks: [[String: Any]] = [], stop = "", first = 0.0, total = 0.0, dollars = 0.0, input = 0, cached = 0, output = 0
    /// How long it had to wait before Claude could be asked at all.
    package var held = 0.0
    package var text: String { blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() }
}

/// All spending goes through here, so the limits hold for everything together.
package actor Purse {
    private var month: Double, day: Double
    private let total: Double, file: URL?
    package private(set) var spent = 0.0
    /// Dollars per month ("2026-01") and per day ("2026-01-05").
    private var book: [String: Double] = [:]

    /// For a test: one limit for the whole run.
    package init(limit: Double) { (month, day, total, file) = (.infinity, .infinity, limit, nil) }
    package init(file: URL, month: Double, day: Double) {
        (self.month, self.day, total, self.file) = (month, day, .infinity, file)
        book = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: file))) ?? [:]
    }

    static func today(_ now: Date = Date()) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    package var thisMonth: Double { book[String(Self.today().prefix(7))] ?? 0 }
    package var today: Double { book[Self.today()] ?? 0 }
    /// The user has set other limits. They count from the next request on.
    package func limit(month: Double, day: Double) { (self.month, self.day) = (month, day); tell() }
    /// Which limit is used up: "month", "day" or none.
    package var reached: String? { thisMonth >= month ? "month" : today >= day ? "day" : nil }
    private var tells: @Sendable (String?) -> Void = { _ in }
    /// The voice asks Claude itself, so it has to know: after every request, and whenever it may be another day.
    package func tell(_ f: (@Sendable (String?) -> Void)? = nil) { if let f { tells = f }; tells(reached) }
    package static func dollars(_ d: Double) -> String { String(format: d == d.rounded() ? "$%.0f" : "$%.2f", d) }

    package func check() throws {
        if spent >= total { throw Failure("spending limit of $\(total) reached") }
        // Said to the user as it is.
        if thisMonth >= month { throw Failure("you’ve set it to spend at most \(Self.dollars(month)) a month, and that’s used up. You can change that in Settings, under “What it costs”") }
        if today >= day { throw Failure("you’ve set it to spend at most \(Self.dollars(day)) a day, and that’s used up. You can change that in Settings, under “What it costs”") }
    }
    package func add(_ d: Double) {
        spent += d
        guard let file else { return }
        let t = Self.today()
        for k in [t, String(t.prefix(7))] { book[k, default: 0] += d }
        book = book.filter { $0.key.count == 7 || $0.key == t }
        try? JSONEncoder().encode(book).write(to: file, options: .atomic)
        tell()
    }
}

package final class Claude: @unchecked Sendable {
    private let key: String, session: URLSession, pace: Double
    package let purse: Purse

    /// `key`: one that isn't saved yet, to try it.
    package init(purse: Purse, key new: String? = nil) throws {
        self.purse = purse
        if let k = try new ?? ApiKey.load() { key = k } else {
            // One that was put there by hand: security add-generic-password -s understudy-anthropic -a me -w
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            p.arguments = ["find-generic-password", "-s", Ids.key, "-w"]
            (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
            try p.run()
            key = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !key.isEmpty else { throw Failure("there is no Anthropic API key yet. Open \(Home.name), then Settings, and paste one there") }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpMaximumConnectionsPerHost = 20
        session = URLSession(configuration: c)
        pace = 1
    }
    /// For a test: whatever answers in place of Claude, and how much faster than usual it is asked again.
    init(purse: Purse, answers: AnyClass, pace: Double) {
        (self.purse, self.pace, key) = (purse, pace, "none")
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [answers]
        session = URLSession(configuration: c)
    }

    /// Whether Anthropic takes the key. Asks for the list of models, which costs nothing. Throws when that can't be found out now.
    package func isAccepted() async throws -> Bool {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!, timeoutInterval: 15)
        for (k, v) in ["x-api-key": key, "anthropic-version": "2026-10-21"] { r.setValue(v, forHTTPHeaderField: k) }
        let code = (try await session.data(for: r).1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { return false }
        guard code == 200 else { throw Failure("Anthropic can’t say right now whether it takes the key (\(code)). Try it again later") }
        return true
    }

    /// Why nothing comes back for now. It passes by itself.
    package enum Wait: Sendable { case offline, busy }
    /// `after`: the seconds the server wants to be left alone.
    private struct Passing: Error { let why: Wait?, after: Double? }
    /// Claude has said no. `description` is for the user, and `said` for the steps of the task.
    package struct Refused: Error, CustomStringConvertible { package let description: String, said: String; var isBusy = false }
    /// How many seconds a busy model gets when another one could go on.
    static let short = 12.0
    /// It has waited long enough. The task can go on later.
    private static func ended(_ why: String) -> Refused { Refused(description: why, said: why) }

    /// Opens the connection ahead of time, so the first answer of a task comes sooner.
    package func warm() {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/")!)
        r.httpMethod = "HEAD"
        session.dataTask(with: r) { _, _, _ in }.resume()
    }

    /// `isPatient`: otherwise it asks once, and doesn't wait for anything.
    /// Without internet it waits for 15 minutes, and for 4 when Claude is too busy, or only for a moment when another model can go on (`isShort`). `waits` hears what for, and nil once it goes on.
    package func send(_ model: Model, system: String, tools: [[String: Any]] = [], messages: [[String: Any]], isPatient: Bool = true, isShort: Bool = false, waits: (Wait?) -> Void = { _ in }) async throws -> Reply {
        var body: [String: Any] = ["model": model.id, "max_tokens": 8000, "stream": true, "messages": messages, "output_config": ["effort": model.effort],
                                   "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]], "cache_control": ["type": "ephemeral"]]
        if !tools.isEmpty { body["tools"] = tools }
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        r.httpMethod = "POST"
        for (k, v) in ["content-type": "application/json", "x-api-key": key, "anthropic-version": "2026-10-21"] { r.setValue(v, forHTTPHeaderField: k) }
        // Always in the same order: what is the same as last time is then found again, also after a new start, and costs a tenth.
        r.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        var since: Double?, began: Double?, last: Wait?, told: Wait?, tries = 0, broken = 0
        while true {
            try Task.checkCancellation()
            try await purse.check()
            let start = Awake.now
            do {
                var reply = try await once(r, model)
                reply.held = began.map { start - $0 } ?? 0
                if told != nil { waits(nil) }
                return reply
            } catch let p as Passing {
                try Task.checkCancellation()
                guard isPatient else { throw Self.ended("Claude can’t be reached right now") }
                // What it waits for now has a time of its own: the internet is back, and Claude is busy.
                if p.why != last { (last, since) = (p.why, start) }
                (began, tries) = (began ?? start, tries + 1)
                if p.why == nil { broken += 1; if broken > 3 { throw Self.ended("Claude’s answers keep breaking off") } }
                if p.why != .offline, let s = since, Awake.now - s > (isShort ? Self.short : 240) / pace || isShort && (p.after ?? 0) > Self.short { throw Refused(description: "Claude has been too busy for some minutes", said: "Claude has been too busy for some minutes", isBusy: true) }
                if p.why == .offline, let s = since, Awake.now - s > 900 / pace { throw Self.ended("there has been no internet for 15 minutes") }
                if let b = began, Awake.now - b > 1200 / pace { throw Self.ended("Claude couldn’t be reached for 20 minutes") }
                // Most of it is over with the next try, and then nobody needs to hear of it.
                if let w = p.why, told != w, tries > 1 { told = w; waits(w) }
                try await Task.sleep(for: .seconds(min(max(p.after ?? 0, min(pow(2, Double(tries - 1)) / 2, p.why == .offline ? 4 : 10)), 60) / pace))
            }
        }
    }
    private static let offline: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut, .dataNotAllowed, .internationalRoamingOff, .callIsActive]
    private func once(_ r: URLRequest, _ model: Model) async throws -> Reply {
        do {
            Timeline.mark("request sent, \(r.httpBody?.count ?? 0) bytes")
            let start = Date(), (bytes, response) = try await session.bytes(for: r), http = response as? HTTPURLResponse, code = http?.statusCode ?? 0
            if code == 200 { return try await read(bytes, model, start) }
            var text = ""
            for try await line in bytes.lines { text += line }
            if [408, 429, 500, 502, 503, 504, 529].contains(code), !text.contains("credit balance") { throw Passing(why: .busy, after: http?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)) }
            throw Refused(description: Self.explain(code, text), said: "error \(code): \(text.prefix(300))")
        } catch let e as URLError {
            if e.code == .cancelled || Task.isCancelled { throw CancellationError() }
            guard Self.offline.contains(e.code) else { throw Refused(description: "Claude can’t be reached over this network", said: e.localizedDescription) }
            throw Passing(why: .offline, after: nil)
        }
    }

    /// In plain words. What exactly the server said is no help to the user.
    static func explain(_ code: Int, _ text: String) -> String {
        if text.contains("credit balance") { return "the Claude credit is used up" }
        if code == 401 || code == 403 { return "Claude did not accept the key" }
        if code == 413 || text.contains("too long") { return "it has become too long for Claude. Give me the rest as a new task" }
        return "something went wrong at Claude (error \(code))"
    }

    private func read(_ bytes: URLSession.AsyncBytes, _ model: Model, _ start: Date) async throws -> Reply {
        var reply = Reply(), json: [Int: String] = [:], usage: [String: Int] = [:], isWhole = false
        // What has been said so far costs something, also when the rest never comes.
        func cost() -> Double {
            let p = model.price
            func n(_ k: String) -> Double { Double(usage[k] ?? 0) }
            // With a long prompt Haiku costs five times as much, all of it.
            let isLong = model.id == Model.haiku.id && n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens") > 100_000
            return (isLong ? 5 : 1) * (n("input_tokens") * p.0 + n("cache_creation_input_tokens") * p.1 + n("cache_read_input_tokens") * p.2 + n("output_tokens") * p.3) / 1e6
        }
        func take(_ u: Any?) { for (k, v) in u as? [String: Any] ?? [:] { if let n = v as? Int { usage[k] = n } } }
        do { try await hear() } catch { await purse.add(cost()); throw error }
        func hear() async throws { for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any], let type = d["type"] as? String else { throw Passing(why: nil, after: nil) }
            let i = d["index"] as? Int ?? 0
            switch type {
            case "message_start": take((d["message"] as? [String: Any])?["usage"]); Timeline.mark("the answer begins")
            case "content_block_start":
                if reply.first == 0 { reply.first = -start.timeIntervalSinceNow }
                reply.blocks.append(d["content_block"] as? [String: Any] ?? [:])
                Timeline.mark("block \(i) begins: \(reply.blocks[i]["type"] as? String ?? "") \(reply.blocks[i]["name"] as? String ?? "")")
            case "content_block_stop": Timeline.mark("block \(i) complete")
            case "content_block_delta":
                guard let x = d["delta"] as? [String: Any], reply.blocks.indices.contains(i) else { continue }
                func append(_ k: String) { reply.blocks[i][k] = (reply.blocks[i][k] as? String ?? "") + (x[k] as? String ?? "") }
                switch x["type"] as? String {
                case "text_delta": append("text")
                case "thinking_delta": append("thinking")
                case "signature_delta": append("signature")
                case "input_json_delta": json[i, default: ""] += x["partial_json"] as? String ?? ""
                default: break
                }
            case "message_delta":
                reply.stop = (d["delta"] as? [String: Any])?["stop_reason"] as? String ?? reply.stop
                take(d["usage"])
            case "message_stop": isWhole = true
            case "error":
                let e = d["error"] as? [String: Any], kind = e?["type"] as? String ?? ""
                if ["overloaded_error", "rate_limit_error"].contains(kind) { throw Passing(why: .busy, after: nil) }
                if ["api_error", "timeout_error", ""].contains(kind) { throw Passing(why: nil, after: nil) }
                throw Refused(description: Self.explain(0, "\(e?["message"] ?? "")").replacingOccurrences(of: " (error 0)", with: ""), said: "\(line.prefix(300))")
            default: break
            }
        } }
        for (i, s) in json where !s.isEmpty {
            guard let input = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { if reply.stop == "max_tokens" { continue }; isWhole = false; break }
            reply.blocks[i]["input"] = input
        }
        guard isWhole else { await purse.add(cost()); throw Passing(why: nil, after: nil) }
        let fresh = usage["input_tokens"] ?? 0, write = usage["cache_creation_input_tokens"] ?? 0
        reply.cached = usage["cache_read_input_tokens"] ?? 0
        reply.output = usage["output_tokens"] ?? 0
        reply.input = fresh + write + reply.cached
        reply.dollars = cost()
        reply.total = -start.timeIntervalSinceNow
        await purse.add(reply.dollars)
        Timeline.mark("the answer is complete: new \(fresh), written \(write), read \(reply.cached), out \(reply.output)")
        return reply
    }
}
