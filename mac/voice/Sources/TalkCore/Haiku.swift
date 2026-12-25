import Foundation

/// Claude Haiku over plain HTTPS (Anthropic has no Swift SDK). The only online part of Talk Back.
public struct Haiku: Sendable {
    public struct Message: Codable, Equatable, Sendable {
        public let role: String, content: String
        public init(role: String, content: String) { self.role = role; self.content = content }
    }

    public enum Failure: Error, Equatable {
        case badKey, tooBusy, noCredit, offline, declined, empty
        case other(Int, String)
    }

    public static let model = "claude-haiku-5-5"
    private let key: String, session: URLSession, spent: @Sendable (Double) -> Void
    /// For measuring: what came, and how many seconds after it was asked.
    public var trace: (@Sendable (String, Double) -> Void)?

    /// `spent`: what each request has cost, in dollars, also one that was broken off.
    public init(key: String, spent: @escaping @Sendable (Double) -> Void = { _ in }) {
        self.key = key; self.spent = spent
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.waitsForConnectivity = false; c.httpCookieStorage = nil
        session = URLSession(configuration: c)
    }

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/\(path)")!)
        r.setValue(key, forHTTPHeaderField: "x-api-key"); r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    /// Opens the connection ahead of the first question and checks the key. Free: it only looks the model up.
    public func connect() async throws {
        do {
            let (data, response) = try await session.data(for: request("models/\(Self.model)"))
            try Self.check(response, data)
        } catch { throw Self.reason(error) }
    }

    /// Something Haiku can ask for instead of answering. Every field is needed unless it's in `optional`.
    public struct Tool: Encodable, Sendable {
        struct Field: Encodable { let type: String, description: String }
        struct Schema: Encodable { let type = "object"; let properties: [String: Field], required: [String] }
        public let name: String
        public let description: String; let input_schema: Schema
        public init(_ name: String, _ description: String, _ fields: [String: (type: String, description: String)] = [:], optional: Set<String> = []) {
            self.name = name; self.description = description
            input_schema = Schema(properties: fields.mapValues { Field(type: $0.type, description: $0.description) }, required: fields.keys.filter { !optional.contains($0) }.sorted())
        }
        public func field(_ name: String) -> (type: String, description: String) { let f = input_schema.properties[name]!; return (f.type, f.description) }
    }
    /// `begins`: it has decided to use this tool; what for comes when that part is complete.
    public enum Part: Equatable, Sendable { case text(String), begins(String), use(String, input: String) }

    /// `fixed`: the beginning of the instructions that is the same in every request. Together with the tools it is kept at Anthropic's for five minutes, so it needn't be read again.
    /// `thinks`: it may think before it answers.
    public static func body(fixed: String = "", system: String, messages: [Message], tools: [Tool] = [], thinks: Bool = true) -> Data {
        struct Block: Encodable { struct Keep: Encodable { let type = "ephemeral" }; let type = "text", text: String; var cache_control: Keep? }
        struct Body: Encodable {
            struct Output: Encodable { let effort = "low" }     // the fastest setting; it still thinks when a question needs it
            struct Thinking: Encodable { let type = "disabled" }
            let model = Haiku.model, max_tokens = 4096, stream = true, output_config = Output(), thinking: Thinking?
            let system: [Block], messages: [Message], tools: [Tool]?
        }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let blocks = (fixed.isEmpty ? [] : [Block(text: fixed, cache_control: .init())]) + (system.isEmpty ? [] : [Block(text: system)])
        return try! e.encode(Body( thinking: thinks ? nil : .init(), system: blocks, messages: messages, tools: tools.isEmpty ? nil : tools))
    }

