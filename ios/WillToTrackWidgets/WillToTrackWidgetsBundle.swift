import SwiftUI
import WidgetKit

@main
struct WillToTrackWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        JournalWidget()
    }
}
