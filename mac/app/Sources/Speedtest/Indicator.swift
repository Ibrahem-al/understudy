import AgentCore
import Foundation

/// The pill that tells the user computer use is happening. Without it nothing may be clicked.
final class Indicator: @unchecked Sendable {
    private let process = Process(), input = Pipe(), lock = NSLock()
    private var tasks: [String] = []
    private(set) var stopped = false

    init(onStop: @escaping () -> Void) throws {
        let out = Pipe()
        process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Indicator")
        (process.standardInput, process.standardOutput) = (input, out)
        signal(SIGPIPE, SIG_IGN)
        try process.run()
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            while case let d = out.fileHandleForReading.availableData, !d.isEmpty {
                let s = String(decoding: d, as: UTF8.self)
                if s.contains("ready") { ready.signal() }
                if s.contains("stop") { stopped = true; onStop() }
            }
            if !stopped { stopped = true; onStop() } // it was closed some other way
        }
        guard ready.wait(timeout: .now() + 5) == .success else { throw Failure("the computer-use indicator did not start") }
    }

    /// Call before every action.
    func check() throws { if stopped || !process.isRunning { throw CancellationError() } }

    func begin(_ t: String) { lock.withLock { tasks.append(t); update() } }
    func end(_ t: String) { lock.withLock { if let i = tasks.firstIndex(of: t) { tasks.remove(at: i) }; update() } }
    private func update() {
        guard var d = try? JSONSerialization.data(withJSONObject: ["agent": "Claude (test)", "tasks": tasks, "screen": false]) else { return }
        d.append(10)
        try? input.fileHandleForWriting.write(contentsOf: d)
    }
}
