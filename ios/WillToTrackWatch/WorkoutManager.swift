import Foundation
import HealthKit
import WatchKit
import WillToTrackModels

/// One strength workout on the Watch:
/// - an HKWorkoutSession + HKLiveWorkoutBuilder for the whole session — HR is sampled
///   continuously, the app keeps running with the wrist down, and the workout is saved to Apple
///   Health with our session id in its metadata (exact set-cost matching on the iPhone);
/// - the WatchWorkoutState, saved to disk after every tap (crash or relaunch loses nothing);
/// - the rest timer with haptics, and the sync of the whole session to the iPhone.
@Observable
@MainActor
final class WorkoutManager {
    static let shared = WorkoutManager()

    private(set) var state: WatchWorkoutState?
    private(set) var heartRate: Double?
    private(set) var healthError: String?
    private(set) var acks: [String: Int] = WatchLink.storedAcks()
    private(set) var routines: [WatchRoutine] = WatchLink.storedRoutines()
    /// Highest revision handed to WatchConnectivity for the current session.
    private(set) var lastSent: Int

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private let relay = HealthRelay()
    private var restTask: Task<Void, Never>?

    private static let stateURL = URL.applicationSupportDirectory.appending(path: "active_workout.json")
    private static let lastSentKey = "watch_workout_last_sent"

