import Foundation

/// Where the time of a task goes, for the speed test. The app never switches it on. It holds only names of steps and nothing of what is in a page or a task.
package enum Timeline {
    nonisolated(unsafe) private static var began: Date?
    nonisolated(unsafe) package private(set) static var marks: [(at: Double, what: String)] = []
    private static let lock = NSLock()
    package static func start() { lock.withLock { (began, marks) = (Date(), []) } }
    package static func stop() -> [(at: Double, what: String)] { lock.withLock { defer { began = nil }; return marks } }
    package static func mark(_ what: @autoclosure () -> String) { lock.withLock { if let began { marks.append((-began.timeIntervalSinceNow, what())) } } }
}
