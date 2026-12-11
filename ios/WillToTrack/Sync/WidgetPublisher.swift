import Foundation
import WidgetKit
import WillToTrackModels
import WillToTrackStorage

/// Keeps `widget_snapshot.json` current: rebuilds it whenever daily_metrics, the journal,
/// routines or workouts change (while the app runs), writes it to the App Group, asks WidgetKit
/// to reload, and hands it to the Watch link.
@MainActor
final class WidgetPublisher {
    private var lastContent: WidgetSnapshot?
    /// Called after each write (WatchConnectivity, Phase 8c).
    var onPublish: (WidgetSnapshot) -> Void = { _ in }

    func run(database: AppDatabase) async {
        do {
            for try await snapshot in database.observeWidgetSnapshot() { publish(snapshot) }
        } catch {
            // Database suspended in the background: the next activation restarts this.
        }
    }

    private func publish(_ snapshot: WidgetSnapshot) {
        guard snapshot.content != lastContent else { return }
        lastContent = snapshot.content
        var stamped = snapshot
        stamped.writtenAt = Date()
        try? AppDatabase.writeWidgetSnapshot(stamped)
        // From the foreground app this doesn't count against the widgets' refresh budget.
        WidgetCenter.shared.reloadAllTimelines()
        onPublish(stamped)
    }
}