    private init() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        state = WatchWorkoutState.load(from: Self.stateURL)
        lastSent = UserDefaults.standard.integer(forKey: Self.lastSentKey)
        relay.onHeartRate = { bpm in Task { @MainActor in WorkoutManager.shared.heartRate = bpm } }
        relay.onFailure = { message in Task { @MainActor in WorkoutManager.shared.healthError = message } }
        WatchLink.shared.onRoutines { r in Task { @MainActor in WorkoutManager.shared.routines = r } }
        WatchLink.shared.onWorkoutAcks { a in Task { @MainActor in WorkoutManager.shared.acks = a } }
        scheduleRestAlert()
    }

    var isActive: Bool { state.map { !$0.isFinished } ?? false }

    enum SyncStatus: Equatable {
        case synced
        /// Handed to WatchConnectivity; `queued` transfers wait for the iPhone.
        case waiting(queued: Int)
    }

    var syncStatus: SyncStatus {
        guard let s = state, lastSent > 0 else { return .synced }
        return (acks[s.session.id] ?? 0) >= lastSent ? .synced : .waiting(queued: WatchLink.shared.queuedTransfers)
    }

    // MARK: Start, recover, finish

    func start(_ routine: WatchRoutine) async {
        guard !isActive else { return }
        let now = Date()
        state = WatchWorkoutState.start(routine, at: now)
        lastSent = 0
        save()
        send()
        await startHealthSession(at: now)
    }

    private func startHealthSession(at date: Date) async {
        guard let id = state?.session.id else { return }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()],
                                                 read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)])
            let config = HKWorkoutConfiguration()
            config.activityType = .traditionalStrengthTraining
            config.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            attach(session, builder)
            session.startActivity(with: date)
            try await builder.beginCollection(at: date)
            try await builder.addMetadata([HKMetadataKeyExternalUUID: id])
            healthError = nil
        } catch {
            healthError = "Heart rate isn't recording: \(error.localizedDescription)"
        }
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        self.session = session
        self.builder = builder
        session.delegate = relay
        builder.delegate = relay
    }

    /// After a crash or relaunch mid-workout: watchOS hands back the HKWorkoutSession that kept
    /// running; our sets come back from the saved file.
    func recover() async {
        guard session == nil, isActive else { return }
        do {
            if let recovered = try await store.recoverActiveWorkoutSession() {
                attach(recovered, recovered.associatedWorkoutBuilder())
            } else if let start = state?.session.startedAt {
                // The system ended it while we were gone: keep logging, record HR again from now.
                await startHealthSession(at: max(start, Date()))
            }
        } catch {
            healthError = "Couldn't resume heart rate: \(error.localizedDescription)"
        }
    }

    /// Ends the Apple workout (saved to Health with our id), then closes our session.
    func finish(sessionRPE: Double?) async {
        guard isActive else { return }
        let end = Date()
        var hkUUID: String?
        session?.end()
        if let builder {
            do {
                try await builder.endCollection(at: end)
                hkUUID = try await builder.finishWorkout()?.uuid.uuidString
            } catch {
                healthError = "Apple Health didn't save the workout: \(error.localizedDescription)"
            }
        }
        session = nil
        builder = nil
        heartRate = nil
        change { $0.finish(at: end, sessionRPE: sessionRPE, hkWorkoutUUID: hkUUID) }
    }

    func discard() {
        session?.end()
        builder?.discardWorkout()
        session = nil
        builder = nil
        heartRate = nil
        if var payload = state?.payload, lastSent > 0 {
            payload.revision += 1
            payload.discarded = true
            WatchLink.shared.send(payload)
        }
        clear()
    }

    /// Closes the summary after a finished workout (its transfer is queued even if not synced).
    func clear() {
        state = nil
        lastSent = 0
        UserDefaults.standard.set(0, forKey: Self.lastSentKey)
        try? FileManager.default.removeItem(at: Self.stateURL)
        restTask?.cancel()
    }

    // MARK: Logging

    func startSet() {
        change { $0.startSet(at: Date()) }
        WKInterfaceDevice.current().play(.start)
    }

    func completeSet() {
        change { $0.completeSet(at: Date()) }
        WKInterfaceDevice.current().play(.success)
    }

    /// Crown edits stay on the Watch until the next set is done (no transfer per click).
    func setWeight(_ kg: Double) { change(send: false) { $0.setWeight(kg) } }
    func setReps(_ reps: Int) { change(send: false) { $0.setReps(reps) } }
    func setDuration(_ seconds: Double) { change(send: false) { $0.setDuration(seconds) } }
    func setRPE(_ rpe: Double?, setID: String) { change { $0.setRPE(rpe, setID: setID) } }
    func addSet() { change { $0.addSet() } }
    func select(exercise: Int) { change(send: false) { $0.select(exercise: exercise) } }
    func skipRest() { change(send: false) { $0.skipRest() } }

    private func change(send shouldSend: Bool = true, _ body: (inout WatchWorkoutState) -> Void) {
        guard var s = state else { return }
        body(&s)
        state = s
        save()
        if shouldSend { send() }
        scheduleRestAlert()
    }

    private func save() {
        try? state?.save(to: Self.stateURL)
    }

    private func send() {
        guard let s = state else { return }
        WatchLink.shared.send(s.payload)
        lastSent = s.revision
        UserDefaults.standard.set(lastSent, forKey: Self.lastSentKey)
    }

    // MARK: Rest timer

    /// Two strong taps when rest is over — works with the wrist down because the workout session
    /// keeps the app running.
    private func scheduleRestAlert() {
        restTask?.cancel()
        guard let end = state?.restEndsAt, end > Date() else { return }
        restTask = Task {
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.stop)
            try? await Task.sleep(for: .milliseconds(700))
            WKInterfaceDevice.current().play(.stop)
        }
    }

    // MARK: Water Lock

    /// Locks the screen against sweaty or accidental taps; turn the Digital Crown to unlock.
    func waterLock() {
        WKInterfaceDevice.current().enableWaterLock()
    }
}

/// HealthKit calls these on its own queue; they forward to the main actor.
nonisolated final class HealthRelay: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, @unchecked Sendable {
    var onHeartRate: @Sendable (Double) -> Void = { _ in }
    var onFailure: @Sendable (String) -> Void = { _ in }

    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {}

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        onFailure("Workout session stopped: \(error.localizedDescription)")
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hr = HKQuantityType(.heartRate)
        guard collectedTypes.contains(hr), let q = workoutBuilder.statistics(for: hr)?.mostRecentQuantity() else { return }
        onHeartRate(q.doubleValue(for: .count().unitDivided(by: .minute())))
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
