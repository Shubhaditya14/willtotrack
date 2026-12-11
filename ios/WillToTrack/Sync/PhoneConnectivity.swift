import Foundation
import WatchConnectivity
import WillToTrackModels
import WillToTrackStorage

/// iPhone end of WatchConnectivity (DECISIONS 2026-12-11): sends the widget snapshot and my
/// routines to the Watch, stores Watch workouts and journal ticks. The iPhone is the source of
/// truth. WCSession calls its delegate on a background queue, so state here is lock-guarded.
nonisolated final class PhoneConnectivity: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let database: AppDatabase
    private let lock = NSLock()
    private var latest: WidgetSnapshot?
    private var routines: [WatchRoutine] = []
    private var lastComplicationDials: [Double?]?
    /// A Watch workout arrived finished (AppModel computes its set cost).
    var onWorkoutFinished: @Sendable (String) -> Void = { _ in }

    init(database: AppDatabase) {
        self.database = database
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ snapshot: WidgetSnapshot) {
        lock.withLock { latest = snapshot }
        Task { await pushContext() }
    }

    func update(routines: [WatchRoutine]) {
        lock.withLock { self.routines = routines }
        Task { await pushContext() }
    }

    /// Application context = latest state, coalesced by the system and delivered when the Watch
    /// app next runs: snapshot, routines, which Watch ticks and workouts the iPhone has stored.
    /// Plus a complication push when the dials changed (wakes the Watch app; ~50 a day).
    private func pushContext() async {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired,
              session.isWatchAppInstalled else { return }
        let (snapshot, routines) = lock.withLock { (latest, self.routines) }
        var payload: [String: Any] = [WatchSync.appliedKey: appliedIDs()]
        if let snapshot, let data = try? WidgetSnapshot.encoded(snapshot) { payload[WatchSync.snapshotKey] = data }
        if let data = try? JSONEncoder().encode(routines) { payload[WatchSync.routinesKey] = data }
        payload[WatchSync.workoutAcksKey] = (try? await database.watchWorkoutAcks()) ?? [String: Int]()
        try? session.updateApplicationContext(payload)

        guard let snapshot else { return }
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

    // MARK: Watch → iPhone: journal ticks

    /// Ticks wait in an App Group inbox until the database accepts them (it is suspended while the
    /// app is in the background); called on receipt and on every activation.
    func processInbox() async {
        guard let container = AppGroup.container else { return }
        await processWorkoutInbox()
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
        await pushContext()   // tell the Watch they're in
    }

    private func appliedIDs() -> [String] {
        guard let container = AppGroup.container else { return [] }
        return lock.withLock { JournalToggleQueue.load(JournalToggleQueue.phoneApplied, in: container).map(\.id) }
    }

    // MARK: Watch → iPhone: workouts

    private static func workoutInbox() -> URL? {
        guard let folder = AppGroup.container?.appending(path: "watch_workout_inbox", directoryHint: .isDirectory) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Each received session revision waits as a file until stored (oldest revision first). Applying
    /// is idempotent, so a file processed twice changes nothing.
    func processWorkoutInbox() async {
        guard let folder = Self.workoutInbox(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let payloads = files.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? WatchWorkoutPayload.decoded($0) }.map { (url, $0) }
        }.sorted { ($0.1.session.startedAt, $0.1.revision) < ($1.1.session.startedAt, $1.1.revision) }
        guard !payloads.isEmpty else { return }
        for (url, payload) in payloads {
            do {
                if case .applied(finished: true) = try await database.applyWatchWorkout(payload) {
                    onWorkoutFinished(payload.session.id)
                }
                try? FileManager.default.removeItem(at: url)
            } catch {
                return   // database suspended: retried on the next activation
            }
        }
        await pushContext()   // acks → the Watch shows "Synced"
    }

    private func receive(_ payload: [String: Any]) {
        if let data = payload[WatchSync.workoutKey] as? Data, let folder = Self.workoutInbox() {
            try? data.write(to: folder.appending(path: "\(UUID().uuidString).json"), options: .atomic)
            Task { await processWorkoutInbox() }
        }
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
        if state == .activated { Task { await pushContext() } }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// After switching to another Watch: activate again for the new one.
    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { await pushContext() }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }
}
