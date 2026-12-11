import AppIntents
import SwiftUI
import WidgetKit
import WillToTrackModels
import WillToTrackStorage

// MARK: - App Intents

/// A yes/no journal item, offered in the widget's "Edit Widget" screen (read from the snapshot,
/// so the list needs no database query).
struct JournalItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Journal item"
    static let defaultQuery = JournalItemQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct JournalItemQuery: EntityQuery {
    private func all() -> [JournalItemEntity] {
        SnapshotTimeline.current().journal.toggles.filter { $0.key != "creatine" }
            .map { JournalItemEntity(id: $0.id, name: $0.name) }
    }

    func entities(for identifiers: [String]) async throws -> [JournalItemEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [JournalItemEntity] { all() }
}

/// Long-press ▸ Edit Widget: which item sits next to "Creatine".
struct JournalWidgetConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Journal buttons"
    static let description = IntentDescription("Creatine plus one yes/no item of your choice.")

    @Parameter(title: "Second button")
    var item: JournalItemEntity?
}

/// The button: ticks (or unticks) a yes/no item for the current check-in day. Runs inside the
/// widget extension — the one small database write widgets are allowed (CLAUDE.md).
struct ToggleJournalItemIntent: AppIntent {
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
        let now = Date()
        // Redraw instantly from the file, then make it true in the database.
        if let snapshot = AppDatabase.readWidgetSnapshot() {
            try? AppDatabase.writeWidgetSnapshot(snapshot.ticking(id: itemID, done: done, now: now))
        }
        let database = try AppDatabase.openShared()
        let day = JournalDay.defaultCheckIn(now: now)
        if done {
            try await database.setJournalEntry(JournalEntry(date: day, itemID: itemID, valueBool: true, source: .manual), at: now)
        } else {
            try await database.clearJournalEntry(date: day, itemID: itemID)
        }
        var fresh = try await database.widgetSnapshot(now: now)
        fresh.writtenAt = now
        try AppDatabase.writeWidgetSnapshot(fresh)
        return .result()   // WidgetKit reloads this widget's timeline after an interactive intent
    }
}

// MARK: - Widget

struct JournalProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample())
    }

    func snapshot(for configuration: JournalWidgetConfiguration, in context: Context) async -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: context.isPreview ? .sample() : SnapshotTimeline.current(),
                      chosenItemID: configuration.item?.id)
    }

    func timeline(for configuration: JournalWidgetConfiguration, in context: Context) async -> Timeline<SnapshotEntry> {
        SnapshotTimeline.timeline(chosenItemID: configuration.item?.id)
    }
}

struct JournalButton: View {
    let toggle: WidgetSnapshot.JournalToggle
    var compact = false

    var body: some View {
        Button(intent: ToggleJournalItemIntent(itemID: toggle.id, done: !toggle.done)) {
            HStack(spacing: 4) {
                Image(systemName: toggle.done ? "checkmark.circle.fill" : "circle")
                Text(toggle.name).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
        }
        .tint(toggle.done ? .green : .accentColor)
        .accessibilityLabel("\(toggle.name), \(toggle.done ? "done" : "not done")")
    }
}

struct JournalWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let buttons = entry.snapshot.buttonToggles(chosenID: entry.chosenItemID, at: entry.date)
        if buttons.isEmpty {
            Text("Add a yes/no item in the Journal tab.").font(.caption)
        } else if family == .accessoryRectangular {
            VStack(spacing: 2) {
                ForEach(buttons) { JournalButton(toggle: $0, compact: true).font(.caption) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Journal", systemImage: "checklist").font(.caption.weight(.semibold))
                    Spacer()
                    if JournalDay.defaultCheckIn(now: entry.date) == entry.snapshot.journal.date {
                        Text("\(entry.snapshot.journal.answered)/\(entry.snapshot.journal.total)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ForEach(buttons) { JournalButton(toggle: $0).font(.subheadline).buttonStyle(.bordered) }
            }
        }
    }
}

/// "✓ Creatine" + one chosen yes/no item, on the Home Screen and Lock Screen.
struct JournalWidget: Widget {
    let kind = "Journal"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: JournalWidgetConfiguration.self, provider: JournalProvider()) { entry in
            JournalWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Journal buttons")
        .description("Tick creatine and one item of your choice without opening the app.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

#Preview("Journal small", as: .systemSmall) {
    JournalWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample())
    SnapshotEntry(date: .now, snapshot: .sample(creatineDone: true), chosenItemID: "J3")
}

#Preview("Journal lock", as: .accessoryRectangular) {
    JournalWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample())
}
