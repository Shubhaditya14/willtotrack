import SwiftUI
import WatchKit
import WillToTrackModels

@main
struct WillToTrackWatchApp: App {
    @WKApplicationDelegateAdaptor private var appDelegate: WatchAppDelegate
    @State private var store = WatchStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(WorkoutManager.shared)
                .task { await WorkoutManager.shared.recover() }   // relaunched mid-workout
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { WatchLink.shared.flush() }
            if phase == .background { WatchLink.shared.scheduleRefresh() }
        }
        // Woken by the iPhone's snapshot (complication push or application context).
        .backgroundTask(.watchConnectivity) {
            await WatchLink.shared.waitUntilIdle()
        }
        // Woken by our own schedule: forward ticks made in the widgets.
        .backgroundTask(.appRefresh(WatchLink.refreshTask)) {
            await WatchLink.shared.waitUntilIdle()
            await WatchLink.shared.scheduleRefresh()
        }
    }
}

/// watchOS relaunches the app after a crash while a workout session is running and calls this.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { await WorkoutManager.shared.recover() }
    }
}

/// What the Watch app shows: the latest snapshot the iPhone sent.
@Observable
@MainActor
final class WatchStore {
    var snapshot: WidgetSnapshot?

    init() {
        snapshot = WatchLink.stored()
        WatchLink.shared.onSnapshot { [weak self] s in
            Task { @MainActor in self?.snapshot = s }
        }
        WatchLink.shared.activate()
    }
}
