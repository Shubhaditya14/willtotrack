import SwiftUI
import WidgetKit
import WillToTrackModels
import WillToTrackStorage

/// One timeline entry = the snapshot as it should look at `date`.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var relevance: TimelineEntryRelevance?
    /// Journal widget: my chosen item.
    var chosenItemID: String?
}

enum SnapshotTimeline {
    /// Reads `widget_snapshot.json` from the App Group (sample data if the app never wrote it).
    static func current() -> WidgetSnapshot {
        AppDatabase.readWidgetSnapshot() ?? .sample(recovery: nil, strain: nil, sleep: nil, hrvFlag: nil, updatedAgo: 365 * 86_400)
    }

    /// Entries now, when the data goes stale, at midnight and around my usual gym time. WidgetKit
    /// renders them ahead of time and asks again after the last one (.atEnd); the app also forces
    /// a reload whenever it writes a new snapshot.
    static func timeline(chosenItemID: String? = nil, now: Date = Date()) -> Timeline<SnapshotEntry> {
        let snapshot = current()
        let entries = WidgetTimelinePlan.entries(for: snapshot, now: now).map {
            SnapshotEntry(date: $0.date, snapshot: snapshot,
                          relevance: TimelineEntryRelevance(score: Float($0.relevance), duration: $0.relevanceDuration),
                          chosenItemID: chosenItemID)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample())
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? .sample() : SnapshotTimeline.current()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        completion(SnapshotTimeline.timeline())
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        switch family {
        case .systemSmall: SmallTodayView(snapshot: entry.snapshot, now: entry.date)
        case .systemMedium: MediumTodayView(snapshot: entry.snapshot, now: entry.date)
        case .accessoryCircular: RecoveryGaugeView(snapshot: entry.snapshot)
        case .accessoryRectangular: RectangularTodayView(snapshot: entry.snapshot, now: entry.date)
        case .accessoryInline: InlineTodayView(snapshot: entry.snapshot)
        default: SmallTodayView(snapshot: entry.snapshot, now: entry.date)
        }
    }
}

/// Recovery / strain / sleep on the Home and Lock Screen.
struct TodayWidget: Widget {
    let kind = "Today"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Recovery, strain and sleep — updated when WillToTrack recomputes from Apple Health.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Previews (fake snapshots)

private let previewNow = Date()

#Preview("Small", as: .systemSmall) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: previewNow, snapshot: .sample())
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: 22, hrvFlag: -1))
    SnapshotEntry(date: previewNow, snapshot: .sample(updatedAgo: 6 * 3600))
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: nil, strain: nil, sleep: nil, hrvFlag: nil))
}

#Preview("Medium", as: .systemMedium) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: previewNow, snapshot: .sample())
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: 48, strain: 88, sleep: 71, updatedAgo: 6 * 3600))
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: nil, strain: nil, sleep: nil, hrvFlag: nil))
}

#Preview("Lock circular", as: .accessoryCircular) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: previewNow, snapshot: .sample())
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: nil))
}

#Preview("Lock rectangular", as: .accessoryRectangular) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: previewNow, snapshot: .sample())
    SnapshotEntry(date: previewNow, snapshot: .sample(updatedAgo: 6 * 3600))
}

#Preview("Lock inline", as: .accessoryInline) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: previewNow, snapshot: .sample())
    SnapshotEntry(date: previewNow, snapshot: .sample(recovery: nil))
}
