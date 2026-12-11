import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Manage check-in items (add, edit, reorder, archive) and the evening reminder.
struct JournalItemsView: View {
    @Environment(AppModel.self) private var app
    @State private var items: [JournalItem] = []
    @State private var reminderTime: String?
    @State private var editing: JournalItem?

    var body: some View {
        List {
            Section {
                Toggle("Evening reminder", isOn: Binding(
                    get: { reminderTime != nil },
                    set: { setReminder($0 ? (reminderTime ?? "21:30") : nil) }))
                if let reminderTime, let minutes = JournalDay.minutes(reminderTime) {
                    DatePicker("Time", selection: Binding(
                        get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
                        set: { setReminder(hhmm($0)) }), displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text("Tapping the reminder opens the check-in. Long-press it for “Log creatine ✓” without opening the app.")
            }
            Section("Check-in items") {
                ForEach(items.filter(\.active)) { item in
                    NavigationLink { JournalItemDetailView(item: item) } label: { itemLabel(item) }
                }
                .onMove { from, to in
                    var active = items.filter(\.active)
                    active.move(fromOffsets: from, toOffset: to)
                    Task { try? await app.database.reorderJournalItems(active.map(\.id) + items.filter { !$0.active }.map(\.id)) }
                }
                Button {
                    editing = JournalItem(name: "", kind: .bool)
                } label: {
                    Label("Add item", systemImage: "plus.circle.fill")
                }
            }
            let archived = items.filter { !$0.active }
            if !archived.isEmpty {
                Section("Archived (history kept)") {
                    ForEach(archived) { item in
                        NavigationLink { JournalItemDetailView(item: item) } label: { itemLabel(item) }
                    }
                }
            }
        }
        .navigationTitle("Items")
        .toolbar { EditButton() }
        .sheet(item: $editing) { item in
            NavigationStack { JournalItemEditor(item: item, isNew: true) }
        }
        .task {
            reminderTime = try? await app.database.journalReminderTime()
            do {
                for try await all in app.database.observeJournalItems() { items = all }
            } catch {}
        }
    }

    private func itemLabel(_ item: JournalItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
            Text([item.kind.displayName, item.unit, item.healthSource.map { "Health: \($0.displayName)" }]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func setReminder(_ time: String?) {
        reminderTime = time
        Task {
            try? await app.database.setJournalReminderTime(time)
            if let time { await JournalReminder.schedule(time: time) } else { JournalReminder.cancel() }
        }
    }
}

extension JournalItem {
    /// How Insights splits days into yes / no for this item.
    var splitDescription: String {
        switch kind {
        case .bool: "Yes vs no"
        case .time: "At/after \(JournalDay.time(minutes: Int(insightThreshold ?? 22 * 60))) vs earlier"
        case .amount: "More than \(WorkoutFormat.number(insightThreshold ?? 0)) \(unit ?? "") vs not"
        case .rating: "\(Int(insightThreshold ?? 4))+ vs lower"
        case .note: "Not compared"
        }
    }
}

/// Streak, consistency and history for one item.
struct JournalItemDetailView: View {
    let item: JournalItem
    @Environment(AppModel.self) private var app
    @State private var current: JournalItem?
    @State private var days: [Int] = []
    @State private var editing = false

    var body: some View {
        let shown = current ?? item
        let today = JournalDay.number(JournalDay.string(.now)) ?? 0
        let created = shown.createdAt.flatMap { JournalDay.number(JournalDay.string($0)) } ?? (days.min() ?? today)
        List {
            Section {
                LabeledContent("Current streak", value: "\(JournalStats.currentStreak(days: days, today: today)) days")
                LabeledContent("Last 30 days", value: percent(JournalStats.consistency(
                    days: days, firstDay: max(created, today - 29), today: today)))
                LabeledContent("Since added", value: percent(JournalStats.consistency(
                    days: days, firstDay: created, today: today)))
                LastDaysGrid(days: Set(days), today: today)
            } header: {
                Text("Consistency")
            } footer: {
                Text(shown.kind == .bool ? "Counts days answered “Yes”." : "Counts days with a value.")
            }
            if shown.key == "creatine" {
                Section("Why creatine isn't correlated") {
                    Text("Creatine works by slowly saturating muscle stores over weeks of daily use, so "
                         + "whether you took it on one particular day says almost nothing about the "
                         + "next morning. Comparing “yes” and “no” days would only pick up noise and "
                         + "coincidences — what matters is taking it consistently, which is what this shows.")
                }
            } else {
                Section("Insights") {
                    Text(shown.insightsEnabled ? shown.splitDescription : "Not included in Insights.")
                }
            }
            Section {
                Button("Edit item") { editing = true }
                Button(shown.active ? "Archive (keeps history)" : "Restore to check-in") {
                    Task {
                        try? await app.database.setJournalItemArchived(id: shown.id, archived: shown.active)
                        await load()
                    }
                }
            }
        }
        .navigationTitle(shown.name)
        .sheet(isPresented: $editing, onDismiss: { Task { await load() } }) {
            NavigationStack { JournalItemEditor(item: shown, isNew: false) }
        }
        .task { await load() }
    }

    private func load() async {
        current = (try? await app.database.journalItems())?.first { $0.id == item.id }
        days = ((try? await app.database.journalEntries()) ?? [])
            .filter { $0.itemID == item.id && $0.counts }
            .compactMap { JournalDay.number($0.date) }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Last 5 weeks as dots (filled = logged).
private struct LastDaysGrid: View {
    let days: Set<Int>
    let today: Int

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach((today - 34)...today, id: \.self) { day in
                Circle()
                    .fill(days.contains(day) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    .frame(height: 14)
                    .overlay {
                        if day == today { Circle().stroke(.primary, lineWidth: 1) }
                    }
            }
        }
        .padding(.vertical, 4)
        .accessibilityLabel("\(days.filter { $0 > today - 35 }.count) of the last 35 days logged")
    }
}

/// Add or edit an item. Kind is fixed once an item exists (its history depends on it).
struct JournalItemEditor: View {
    @State var item: JournalItem
    let isNew: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name, e.g. Cold shower", text: $item.name)
                Picker("Kind", selection: $item.kind) {
                    ForEach(JournalKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .disabled(!isNew)
                if item.kind == .amount {
                    TextField("Unit (drinks, mL, min…)", text: Binding(
                        get: { item.unit ?? "" }, set: { item.unit = $0.isEmpty ? nil : $0 }))
                }
                let sources = JournalHealthSource.allCases.filter { $0.kind == item.kind }
                if !sources.isEmpty {
                    Picker("Fill from Apple Health", selection: $item.healthSource) {
                        Text("Off").tag(JournalHealthSource?.none)
                        ForEach(sources, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                    }
                }
            }
            if item.kind != .note && item.key != "creatine" {
                Section {
                    Toggle("Include in Insights", isOn: $item.insightsEnabled)
                    if item.insightsEnabled { thresholdControl }
                } header: {
                    Text("Insights")
                } footer: {
                    Text("Splits days into “yes” and “no” to compare next-morning HRV, resting HR and sleep.")
                }
            }
            if item.kind == .bool {
                Section {
                    Toggle("Show on Apple Watch", isOn: $item.onWatch)
                } footer: {
                    Text("Quick-tick it in the Watch app and the Watch journal complication.")
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(isNew ? "New item" : "Edit item")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task {
                        do {
                            try await app.database.saveJournalItem(item)
                            dismiss()
                        } catch {
                            self.error = String(describing: error)
                        }
                    }
                }
                .disabled(item.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var thresholdControl: some View {
        switch item.kind {
        case .time:
            let minutes = Int(item.insightThreshold ?? 22 * 60)
            DatePicker("“Yes” at or after", selection: Binding(
                get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
                set: { item.insightThreshold = Double(JournalDay.minutes(hhmm($0)) ?? minutes) }),
                       displayedComponents: .hourAndMinute)
        case .amount:
            Stepper("“Yes” if more than \(WorkoutFormat.number(item.insightThreshold ?? 0)) \(item.unit ?? "")",
                    value: Binding(get: { item.insightThreshold ?? 0 }, set: { item.insightThreshold = $0 }),
                    in: 0...10_000, step: item.unit?.lowercased() == "ml" ? 250 : 1)
        case .rating:
            Stepper("“Yes” if \(Int(item.insightThreshold ?? 4)) or more",
                    value: Binding(get: { item.insightThreshold ?? 4 }, set: { item.insightThreshold = $0 }),
                    in: 2...5)
        case .bool, .note:
            EmptyView()
        }
    }
}
