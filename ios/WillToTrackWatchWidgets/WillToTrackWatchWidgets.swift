import AppIntents
import SwiftUI
import WidgetKit
import WillToTrackModels

// Watch complications and Smart Stack widgets. They read only the snapshot the Watch app stored
// from the iPhone (this Watch's App Group); they never query HealthKit.

struct WatchEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var relevance: TimelineEntryRelevance?
    /// Inside the Smart Stack gym window (show "start Push A").
    var gymTime = false
    var chosenItemID: String?
}

enum WatchTimeline {
    static func current() -> WidgetSnapshot {
        AppGroup.container.flatMap(WidgetSnapshot.read(from:))
            ?? .sample(recovery: nil, strain: nil, sleep: nil, hrvFlag: nil, updatedAgo: 365 * 86_400)
    }

    static func timeline(chosenItemID: String? = nil, now: Date = Date()) -> Timeline<WatchEntry> {
        let snapshot = current()
        let entries = WidgetTimelinePlan.entries(for: snapshot, now: now).map {
            WatchEntry(date: $0.date, snapshot: snapshot,
                       relevance: TimelineEntryRelevance(score: Float($0.relevance), duration: $0.relevanceDuration),
                       gymTime: $0.relevance >= 1, chosenItemID: chosenItemID)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

func complicationRecoveryColor(_ value: Double?) -> Color {
    guard let value else { return .gray }
    return value < 34 ? .red : value < 67 ? .yellow : .green
}

// MARK: - Today complication

struct WatchTodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { WatchEntry(date: .now, snapshot: .sample()) }

    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(WatchEntry(date: .now, snapshot: context.isPreview ? .sample() : WatchTimeline.current()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        completion(WatchTimeline.timeline())
    }
}

struct WatchTodayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry

    private var s: WidgetSnapshot { entry.snapshot }
    private func num(_ d: WidgetSnapshot.Dial, _ pct: Bool = true) -> String {
        d.value.map { "\(Int($0.rounded()))\(pct ? "%" : "")" } ?? "…"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: min(max(s.recovery.value ?? 0, 0), 100), in: 0...100) {
                Text("REC")
            } currentValueLabel: {
                if let v = s.recovery.value { Text("\(Int(v.rounded()))") } else { Image(systemName: "hourglass") }
            }
            .gaugeStyle(.accessoryCircular)
            .tint(complicationRecoveryColor(s.recovery.value))
        case .accessoryCorner:
            Text(num(s.recovery, false))
                .widgetCurvesContent()
                .widgetLabel {
                    Gauge(value: min(max(s.recovery.value ?? 0, 0), 100), in: 0...100) { Text("REC") }
                        .tint(complicationRecoveryColor(s.recovery.value))
                }
        case .accessoryInline:
            Text(s.recovery.value == nil ? "Recovery calibrating" : "Rec \(num(s.recovery)) · Strain \(num(s.strain, false))")
        default:
            rectangular
        }
    }

