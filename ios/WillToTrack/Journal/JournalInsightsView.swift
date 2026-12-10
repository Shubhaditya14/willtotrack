import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Next-morning outcomes compared for each item (ALGORITHMS.md §10). Recovery joins in Phase 5.
nonisolated enum InsightOutcome: CaseIterable, Sendable {
    case hrv, rhr, sleep, deepSleep

    var title: String {
        switch self {
        case .hrv: "Next-morning HRV"
        case .rhr: "Next-day resting HR"
        case .sleep: "Sleep that night"
        case .deepSleep: "Deep sleep that night"
        }
    }

    var unit: String {
        switch self {
        case .hrv: "ms"
        case .rhr: "bpm"
        case .sleep, .deepSleep: "min"
        }
    }

    func value(_ outcome: DailyOutcome) -> Double? {
        switch self {
        case .hrv: outcome.hrvMs
        case .rhr: outcome.rhrBpm
        case .sleep: outcome.sleepMinutes
        case .deepSleep: outcome.deepSleepMinutes
        }
    }
}

nonisolated struct ItemInsight: Identifiable, Sendable {
    struct Row: Sendable {
        var outcome: InsightOutcome
        var result: GroupDifference?
        var nYes: Int
        var nNo: Int
    }

    var item: JournalItem
    var rows: [Row]
    var id: String { item.id }
}

/// Builds every item × outcome comparison off the main thread.
nonisolated struct InsightsJob: Sendable {
    let items: [JournalItem]
    let entries: [JournalEntry]
    let outcomes: [DailyOutcome]

    @concurrent
    func run() async -> [ItemInsight] {
        let byDay = Dictionary(outcomes.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        return items.map { item in
            // Only days I answered count; the outcome is measured the next morning.
            let days = entries.filter { $0.itemID == item.id }.sorted { $0.date < $1.date }
                .compactMap { entry -> (Bool, DailyOutcome)? in
                    guard let yes = item.isYes(entry), let next = JournalDay.adding(1, to: entry.date),
                          let outcome = byDay[next] else { return nil }
                    return (yes, outcome)
                }
            let rows = InsightOutcome.allCases.map { outcome in
                let pairs = days.compactMap { yes, day in outcome.value(day).map { (yes, $0) } }
                return ItemInsight.Row(
                    outcome: outcome,
                    result: JournalStats.groupDifference(isYes: pairs.map(\.0), values: pairs.map(\.1)),
                    nYes: pairs.filter(\.0).count, nNo: pairs.filter { !$0.0 }.count)
            }
            return ItemInsight(item: item, rows: rows)
        }
    }
}

struct JournalInsightsView: View {
    @Environment(AppModel.self) private var app
    @State private var insights: [ItemInsight]?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).foregroundStyle(.secondary) }
            } else if let insights {
                ForEach(insights) { insight in
                    Section {
                        ForEach(insight.rows, id: \.outcome) { row in InsightRow(row: row) }
                    } header: {
                        Text(insight.item.name)
                    } footer: {
                        Text(insight.item.splitDescription)
                    }
                }
            } else {
                ProgressView("Comparing days…")
            }
            Section {
                EmptyView()
            } footer: {
                Text("Each value is the average difference on “yes” days minus “no” days. The 95% interval "
                     + "is a block bootstrap (7-day blocks, 2,000 resamples) because consecutive days are "
                     + "related. Hidden until there are 10 days on each side. Only days you answered count. "
                     + "With many items × 4 outcomes some differences will look real by chance, and "
                     + "nothing here controls for weekends, travel or illness. Creatine is never compared "
                     + "(see its page). Recovery is added once Phase 5 computes it.")
            }
        }
        .navigationTitle("Insights")
        .task { await load() }
    }

    private func load() async {
        guard app.health.isAvailable else {
            problem = "Apple Health isn't available on this device."
            return
        }
        let items = ((try? await app.database.journalItems()) ?? [])
            .filter { $0.insightsEnabled && $0.kind != .note && $0.key != "creatine" }
        let entries = (try? await app.database.journalEntries()) ?? []
        guard let first = entries.map(\.date).min(), let start = JournalDay.interval(first)?.start else {
            problem = "Log a few check-ins first — insights need at least 10 days on each side."
            return
        }
        do {
            let outcomes = try await app.health.dailyOutcomes(from: start, to: Date().addingTimeInterval(86_400))
            insights = await InsightsJob(items: items, entries: entries, outcomes: outcomes).run()
        } catch {
            problem = "Couldn't read Apple Health: \(error.localizedDescription)"
        }
    }
}

private struct InsightRow: View {
    let row: ItemInsight.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.outcome.title).font(.subheadline.weight(.semibold))
            if let result = row.result {
                let excludesZero = result.ciLow > 0 || result.ciHigh < 0
                Text("\(signed(result.difference)) \(row.outcome.unit)")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(excludesZero ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Text("95% CI \(signed(result.ciLow)) to \(signed(result.ciHigh)) · "
                     + "yes \(result.nYes) days, no \(result.nNo) days")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Average \(fixed(result.meanYes)) on yes days vs \(fixed(result.meanNo)) on no days")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Needs 10 days on each side — yes \(row.nYes), no \(row.nNo) so far.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func signed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))
    }

    private func fixed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}
