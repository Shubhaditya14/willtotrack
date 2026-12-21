import Foundation
import Observation
import UserNotifications
import WillToTrackModels
import WillToTrackStorage

/// The in-progress workout, mirrored from the database. Every action writes to SQLite first;
/// `active` updates from the database observation, so the UI never holds unsaved state.
@Observable
final class WorkoutModel {
    private let database: AppDatabase
    private(set) var active: ActiveWorkout?
    /// Full-screen workout shown (false = minimised to the resume bar).
    var isPresented = false
    /// Length of the current rest, for the progress bar (falls back to the remaining time).
    private(set) var restTotal: TimeInterval?
    private(set) var defaultRest = RestTime.defaultSeconds
    var lastError: String?

    init(database: AppDatabase) {
        self.database = database
    }

    /// Mirrors the active workout; run from a long-lived `.task` (restarted on activation).
    func observe() async {
        defaultRest = (try? await database.defaultRestSeconds()) ?? RestTime.defaultSeconds
        do {
            for try await workout in database.observeActiveWorkout() { active = workout }
        } catch where AppDatabase.isSuspensionError(error) {
            // Restarted on the next activation.
        } catch {
            lastError = String(describing: error)
        }
    }

    /// Settings ▸ Default rest timer.
    func setDefaultRest(_ seconds: Int) async {
        defaultRest = seconds
        await run { try await self.database.setDefaultRestSeconds(seconds) }
    }

    func startEmptyWorkout() async {
        await run { try await self.database.startWorkout() }
        if active != nil || lastError == nil { isPresented = true }
        await RestNotifications.requestPermission()
    }

    func startRoutine(_ routineID: String) async {
        await run { try await self.database.startRoutine(id: routineID) }
        if lastError == nil { isPresented = true }
        await RestNotifications.requestPermission()
    }

    func addExercises(_ ids: [String]) async {
        guard let session = active?.session else { return }
        await run { try await self.database.addExercises(ids, to: session.id) }
    }

    func removeExercise(_ item: SessionExercise) async {
        await run { try await self.database.removeExercise(sessionExerciseID: item.id) }
    }

    func moveExercise(_ item: SessionExercise, by offset: Int) async {
        await run { try await self.database.moveExercise(sessionExerciseID: item.id, by: offset) }
    }

    func update(_ item: SessionExercise) async {
        await run { try await self.database.updateSessionExercise(item) }
    }

    func addSet(to item: SessionExercise) async {
        await run { try await self.database.addSet(to: item.id) }
    }

    func save(_ set: SetLog) async {
        await run { try await self.database.updateSet(set) }
    }

    func delete(_ set: SetLog) async {
        await run { try await self.database.deleteSet(id: set.id) }
    }

    func start(_ set: SetLog) async {
        await run { try await self.database.startSet(id: set.id) }
    }

    /// ✓ toggles completion; completing starts the rest timer (with a lock-screen notification).
    func toggleComplete(_ set: SetLog) async {
        if set.isCompleted {
            await run { try await self.database.uncompleteSet(id: set.id) }
            return
        }
        await run {
            let end = try await self.database.completeSet(id: set.id)
            self.restTotal = end.map { $0.timeIntervalSinceNow }
            if let end { RestNotifications.scheduleRestOver(at: end) } else { RestNotifications.cancelRest() }
        }
    }

    func adjustRest(by seconds: TimeInterval) async {
        guard let session = active?.session, let end = session.restEndsAt else { return }
        let newEnd = max(end.addingTimeInterval(seconds), Date())
        restTotal = (restTotal ?? end.timeIntervalSinceNow) + seconds
        await run { try await self.database.setRestEnd(sessionID: session.id, endsAt: newEnd) }
        RestNotifications.scheduleRestOver(at: newEnd)
    }

    func endRest() async {
        guard let session = active?.session else { return }
        restTotal = nil
        RestNotifications.cancelRest()
        await run { try await self.database.setRestEnd(sessionID: session.id, endsAt: nil) }
    }

    /// Saves the workout; returns its summary for the finish screen.
    func finish(sessionRPE: Double?, remindToRate: Bool) async -> FinishedWorkout? {
        guard let workout = active else { return nil }
        RestNotifications.cancelRest()
        do {
            let summary = try await database.finishWorkout(sessionID: workout.session.id,
                                                           sessionRPE: sessionRPE)
            if remindToRate { RestNotifications.scheduleRateReminder(sessionID: workout.session.id) }
            restTotal = nil
            return FinishedWorkout(sessionID: workout.session.id, summary: summary)
        } catch {
            lastError = String(describing: error)
            return nil
        }
    }

    func discard() async {
        guard let session = active?.session else { return }
        RestNotifications.cancelRest()
        restTotal = nil
        await run { try await self.database.discardWorkout(sessionID: session.id) }
        isPresented = false
    }

    private var queue: Task<Void, Never>?

    /// Runs database writes strictly in tap order (fast typing can't save an older value last).
    private func run(_ operation: @escaping () async throws -> Void) async {
        let previous = queue
        let task = Task {
            await previous?.value
            do {
                try await operation()
                self.lastError = nil
            } catch {
                self.lastError = String(describing: error)
            }
        }
        queue = task
        await task.value
    }
}

struct FinishedWorkout: Identifiable, Hashable {
    var sessionID: String
    var summary: WorkoutSummary
    var id: String { sessionID }
}

/// Local notifications (no network): rest over, and the CR-10 rating reminder.
enum RestNotifications {
    static let restID = "rest-timer"

    static func requestPermission() async {
        #if DEBUG
        if DemoMode.isOn { return }   // screenshots: no system prompt
        #endif
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])
    }

    /// Fires even with the phone locked; re-scheduling replaces the pending one.
    static func scheduleRestOver(at date: Date) {
        let interval = date.timeIntervalSinceNow
        guard interval > 0.5 else { return cancelRest() }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Time for your next set."
        content.sound = .default
        add(id: restID, content: content, after: interval)
    }

    static func cancelRest() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [restID])
    }

    /// Foster's protocol rates session RPE ~30 min after the workout.
    static func scheduleRateReminder(sessionID: String) {
        let content = UNMutableNotificationContent()
        content.title = "How hard was that workout?"
        content.body = "Rate your session RPE (CR-10) in Strength ▸ Recent workouts."
        content.sound = .default
        add(id: "session-rpe-\(sessionID)", content: content, after: 30 * 60)
    }

    private static func add(id: String, content: UNNotificationContent, after interval: TimeInterval) {
        let request = UNNotificationRequest(
            identifier: id, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

/// Shows notifications as banners while the app is open and routes taps/actions to the app.
nonisolated final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    private let app: AppModel?

    init(app: AppModel?) {
        self.app = app
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        await app?.handleNotification(action: action, category: category)
    }
}

/// Evening check-in reminder with a "Log creatine" action that works without opening the app.
enum JournalReminder {
    static let category = "JOURNAL_CHECKIN"
    static let logCreatineAction = "LOG_CREATINE"
    private static let id = "journal-reminder"

    static func registerCategories() {
        let log = UNNotificationAction(identifier: logCreatineAction, title: "Log creatine ✓", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [log], intentIdentifiers: [], options: []),
        ])
    }

    /// Repeats daily at "HH:MM".
    static func schedule(time: String) async {
        guard let minutes = JournalDay.minutes(time) else { return }
        await RestNotifications.requestPermission()
        let content = UNMutableNotificationContent()
        content.title = "Daily check-in"
        content.body = "20 seconds: creatine, caffeine, meals, stress… Tap to log."
        content.sound = .default
        content.categoryIdentifier = category
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
