//
//  WillToTrackApp.swift
//  WillToTrack
//
//  Created by Shubhaditya Bechan on 09/12/26.
//

import SwiftUI
import UserNotifications
import WillToTrackStorage

@main
struct WillToTrackApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let startup: Result<AppModel, any Error>
    /// Retained here: the notification center only keeps a weak reference to its delegate.
    private let notificationPresenter: NotificationPresenter

    init() {
        let startup = Result {
            #if DEBUG
            if DemoMode.isOn {   // screenshots: in-memory database, synthetic Health data
                return AppModel(database: try AppDatabase.inMemory(), health: DemoHealthDataSource())
            }
            #endif
            return AppModel(database: try AppDatabase.openShared(), health: HealthKitDataSource())
        }
        self.startup = startup
        notificationPresenter = NotificationPresenter(app: try? startup.get())
        UNUserNotificationCenter.current().delegate = notificationPresenter
        JournalReminder.registerCategories()
    }

    var body: some Scene {
        WindowGroup {
            switch startup {
            case .success(let app):
                RootView()
                    .environment(app)
                    .task {
                        await app.seedIfNeeded()
                        #if DEBUG
                        if DemoMode.isOn {
                            if let tab = DemoMode.initialTab { app.selectedTab = tab }
                            await DemoMode.populate(app)
                        }
                        #endif
                    }
            case .failure(let error):
                ContentUnavailableView(
                    "Can't open the database", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(String(describing: error)))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Release SQLite locks in the shared container before iOS suspends the app.
            switch phase {
            case .background:
                AppDatabase.suspend()
            case .active:
                if case .success(let app) = startup { app.sceneBecameActive() } else { AppDatabase.resume() }
            default:
                break
            }
        }
    }
}
