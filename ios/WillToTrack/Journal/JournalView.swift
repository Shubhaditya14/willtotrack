import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Daily check-in, built for under 20 seconds: big targets, "Same as yesterday", Health pre-fill.
/// Defaults to yesterday before 14:00 (logging last night) and today after.
struct JournalView: View {
    @Environment(AppModel.self) private var app
    @State private var day = JournalDay.defaultCheckIn()
    @State private var items: [JournalItem] = []
    @State private var entries: [String: JournalEntry] = [:]
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker("Day", selection: dateBinding, in: ...Date(), displayedComponents: .date)
                    Button {
                        Task {
                            let filled = (try? await app.database.fillJournalFromPreviousDay(date: day)) ?? 0
                            message = filled == 0 ? "Nothing to copy from the day before."
                                : "Copied \(filled) answer\(filled == 1 ? "" : "s") from the day before."
                        }
                    } label: {
                        Label("Same as yesterday", systemImage: "arrow.uturn.backward.circle")
                    }
                } footer: {
                    if let message { Text(message) }
                }
                ForEach(items.filter(\.active)) { item in
                    JournalItemRow(item: item, day: day, entry: entries[item.id])
                }
            }
            .navigationTitle("Journal")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { JournalInsightsView() } label: {
                        Label("Insights", systemImage: "chart.bar.xaxis")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { JournalItemsView() } label: {
                        Label("Items", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .task(id: app.activations) {
                try? await app.database.ensureDefaultJournalItems()
                do {
                    for try await all in app.database.observeJournalItems() { items = all }
                } catch {}
            }
            .task(id: day) {
                message = nil
                await prefillFromHealth()
                do {
                    for try await today in app.database.observeJournalEntries(date: day) { entries = today }
                } catch {}
            }
        }
    }

    private var dateBinding: Binding<Date> {
        Binding(get: { JournalDay.interval(day)?.start ?? .now },
                set: { day = JournalDay.string($0) })
    }

    /// Fills Health-linked items that I haven't answered myself (my answer always wins).
    private func prefillFromHealth() async {
        guard app.health.isAvailable,
              let totals = try? await app.health.dayTotals(day: day) else { return }
        let linked = (try? await app.database.journalItems())?.filter { $0.active && $0.healthSource != nil } ?? []
        let prefill = linked.compactMap { item -> JournalEntry? in
            switch item.healthSource {
            case .caffeineTime:
                return totals.lastCaffeine.map {
                    JournalEntry(date: day, itemID: item.id, valueTime: hhmm($0))
                }
            case .alcoholDrinks: return totals.alcoholDrinks.map { JournalEntry(date: day, itemID: item.id, valueNum: $0) }
            case .waterML: return totals.waterML.map { JournalEntry(date: day, itemID: item.id, valueNum: $0.rounded()) }
            case .mindfulMinutes: return totals.mindfulMinutes.map { JournalEntry(date: day, itemID: item.id, valueNum: $0.rounded()) }
            case nil: return nil
            }
        }
        try? await app.database.applyJournalHealthPrefill(prefill)
    }
}

/// One item with a control sized for a thumb. Every change is saved at once.
struct JournalItemRow: View {
    let item: JournalItem
    let day: String
    let entry: JournalEntry?
    @Environment(AppModel.self) private var app
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.name).font(.headline)
                if entry?.source == .health {
                    Label("from Health", systemImage: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.pink)
                }
                Spacer()
                if entry != nil && item.kind != .bool && item.kind != .rating {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        Task { try? await app.database.clearJournalEntry(date: day, itemID: item.id) }
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tertiary)
                    .buttonStyle(.borderless)
                }
            }
            control
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var control: some View {
        switch item.kind {
        case .bool:
            HStack(spacing: 12) {
                choice("No", selected: entry?.valueBool == false, tint: .gray) { save(bool: false) }
                choice("Yes", selected: entry?.valueBool == true, tint: .green) { save(bool: true) }
            }
        case .rating:
            HStack(spacing: 10) {
                ForEach(1...5, id: \.self) { value in
                    Button {
                        if entry?.valueNum == Double(value) { clear() } else { save(num: Double(value)) }
                    } label: {
                        Text("\(value)")
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(entry?.valueNum == Double(value) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                        in: Circle())
                            .foregroundStyle(entry?.valueNum == Double(value) ? .white : .primary)
                    }
                    .buttonStyle(.borderless)
                }
            }
        case .amount:
            let step = item.unit?.lowercased() == "ml" ? 250.0 : 1.0
            HStack(spacing: 16) {
                stepButton("minus") { save(num: max((entry?.valueNum ?? 0) - step, 0)) }
                Text(entry?.valueNum.map { "\(WorkoutFormat.number($0)) \(Self.unit(item.unit, for: $0))" } ?? "–")
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                stepButton("plus") { save(num: (entry?.valueNum ?? 0) + step) }
            }
        case .time:
            if let time = entry?.valueTime, let minutes = JournalDay.minutes(time) {
                DatePicker("Time", selection: Binding(
                    get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now },
                    set: { save(time: $0) }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
            } else {
                Button {
                    save(time: .now)
                } label: {
                    Label("Set time (now)", systemImage: "clock")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        case .note:
            TextField("Note", text: $note, axis: .vertical)
                .onAppear { note = entry?.valueText ?? "" }
                .onChange(of: entry?.valueText) { _, value in note = value ?? "" }
                .onSubmit { saveNote() }
                .onChange(of: note) { saveNote() }
        }
    }

    /// "1 drink", "2 drinks" (units are typed as plurals).
    static func unit(_ unit: String?, for value: Double) -> String {
        guard let unit else { return "" }
        return value == 1 && unit.count > 1 && unit.hasSuffix("s") ? String(unit.dropLast()) : unit
    }

    private func choice(_ title: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            if selected { clear() } else { action() }
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.quaternary), in: Capsule())
                .foregroundStyle(selected ? .white : .primary)
        }
        .buttonStyle(.borderless)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .frame(width: 56, height: 44)
                .background(.quaternary, in: Capsule())
        }
        .buttonStyle(.borderless)
    }

    private func save(bool: Bool? = nil, num: Double? = nil, time: Date? = nil) {
        var new = JournalEntry(date: day, itemID: item.id)
        new.valueBool = bool
        new.valueNum = num
        new.valueTime = time.map(hhmm)
        Task { try? await app.database.setJournalEntry(new) }
    }

    private func saveNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != (entry?.valueText ?? "") else { return }
        if text.isEmpty { return clear() }
        Task { try? await app.database.setJournalEntry(JournalEntry(date: day, itemID: item.id, valueText: text)) }
    }

    private func clear() {
        Task { try? await app.database.clearJournalEntry(date: day, itemID: item.id) }
    }
}

#Preview {
    JournalView().environment(AppModel.preview())
}

/// 24-hour "HH:MM" from the calendar, whatever the phone's 12/24-hour setting.
func hhmm(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return JournalDay.time(minutes: (c.hour ?? 0) * 60 + (c.minute ?? 0))
}
