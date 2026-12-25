import Foundation

package enum Model: String, Sendable { case haiku = "claude-haiku-5-5", sonnet = "claude-sonnet-5-6"
    /// Dollars per million tokens: input, cache write, cache read, output (platform.claude.com pricing).
    package var price: (Double, Double, Double, Double) { self == .haiku ? (0.10, 0.125, 0.01, 0.50) : (2, 2.5, 0.10, 10) }
}

package struct Reply {
    package var blocks: [[String: Any]] = [], stop = "", first = 0.0, total = 0.0, dollars = 0.0, input = 0, cached = 0, output = 0
    package var text: String { blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() }
}

/// All spending goes through here, so the limits hold for everything together.
package actor Purse {
    private let month: Double, day: Double, total: Double, file: URL?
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

    package func check() throws {
        if spent >= total { throw Failure("spending limit of $\(total) reached") }
        if thisMonth >= month { throw Failure(String(format: "this month's spending limit of $%.0f is reached", month)) }
        if (book[Self.today()] ?? 0) >= day { throw Failure(String(format: "today's spending limit of $%.0f is reached", day)) }
    }
    package func add(_ d: Double) {
        spent += d
        guard let file else { return }
        let t = Self.today()
        for k in [t, String(t.prefix(7))] { book[k, default: 0] += d }
        book = book.filter { $0.key.count == 7 || $0.key == t }
        try? JSONEncoder().encode(book).write(to: file, options: .atomic)
    }
}

package final class Claude: @unchecked Sendable {
    private let key: String, session: URLSession
    package let purse: Purse

    package init(purse: Purse) throws {
        self.purse = purse
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "understudy-anthropic", "-w"]
        (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
        try p.run()
        key = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw Failure("no API key in the Keychain (service \"understudy-anthropic\")") }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpMaximumConnectionsPerHost = 20
        session = URLSession(configuration: c)
    }

    /// Opens the connection ahead of time, so the first answer of a task comes sooner.
    package func warm() {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/")!)
        r.httpMethod = "HEAD"
        session.dataTask(with: r) { _, _, _ in }.resume()
    }

    package func send(_ model: Model, system: String, tools: [[String: Any]] = [], messages: [[String: Any]]) async throws -> Reply {
        var body: [String: Any] = ["model": model.rawValue, "max_tokens": 4000, "stream": true, "messages": messages, "output_config": ["effort": "low"],
                                   "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]], "cache_control": ["type": "ephemeral"]]
        if !tools.isEmpty { body["tools"] = tools }
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        r.httpMethod = "POST"
        for (k, v) in ["content-type": "application/json", "x-api-key": key, "anthropic-version": "2026-10-21"] { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        for attempt in 0... {
            try Task.checkCancellation()
            try await purse.check()
            do {
                let start = Date(), (bytes, response) = try await session.bytes(for: r), code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { return try await read(bytes, model, start) }
                var text = ""
                for try await line in bytes.lines { text += line }
                guard [429, 500, 502, 503, 529].contains(code), attempt < 4 else { throw Failure(Self.explain(code, text)) }
            } catch let e as URLError {
                if e.code == .cancelled || Task.isCancelled { throw CancellationError() }
                guard attempt < 2 else { throw Failure(e.code == .notConnectedToInternet ? "there is no internet connection" : "Claude can't be reached: \(e.localizedDescription)") }
            }
            try await Task.sleep(for: .seconds(pow(2, Double(attempt))))
        }
        fatalError()
    }

    static func explain(_ code: Int, _ text: String) -> String {
        if text.contains("credit balance") { return "the Claude credit is used up" }
        if code == 401 || code == 403 { return "Claude did not accept the key" }
        if code == 429 || code == 529 { return "Claude is too busy right now" }
        return "Claude answered with error \(code): \(text.prefix(300))"
    }

    private func read(_ bytes: URLSession.AsyncBytes, _ model: Model, _ start: Date) async throws -> Reply {
        var reply = Reply(), json: [Int: String] = [:], usage: [String: Int] = [:]
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let d = try JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any], let type = d["type"] as? String else { continue }
            let i = d["index"] as? Int ?? 0
            switch type {
            case "message_start": take((d["message"] as? [String: Any])?["usage"])
            case "content_block_start":
                if reply.first == 0 { reply.first = -start.timeIntervalSinceNow }
                reply.blocks.append(d["content_block"] as? [String: Any] ?? [:])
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
            case "error": throw Failure("stream error: \(line.prefix(300))")
            default: break
            }
        }
        func take(_ u: Any?) { for (k, v) in u as? [String: Any] ?? [:] { if let n = v as? Int { usage[k] = n } } }
        for (i, s) in json where !s.isEmpty { reply.blocks[i]["input"] = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) ?? [String: Any]() }
        let p = model.price, fresh = usage["input_tokens"] ?? 0, write = usage["cache_creation_input_tokens"] ?? 0
        reply.cached = usage["cache_read_input_tokens"] ?? 0
        reply.output = usage["output_tokens"] ?? 0
        reply.input = fresh + write + reply.cached
        reply.dollars = (Double(fresh) * p.0 + Double(write) * p.1 + Double(reply.cached) * p.2 + Double(reply.output) * p.3) / 1e6
        reply.total = -start.timeIntervalSinceNow
        await purse.add(reply.dollars)
        return reply
    }
}
