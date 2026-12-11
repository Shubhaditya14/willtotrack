import SwiftUI
import WidgetKit

@main
struct WillToTrackWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WatchTodayWidget()
        WatchJournalWidget()
    }
}
