import Foundation
import WatchConnectivity
import WatchKit
import WidgetKit
import WillToTrackModels

/// Watch end of WatchConnectivity: stores the iPhone's snapshot in this Watch's App Group for the
/// complications, and forwards journal ticks (from this app or the Watch widgets' queue) to the
/// iPhone. Delegate calls arrive on a background queue, so file access is guarded by a lock.
nonisolated final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()
    static let refreshTask = "flush-journal"

    private let lock = NSLock()
    private var listeners: [@Sendable (WidgetSnapshot) -> Void] = []
    private var routineListeners: [@Sendable ([WatchRoutine]) -> Void] = []
    private var ackListeners: [@Sendable ([String: Int]) -> Void] = []

    func activate() {
        guard WCSession.isSupported(), WCSession.default.activationState != .activated else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func onSnapshot(_ listener: @escaping @Sendable (WidgetSnapshot) -> Void) {
        lock.withLock { listeners.append(listener) }
    }

    func onRoutines(_ listener: @escaping @Sendable ([WatchRoutine]) -> Void) {
        lock.withLock { routineListeners.append(listener) }
    }

    /// [session id: revision] the iPhone has stored.
    func onWorkoutAcks(_ listener: @escaping @Sendable ([String: Int]) -> Void) {
        lock.withLock { ackListeners.append(listener) }
    }

    private static let routinesFile = "watch_routines.json"
    private static let acksFile = "watch_workout_acks.json"

    /// Routines the iPhone last sent (kept for offline use at the gym).
    static func storedRoutines() -> [WatchRoutine] {
        guard let data = AppGroup.container.flatMap({ try? Data(contentsOf: $0.appending(path: routinesFile)) }) else { return [] }
        return (try? JSONDecoder().decode([WatchRoutine].self, from: data)) ?? []
    }

    static func storedAcks() -> [String: Int] {
        guard let data = AppGroup.container.flatMap({ try? Data(contentsOf: $0.appending(path: acksFile)) }) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
    }

    // MARK: Workouts → iPhone

    /// The whole session; WatchConnectivity queues it until the iPhone is reachable (guaranteed,
    /// in order), and a message goes straight away when it is. The iPhone ignores repeats.
    func send(_ payload: WatchWorkoutPayload) {
        activate()
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated,
              let data = try? WatchWorkoutPayload.encoded(payload) else { return }
        if session.isReachable { session.sendMessage([WatchSync.workoutKey: data], replyHandler: nil, errorHandler: nil) }
        session.transferUserInfo([WatchSync.workoutKey: data])
    }

    /// Transfers still waiting for the iPhone.
    var queuedTransfers: Int {
        WCSession.isSupported() ? WCSession.default.outstandingUserInfoTransfers.filter { $0.userInfo[WatchSync.workoutKey] != nil }.count : 0
    }

    /// The snapshot stored on this Watch (with unconfirmed Watch ticks applied).
    static func stored() -> WidgetSnapshot? {
        AppGroup.container.flatMap(WidgetSnapshot.read(from:))
    }

    // MARK: Snapshot from the iPhone

    private func apply(_ payload: [String: Any]) {
        if let container = AppGroup.container {
            if let data = payload[WatchSync.routinesKey] as? Data, let routines = try? JSONDecoder().decode([WatchRoutine].self, from: data) {
                try? data.write(to: container.appending(path: Self.routinesFile), options: .atomic)
                lock.withLock { routineListeners }.forEach { $0(routines) }
            }
            if let acks = payload[WatchSync.workoutAcksKey] as? [String: Int], let data = try? JSONEncoder().encode(acks) {
                try? data.write(to: container.appending(path: Self.acksFile), options: .atomic)
                lock.withLock { ackListeners }.forEach { $0(acks) }
            }
        }
        guard let data = payload[WatchSync.snapshotKey] as? Data, let incoming = try? WidgetSnapshot.decoded(data),
              let container = AppGroup.container else { return }
        let applied = Set(payload[WatchSync.appliedKey] as? [String] ?? [])
        let merged = lock.withLock { () -> WidgetSnapshot in
            let pending = JournalToggleQueue.pruned(JournalToggleQueue.load(JournalToggleQueue.watchPending, in: container),
                                                    applied: applied, now: Date())
            try? JournalToggleQueue.save(pending, JournalToggleQueue.watchPending, in: container)
            let merged = JournalToggleQueue.applying(pending, to: incoming)
            try? merged.write(to: container)
            return merged
        }
        WidgetCenter.shared.reloadAllTimelines()
        lock.withLock { listeners }.forEach { $0(merged) }
    }

    // MARK: Journal ticks → iPhone

    /// A tick from the Watch app: shown at once, queued, and sent.
    func toggle(itemID: String, done: Bool, date: String) {
        guard let container = AppGroup.container else { return }
        let updated = lock.withLock { () -> WidgetSnapshot? in
            let queue = JournalToggleQueue.load(JournalToggleQueue.watchPending, in: container)
            try? JournalToggleQueue.save(queue + [PendingJournalToggle(itemID: itemID, done: done, date: date, at: Date())],
                                         JournalToggleQueue.watchPending, in: container)
            guard let s = WidgetSnapshot.read(from: container)?.ticking(id: itemID, done: done, now: Date()) else { return nil }
            try? s.write(to: container)
            return s
        }
        WidgetCenter.shared.reloadAllTimelines()
        if let updated { lock.withLock { listeners }.forEach { $0(updated) } }
        flush()
    }

    /// Hands unsent ticks to WatchConnectivity: a message if the iPhone is reachable (wakes the
    /// app there) and a guaranteed userInfo transfer either way. The iPhone ignores duplicates.
    func flush() {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, let container = AppGroup.container else { return }
        let unsent = lock.withLock { () -> [PendingJournalToggle] in
            var queue = JournalToggleQueue.load(JournalToggleQueue.watchPending, in: container)
            let unsent = queue.filter { !$0.sent }
            for i in queue.indices { queue[i].sent = true }
            if !unsent.isEmpty { try? JournalToggleQueue.save(queue, JournalToggleQueue.watchPending, in: container) }
            return unsent
        }
        guard !unsent.isEmpty, let data = try? JournalToggleQueue.encode(unsent) else { return }
        if session.isReachable { session.sendMessage([WatchSync.togglesKey: data], replyHandler: nil, errorHandler: nil) }
        session.transferUserInfo([WatchSync.togglesKey: data])
    }

    /// Background work: keep the app alive until WatchConnectivity has delivered everything.
    func waitUntilIdle() async {
        activate()
        for _ in 0..<50 {
            if WCSession.default.activationState == .activated && !WCSession.default.hasContentPending { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        flush()
    }

    /// Ask watchOS to wake the app in ~30 min to forward ticks made in the widgets.
    @MainActor
    func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(30 * 60), userInfo: Self.refreshTask as NSString) { _ in }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        guard state == .activated else { return }
        if !session.receivedApplicationContext.isEmpty { apply(session.receivedApplicationContext) }
        flush()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
        flush()
    }

    /// transferCurrentComplicationUserInfo arrives here.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        apply(userInfo)
        flush()
    }
}
