import Charts
import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Exercise screen: my records, a progress chart and every session I did it in. Empty (no
/// sections) for an exercise I've never logged.
struct ExerciseProgressSections: View {
    let exercise: Exercise
    @Environment(AppModel.self) private var app
    @State private var history: [ExerciseHistoryEntry] = []
    @State private var tracking = ExerciseTracking.weightReps
    @State private var bests: [ExerciseBest] = []
    @State private var prSessions: [PersonalRecordKind: Set<String>] = [:]
    @State private var metric = Metric.e1rm

    enum Metric: String, CaseIterable, Identifiable {
        case e1rm = "Est. 1RM", topSet = "Top set", volume = "Volume", hold = "Longest hold"
        var id: String { rawValue }

        var recordKind: PersonalRecordKind {
            switch self {
            case .e1rm: .e1rm
            case .topSet: .heaviestWeight
            case .volume: .sessionVolume
            case .hold: .longestHold
            }
        }

        func value(_ e: ExerciseHistoryEntry) -> Double? {
            switch self {
            case .e1rm: e.bestE1RM
            case .topSet: e.topWeightKg
            case .volume: e.volumeKg > 0 ? e.volumeKg : nil
            case .hold: e.longestHoldSeconds
            }
        }
    }

    private var metrics: [Metric] {
        switch tracking {
        case .duration: [.hold]
        case .assisted: [.topSet]
        case .weightReps: [.e1rm, .topSet, .volume]
        }
    }

    var body: some View {
        Group {
            if !history.isEmpty {
                Section("Your records") {
                    ForEach(recordRows, id: \.0) { title, value, date in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(value).monospacedDigit()
                                Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary)
                            }
                        } label: {
                            Text(title)
                        }
                    }
                }
                Section {
                    if metrics.count > 1 {
                        Picker("Chart", selection: $metric) {
                            ForEach(metrics) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    chart
                } header: {
                    Text("Progress")
                } footer: {
                    Text(metric == .e1rm ? "Best Epley estimate per workout (sets of ≤ 10 reps). Yellow = a PR that day."
                         : "Per workout. Yellow = a PR that day.")
                }
                Section("History") {
                    ForEach(history) { e in
                        NavigationLink {
                            SessionDetailView(sessionID: e.sessionID)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(e.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.weight(.semibold))
                                    if let name = e.sessionName { Text(name).font(.caption).foregroundStyle(.secondary) }
                                }
                                Text(e.sets.map { s in
                                    (s.setType.badge.map { "\($0) " } ?? "")
                                        + WorkoutFormat.set(weightKg: s.weightKg, reps: s.reps, durationSeconds: s.durationSeconds, tracking: e.tracking)
                                }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .task(id: app.activations) { await load() }
    }

    @ViewBuilder
    private var chart: some View {
        let points = history.reversed().compactMap { e in metric.value(e).map { (e, $0) } }
        let prs = prSessions[metric.recordKind] ?? []
        if points.count < 2 {
            Text("The chart appears after two workouts.").font(.caption).foregroundStyle(.secondary)
        } else {
            Chart(points, id: \.0.sessionID) { e, v in
                LineMark(x: .value("Date", e.date), y: .value(metric.rawValue, v))
                    .foregroundStyle(.tint)
                PointMark(x: .value("Date", e.date), y: .value(metric.rawValue, v))
                    .foregroundStyle(prs.contains(e.sessionID) ? Color.yellow : Color.accentColor)
                    .symbolSize(prs.contains(e.sessionID) ? 70 : 25)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(metric == .hold ? "s" : "kg")
            .frame(height: 180)
        }
    }

    /// Heaviest, e1RM, set and session volume, longest hold, then most reps at my 3 heaviest weights.
    private var recordRows: [(String, String, Date)] {
        let fixed = bests.filter { $0.kind != .repsAtWeight }.map {
            (RecordFormat.title($0.kind, tracking: tracking),
             RecordFormat.value($0.kind, $0.value, weightKg: $0.weightKg, tracking: tracking), $0.achievedAt)
        }
        let reps = bests.filter { $0.kind == .repsAtWeight }.sorted { ($0.weightKg ?? 0) > ($1.weightKg ?? 0) }.prefix(3).map {
            ("Most reps @ \(RecordFormat.kg($0.weightKg ?? 0))", "\(Int($0.value.rounded()))", $0.achievedAt)
        }
        return fixed + reps
    }

    private func load() async {
        history = (try? await app.database.exerciseHistory(exerciseID: exercise.id)) ?? []
        if let b = try? await app.database.exerciseBests(exerciseID: exercise.id) {
            tracking = b.tracking
            bests = b.bests
        }
        let records = (try? await app.database.records(exerciseID: exercise.id)) ?? []
        prSessions = Dictionary(grouping: records, by: \.record.kind).mapValues { Set($0.map(\.record.sessionID)) }
        if !metrics.contains(metric) { metric = metrics[0] }
    }
}
