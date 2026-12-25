import Foundation

/// The one Live Activity, as `Island` sees it. Tests stand in for it.
@MainActor
protocol IslandLink: AnyObject {
    /// False while the user has Live Activities switched off for this app.
    var isAllowed: Bool { get }
    /// Started, and not ended or swiped away since.
    var isShowing: Bool { get }
    /// It went away by itself.
    var lost: () -> Void { get set }
    func start(_ s: IslandState) throws
    /// `alert` opens it up for a moment, without a sound.
    func update(_ s: IslandState, alert: Bool)
    func end()
    /// For quitting: returns once the island is gone.
    func endNow()
}

#if canImport(ActivityKit, _version: 313.3)
import ActivityKit

@available(macOS 27.3, *)
@MainActor
final class ActivityLink: IslandLink {
    /// A file of silence that scripts/island.sh puts into the app: an alert can't be made without a sound.
    static let silence = "island-silent.wav"
    var lost: () -> Void = {}
    private var activity: Activity<IslandAttributes>?
    private var watching: Task<Void, Never>?, last: Task<Void, Never>?
    private let info = ActivityAuthorizationInfo()

    init() {
        // One left over from an earlier run would ask a question that nothing takes the answer to.
        for a in Activity<IslandAttributes>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } }
        Task { [weak self, info] in
            for await on in info.activityEnablementUpdates where !on { self?.gone(self?.activity?.id) }
        }
    }

    var isAllowed: Bool { info.areActivitiesEnabled }
    var isShowing: Bool {
        guard let s = activity?.activityState else { return false }
        return s != .ended && s != .dismissed
    }

    func start(_ s: IslandState) throws {
        end()
        let a = try Activity<IslandAttributes>.request(attributes: IslandAttributes(), content: content(s), pushType: nil)
        activity = a
        watching = Task { [weak self] in
            for await state in a.activityStateUpdates where state == .ended || state == .dismissed { self?.gone(a.id) }
        }
    }

    func update(_ s: IslandState, alert: Bool) {
        guard let a = activity else { return }
        // The question itself is left out: this text may be shown cut off.
        let ring = alert ? AlertConfiguration(title: "\(s.title)", body: "A question is waiting.", sound: .named(Self.silence)) : nil
        let new = content(s)
        then { await a.update(new, alertConfiguration: ring) }
    }

    func end() {
        watching?.cancel()
        watching = nil
        guard let a = activity else { return }
        activity = nil
        then { await a.end(nil, dismissalPolicy: .immediate) }
    }

    func endNow() {
        watching?.cancel()
        activity = nil
        let done = DispatchSemaphore(value: 0)
        // Off the main actor, which waits right here.
        Task.detached {
            for a in Activity<IslandAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private func content(_ s: IslandState) -> ActivityContent<IslandState> { .init(state: s, staleDate: nil, relevanceScore: s.kind == .ask ? 100 : 0) }

    /// One after the other, so an older question can't land on top of a newer one.
    private func then(_ work: @escaping () async -> Void) {
        last = Task { [last] in
            await last?.value
            await work()
        }
    }

    private func gone(_ id: String?) {
        guard let id, activity?.id == id else { return }
        end()
        lost()
    }
}
#endif