    @ViewBuilder
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.gymTime, let r = s.routine {
                // Smart Stack, near my usual gym time.
                Label("Start \(r.name)", systemImage: "dumbbell.fill").font(.headline).widgetAccentable()
                Text("Recovery \(num(s.recovery)) · \(s.hrv.text)").font(.caption)
            } else {
                Text("Recovery \(num(s.recovery))").font(.headline).widgetAccentable()
                Text("Strain \(num(s.strain, false)) · Sleep \(num(s.sleep))").font(.caption)
            }
            Group {
                if s.isPreviousDay(at: entry.date) {
                    Text("Yesterday's scores")
                } else if s.isStale(at: entry.date), let updated = s.updatedAt {
                    Text("Updated \(updated, style: .relative) ago")
                } else {
                    Text(s.hrv.text)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WatchTodayWidget: Widget {
    let kind = "WatchToday"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchTodayProvider()) { entry in
            WatchTodayView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Recovery")
        .description("Recovery, strain and sleep from WillToTrack on your iPhone.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

// MARK: - Journal buttons (Smart Stack / rectangular)

struct WatchJournalItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Journal item"
    static let defaultQuery = WatchJournalItemQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct WatchJournalItemQuery: EntityQuery {
    private func all() -> [WatchJournalItemEntity] {
        WatchTimeline.current().journal.toggles.filter { $0.key != "creatine" && $0.onWatch }.map { .init(id: $0.id, name: $0.name) }
    }

    func entities(for identifiers: [String]) async throws -> [WatchJournalItemEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WatchJournalItemEntity] { all() }
}

struct WatchJournalConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Journal buttons"
    static let description = IntentDescription("Creatine plus one yes/no item of your choice.")

    @Parameter(title: "Second button")
    var item: WatchJournalItemEntity?
}

/// On the Watch the widget can't reach the iPhone's database: the tick is queued in this
/// Watch's App Group and shown at once; the Watch app forwards it (WatchLink.flush).
struct WatchToggleJournalItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick journal item"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemID: String
    @Parameter(title: "Done") var done: Bool

    init() {}

    init(itemID: String, done: Bool) {
        self.itemID = itemID
        self.done = done
    }

    func perform() async throws -> some IntentResult {
        guard let container = AppGroup.container else { return .result() }
        let now = Date()
        let queue = JournalToggleQueue.load(JournalToggleQueue.watchPending, in: container)
        let tick = PendingJournalToggle(itemID: itemID, done: done, date: JournalDay.defaultCheckIn(now: now), at: now)
        try JournalToggleQueue.save(queue + [tick], JournalToggleQueue.watchPending, in: container)
        if let snapshot = WidgetSnapshot.read(from: container) {
            try? snapshot.ticking(id: itemID, done: done, now: now).write(to: container)
        }
        return .result()
    }
}

struct WatchJournalProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { WatchEntry(date: .now, snapshot: .sample()) }

    func snapshot(for configuration: WatchJournalConfiguration, in context: Context) async -> WatchEntry {
        WatchEntry(date: .now, snapshot: context.isPreview ? .sample() : WatchTimeline.current(), chosenItemID: configuration.item?.id)
    }

    func timeline(for configuration: WatchJournalConfiguration, in context: Context) async -> Timeline<WatchEntry> {
        WatchTimeline.timeline(chosenItemID: configuration.item?.id)
    }

    func recommendations() -> [AppIntentRecommendation<WatchJournalConfiguration>] {
        [AppIntentRecommendation(intent: WatchJournalConfiguration(), description: "Journal buttons")]
    }
}

struct WatchJournalView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry

    var body: some View {
        let buttons = entry.snapshot.buttonToggles(chosenID: entry.chosenItemID, at: entry.date, watchOnly: true)
        if family == .accessoryCircular, let first = buttons.first {
            Button(intent: WatchToggleJournalItemIntent(itemID: first.id, done: !first.done)) {
                VStack(spacing: 0) {
                    Image(systemName: first.done ? "checkmark.circle.fill" : "circle")
                    Text(first.name).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .buttonStyle(.plain)
        } else if buttons.isEmpty {
            Text("Add a yes/no item in the Journal tab on your iPhone.").font(.caption2)
        } else {
            HStack(spacing: 6) {
                ForEach(buttons) { t in
                    Button(intent: WatchToggleJournalItemIntent(itemID: t.id, done: !t.done)) {
                        VStack(spacing: 2) {
                            Image(systemName: t.done ? "checkmark.circle.fill" : "circle").font(.title3)
                            Text(t.name).font(.caption2).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .tint(t.done ? .green : nil)
                }
            }
        }
    }
}

struct WatchJournalWidget: Widget {
    let kind = "WatchJournal"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: WatchJournalConfiguration.self, provider: WatchJournalProvider()) { entry in
            WatchJournalView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Journal buttons")
        .description("Tick creatine and one item of your choice.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

// MARK: - Previews (fake snapshots)

#Preview("Circular", as: .accessoryCircular) {
    WatchTodayWidget()
} timeline: {
    WatchEntry(date: .now, snapshot: .sample())
    WatchEntry(date: .now, snapshot: .sample(recovery: 25))
    WatchEntry(date: .now, snapshot: .sample(recovery: nil))
}

#Preview("Rectangular", as: .accessoryRectangular) {
    WatchTodayWidget()
} timeline: {
    WatchEntry(date: .now, snapshot: .sample())
    WatchEntry(date: .now, snapshot: .sample(), gymTime: true)
    WatchEntry(date: .now, snapshot: .sample(updatedAgo: 6 * 3600))
}

#Preview("Inline", as: .accessoryInline) {
    WatchTodayWidget()
} timeline: {
    WatchEntry(date: .now, snapshot: .sample())
}

#Preview("Corner", as: .accessoryCorner) {
    WatchTodayWidget()
} timeline: {
    WatchEntry(date: .now, snapshot: .sample())
    WatchEntry(date: .now, snapshot: .sample(recovery: 30))
}

#Preview("Journal", as: .accessoryRectangular) {
    WatchJournalWidget()
} timeline: {
    WatchEntry(date: .now, snapshot: .sample())
    WatchEntry(date: .now, snapshot: .sample(creatineDone: true))
}
