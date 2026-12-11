import Foundation
import Observation
import UserNotifications
import WillToTrackModels
import WillToTrackStorage

/// App-wide state shared through the SwiftUI environment.
@Observable
final class AppModel {
    enum SeedStatus: Equatable {
        case idle, seeding
        case done(SeedResult)
        case failed(String)
    }

    let database: AppDatabase
    let health: any HealthDataSource
    let workout: WorkoutModel
    let widgets = WidgetPublisher()
    let watch: PhoneConnectivity
    private(set) var seedStatus = SeedStatus.idle
    /// Bumped each time the app returns to the foreground; views restart database observations.
    private(set) var activations = 0
    var selectedTab = AppTab.today

    enum DailyStatus: Equatable {
        case idle
        case running(DailyMetricsPipeline.Progress)
        case done(Date)
        case failed(String)
    }

    private(set) var dailyStatus = DailyStatus.idle
    private var lastDailyRun: Date?

    init(database: AppDatabase, health: any HealthDataSource) {
        self.database = database
        self.health = health
        self.workout = WorkoutModel(database: database)
        let watch = PhoneConnectivity(database: database)
        self.watch = watch
        widgets.onPublish = { watch.send($0) }
        // A Watch workout arrived finished: its per-set cost and session load (Phase 6).
        watch.onWorkoutFinished = { id in
            Task { _ = try? await WorkoutCostJob(database: database, health: health, sessionID: id).run() }
        }
        watch.activate()
    }

    /// Routines for the Watch's picker, re-sent whenever they (or last time's sets) change.
    func publishWatchRoutines() async {
        do {
            for try await routines in database.observeWatchRoutines() { watch.update(routines: routines) }
        } catch {}
    }

    /// The Watch's Apple workout reaches the iPhone's Health minutes after it ends: retry the set
    /// cost of recent Watch workouts that haven't found its heart rate yet.
    func retryWatchWorkoutCosts() async {
        guard let ids = try? await database.watchSessionsNeedingCost(since: Date().addingTimeInterval(-3 * 86_400)) else { return }
        for id in ids { _ = try? await WorkoutCostJob(database: database, health: health, sessionID: id).run() }
    }

    /// Scene became active: resume the database and finish any seeding that was interrupted.
    func sceneBecameActive() {
        AppDatabase.resume()
        activations += 1
        Task { await seedIfNeeded() }
        Task { await refreshDailyMetrics() }
        Task {
            await watch.processInbox()
            await retryWatchWorkoutCosts()
        }
    }

    /// Recomputes daily_metrics from Health (at most every 10 min unless forced).
    func refreshDailyMetrics(force: Bool = false) async {
        if case .running = dailyStatus { return }
        if !force, let last = lastDailyRun, Date().timeIntervalSince(last) < 600 { return }
        guard health.isAvailable, (try? await health.authorizationRequest()) == .alreadyRequested else { return }
        dailyStatus = .running(.init(message: "Updating…", fraction: nil))
        do {
            _ = try await DailyMetricsPipeline(database: database, health: health).run { progress in
                Task { @MainActor in
                    if case .running = self.dailyStatus { self.dailyStatus = .running(progress) }
                }
            }
            lastDailyRun = Date()
            dailyStatus = .done(Date())
        } catch {
            dailyStatus = .failed(String(describing: error))
        }
    }

    /// Seeds the exercise table from the bundled exercises.json when its version changed.
    /// Safe to call repeatedly: does nothing while seeding or once done.
    func seedIfNeeded() async {
        switch seedStatus {
        case .seeding, .done: return
        case .idle, .failed: break
        }
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") else {
            seedStatus = .failed("exercises.json is missing from the app bundle.")
            return
        }
        seedStatus = .seeding
        do {
            seedStatus = .done(try await database.seedExercisesIfNeeded(from: url))
        } catch where AppDatabase.isSuspensionError(error) {
            seedStatus = .idle  // app went to the background mid-seed; retried on next activation
        } catch {
            seedStatus = .failed(String(describing: error))
        }
    }

    /// Journal reminder: "Log creatine" saves without opening the app; a tap opens the check-in.
    func handleNotification(action: String, category: String) async {
        if action == JournalReminder.logCreatineAction {
            try? await database.logJournalYes(key: "creatine", date: JournalDay.defaultCheckIn())
        } else if action == UNNotificationDefaultActionIdentifier && category == JournalReminder.category {
            selectedTab = .journal
        }
    }

    /// In-memory database and fake health data for SwiftUI previews.
    static func preview(health: FakeHealthDataSource = FakeHealthDataSource()) -> AppModel {
        AppModel(database: try! AppDatabase.inMemory(), health: health)
    }
}
