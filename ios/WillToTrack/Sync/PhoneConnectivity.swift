import Foundation
import WatchConnectivity
import WillToTrackModels
import WillToTrackStorage

/// iPhone end of WatchConnectivity (DECISIONS 2026-12-11): sends the widget snapshot to the Watch
/// and applies journal ticks made on the Watch. WCSession calls its delegate on a background
/// queue, so state here is guarded by a lock.
nonisolated final class PhoneConnectivity: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let database: AppDatabase
    private let lock = NSLock()
    private var latest: WidgetSnapshot?
    private var lastComplicationDials: [Double?]?

    init(database: AppDatabase) {
        self.database = database
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Latest state for the Watch app (coalesced by the system); a complication push when the
    /// dials changed (wakes the Watch app; ~50 a day, only with our complication on the face).
    func send(_ snapshot: WidgetSnapshot) {
        lock.withLock { latest = snapshot }
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired,
              session.isWatchAppInstalled, let data = try? WidgetSnapshot.encoded(snapshot) else { return }
        let payload: [String: Any] = [WatchSync.snapshotKey: data, WatchSync.appliedKey: appliedIDs()]
        try? session.updateApplicationContext(payload)
        let dials = [snapshot.recovery.value, snapshot.strain.value, snapshot.sleep.value]
        let push = lock.withLock { () -> Bool in
            guard dials != lastComplicationDials else { return false }
            lastComplicationDials = dials
            return true
        }
        if push, session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(payload)
        }
    }

    // MARK: Watch → iPhone journal ticks

    /// Ticks wait in an App Group inbox until the database accepts them (it is suspended while the
    /// app is in the background); called on receipt and on every activation.
    func processInbox() async {
        guard let container = AppGroup.container else { return }
        let inbox = lock.withLock { JournalToggleQueue.load(JournalToggleQueue.phoneInbox, in: container) }
        guard !inbox.isEmpty else { return }
        do {
            try await database.applyJournalToggles(inbox)
        } catch {
            return   // retried on the next activation
        }
        lock.withLock {
            let rest = JournalToggleQueue.load(JournalToggleQueue.phoneInbox, in: container)
                .filter { t in !inbox.contains { $0.id == t.id } }
            try? JournalToggleQueue.save(rest, JournalToggleQueue.phoneInbox, in: container)
            let applied = (JournalToggleQueue.load(JournalToggleQueue.phoneApplied, in: container) + inbox).suffix(100)
            try? JournalToggleQueue.save(Array(applied), JournalToggleQueue.phoneApplied, in: container)
        }
        if let latest = lock.withLock({ latest }) { send(latest) }   // tell the Watch they're in
    }

    private func appliedIDs() -> [String] {
        guard let container = AppGroup.container else { return [] }
        return lock.withLock { JournalToggleQueue.load(JournalToggleQueue.phoneApplied, in: container).map(\.id) }
    }

    private func receive(_ payload: [String: Any]) {
        guard let data = payload[WatchSync.togglesKey] as? Data, let toggles = try? JournalToggleQueue.decode(data),
              !toggles.isEmpty, let container = AppGroup.container else { return }
        lock.withLock {
            let inbox = JournalToggleQueue.load(JournalToggleQueue.phoneInbox, in: container)
            let new = toggles.filter { t in !inbox.contains { $0.id == t.id } }
            try? JournalToggleQueue.save(inbox + new, JournalToggleQueue.phoneInbox, in: container)
        }
        Task { await processInbox() }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        if state == .activated, let latest = lock.withLock({ latest }) { send(latest) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// After switching to another Watch: activate again for the new one.
    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        if let latest = lock.withLock({ latest }) { send(latest) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }
}