    /// Streams the reply's text, and each tool it wants to use as soon as that part of the answer is complete. Thinking happens before the first word and is not shown.
    public func stream(fixed: String = "", system: String, messages: [Message], tools: [Tool] = [], thinks: Bool = true) -> AsyncThrowingStream<Part, Error> {
        AsyncThrowingStream { out in
            let task = Task {
                do {
                    var r = request("messages"); r.httpMethod = "POST"; r.httpBody = Self.body(fixed: fixed, system: system, messages: messages, tools: tools, thinks: thinks)
                    let sent = Date(); func mark(_ what: String) { trace?(what, Date().timeIntervalSince(sent)) }
                    let (bytes, response) = try await session.bytes(for: r); mark("answers")
                    if (response as? HTTPURLResponse)?.statusCode != 200 {
                        var data = Data(); for try await b in bytes { data.append(b) }
                        try Self.check(response, data)
                    }
                    var any = false, tool: String?, input = "", used = Usage()
                    defer { if used.input > 0 { spent(used.dollars) } }
                    for try await line in bytes.lines {
                        used.read(line); let e = Self.read(line); if trace != nil, e != .other || line.contains("_start\"") || line.contains("message_") { mark(String(line.prefix(line.contains("usage") ? 700 : 110))) }
                        switch e {
                        case .text(let t): any = true; out.yield(.text(t))
                        case .tool(let name): tool = name; input = ""; out.yield(.begins(name))
                        case .input(let piece): input += piece
                        // What isn't whole (it ran out of room in the middle) is no order.
                        case .blockEnded: if let name = tool { tool = nil; if input.isEmpty || (try? JSONSerialization.jsonObject(with: Data(input.utf8))) is [String: Any] { any = true; out.yield(.use(name, input: input)) } }
                        case .stopped("refusal"): throw Failure.declined
                        case .error(let type, let message): throw type == "overloaded_error" ? Failure.tooBusy : Failure.other(200, message)
                        default: break
                        }
                    }
                    if any { out.finish() } else { throw Failure.empty }
                } catch { out.finish(throwing: Self.reason(error)) }
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    /// The same question asked twice at the same time: `quick` answers without thinking first, `careful` thinks. The quick one counts only if it does nothing but use this tool, and at least `pieces` times:
    /// that is where it is as good as the other one. Whatever else it makes of it (a question back, a remark first, another tool) is left out, and the careful answer is well on its way by then.
    public static func sooner(_ quick: AsyncThrowingStream<Part, Error>, _ careful: AsyncThrowingStream<Part, Error>, using tool: String, pieces: Int) -> AsyncThrowingStream<Part, Error> {
        enum News: Sendable { case part(Part), ended, failed(any Error) }
        @Sendable func uses(_ p: Part) -> Bool { switch p { case .text: false; case .begins(let n), .use(let n, _): n == tool } }
        return AsyncThrowingStream { out in
            let (news, tell) = AsyncStream.makeStream(of: (isQuick: Bool, News).self)
            func follow(_ stream: AsyncThrowingStream<Part, Error>, _ isQuick: Bool) -> Task<Void, Never> {
                Task { do { for try await p in stream { tell.yield((isQuick, .part(p))) }; tell.yield((isQuick, Task.isCancelled ? .failed(CancellationError()) : .ended)) } catch { tell.yield((isQuick, .failed(error))) } }
            }
            let q = follow(quick, true), c = follow(careful, false)
            let task = Task {
                var chosen: Bool?, parts: [Bool: [Part]] = [true: [], false: []], useless = false, failed: (any Error)?, over = false
                func choose(_ isQuick: Bool) { chosen = isQuick; (isQuick ? c : q).cancel(); for p in parts[isQuick]! { out.yield(p) }; parts = [:] }
                for await (isQuick, n) in news {
                    if let chosen, chosen != isQuick { continue }
                    switch n {
                    case .part(let p):
                        // Whatever else the quick one adds later doesn't count either.
                        if let chosen { if !chosen || uses(p) { out.yield(p) }; continue }
                        parts[isQuick]!.append(p)
                        if isQuick {
                            let only = parts[true]!.allSatisfy { if case .text(let t) = $0 { !t.contains { !$0.isWhitespace } } else { uses($0) } }
                            let begun = parts[true]!.count { if case .begins = $0 { true } else { false } }, whole = parts[true]!.contains { if case .use = $0 { true } else { false } }
                            if !only { useless = true; q.cancel() } else if !useless, whole, begun >= pieces { choose(true) }
                        } else if case .begins = p { } else { choose(false); continue }
                    case .ended where chosen != nil: out.finish(); return
                    case .ended where isQuick: useless = true
                    case .ended: choose(false); out.finish(); return
                    case .failed(let e) where chosen != nil: out.finish(throwing: e); return
                    case .failed where isQuick: useless = true
                    case .failed(let e): failed = e; over = true
                    }
                    if useless, over { out.finish(throwing: failed ?? Failure.empty); return }
                    if useless, chosen == nil, !parts[false]!.isEmpty { choose(false) }
                }
            }
            out.onTermination = { _ in q.cancel(); c.cancel(); task.cancel(); tell.finish() }
        }
    }

    /// What a request has used so far. The price is Anthropic's for this model, in dollars per million tokens: 0.10 in and 0.50 out, 0.125 for what is kept for the next request and 0.01 for what was kept, and five times that from 100,000 tokens in.
    public struct Usage: Equatable, Sendable {
        /// `input`: all of it. `kept`: written down for the next request, `known`: what had been.
        public private(set) var input = 0, output = 0, kept = 0, known = 0
        private var words = 0
        public init() {}
        public mutating func read(_ line: String) {
            guard line.hasPrefix("data:"), let j = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { return }
            if let d = j["delta"] as? [String: Any] { words += ((d["text"] ?? d["partial_json"]) as? String)?.utf8.count ?? 0 }
            guard let u = (j["message"] as? [String: Any])?["usage"] as? [String: Any] ?? j["usage"] as? [String: Any] else { return }
            func n(_ k: String) -> Int { u[k] as? Int ?? 0 }
            let new = n("cache_creation_input_tokens"), old = n("cache_read_input_tokens"), all = n("input_tokens") + new + old
            if all > 0 { input = all; kept = new; known = old }; output = max(output, u["output_tokens"] as? Int ?? 0)
        }
        /// The exact number of tokens out comes at the very end. If it was broken off before that, a good guess: four letters each.
        public var dollars: Double { let far = input > 100_000 ? 5.0 : 1; return (Double(input - kept - known) * 0.10 + Double(kept) * 0.125 + Double(known) * 0.01 + Double(max(output, words / 4)) * 0.50) * far / 1e6 }
    }

    public enum Event: Equatable { case text(String), tool(String), input(String), blockEnded, stopped(String), error(String, String), other }

    /// One line of the event stream.
    public static func read(_ line: String) -> Event {
        guard line.hasPrefix("data:"), let j = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { return .other }
        let delta = j["delta"] as? [String: Any]
        switch j["type"] as? String {
        case "content_block_delta" where delta?["type"] as? String == "text_delta": return .text(delta?["text"] as? String ?? "")
        case "content_block_start": let b = j["content_block"] as? [String: Any]; return b?["type"] as? String == "tool_use" ? .tool(b?["name"] as? String ?? "") : .other
        case "content_block_delta" where delta?["type"] as? String == "input_json_delta": return .input(delta?["partial_json"] as? String ?? "")
        case "content_block_stop": return .blockEnded
        case "message_delta": return (delta?["stop_reason"] as? String).map(Event.stopped) ?? .other
        case "error": let e = j["error"] as? [String: Any]; return .error(e?["type"] as? String ?? "", e?["message"] as? String ?? "")
        default: return .other
        }
    }

    /// Whatever isn't an answer of Claude's means that it couldn't be reached.
    static func reason(_ e: any Error) -> any Error {
        if e is Failure || e is CancellationError { return e }
        return (e as? URLError)?.code == .cancelled ? CancellationError() as any Error : Failure.offline
    }

    static func check(_ response: URLResponse, _ data: Data) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code != 200 else { return }
        let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
        let message = error?["message"] as? String ?? "", type = error?["type"] as? String ?? ""
        switch code {
        case 401, 403: throw Failure.badKey
        case 402: throw Failure.noCredit
        case 400 where type == "billing_error" || message.contains("credit balance"): throw Failure.noCredit
        case 429, 500, 503, 529: throw Failure.tooBusy
        default: throw Failure.other(code, message)
        }
    }
}
