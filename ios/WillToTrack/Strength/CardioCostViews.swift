import Charts
import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Loads, computes (once per algorithm version) and holds a workout's cardio-cost data.
@Observable
final class CardioCostModel {
    private(set) var session: SessionMetricsRow?
    private(set) var sets: [String: SetMetricsRow] = [:]
    private(set) var history: [String: [Double]] = [:]
    private(set) var heartRate: [HeartRatePoint] = []
    private(set) var outcome: WorkoutCostJob.Outcome?
    private(set) var isComputing = false

    func load(app: AppModel, workout: ActiveWorkout, recompute: Bool = false) async {
        (session, sets) = (try? await app.database.workoutMetrics(sessionID: workout.session.id)) ?? (nil, [:])
        let stale = session == nil || session?.algoVersion != WillToTrackAlgorithms.algoVersion()
        if (recompute || stale) && workout.session.endedAt != nil && app.health.isAvailable {
            isComputing = true
            outcome = try? await WorkoutCostJob(database: app.database, health: app.health,
                                                sessionID: workout.session.id).run()
            isComputing = false
            (session, sets) = (try? await app.database.workoutMetrics(sessionID: workout.session.id)) ?? (nil, [:])
        }
        for entry in workout.entries where history[entry.exercise.id] == nil {
            history[entry.exercise.id] = try? await app.database.setCostHistory(exerciseID: entry.exercise.id)
        }
        if session?.hkWorkoutUUID != nil, let end = workout.session.endedAt {
            heartRate = (try? await app.health.heartRate(from: workout.session.startedAt.addingTimeInterval(-300),
                                                         to: end.addingTimeInterval(300))) ?? []
        }
    }

    /// "felt RPE 8 · cardio cost: high (82nd percentile for this exercise)", or "—" with a reason.
    func line(for set: SetLog) -> String? {
        guard set.isCompleted else { return nil }
        let felt = set.rpe.map { "felt RPE \(WorkoutFormat.rpe($0))" }
        guard session?.hkWorkoutUUID != nil, let metrics = sets[set.id] else { return felt }
        let cost: String
        if let quality = metrics.quality.flatMap(SetCost.Quality.init(rawValue:)) {
            cost = "cardio cost — \(quality.reason)"
        } else if let value = metrics.hrCost {
            let past = history[set.exerciseID] ?? []
            if past.count >= 5 {
                let rank = Int((Double(past.filter { $0 <= value }.count) / Double(past.count) * 100).rounded())
                let level = rank < 34 ? "low" : rank < 67 ? "moderate" : "high"
                cost = "cardio cost: \(level) (\(ordinal(rank)) percentile for this exercise)"
            } else {
                cost = "cardio cost \(value.formatted(.number.precision(.fractionLength(2)))) HRR·min (building history)"
            }
        } else {
            cost = "cardio cost —"
        }
        return [felt, cost].compactMap { $0 }.joined(separator: " · ")
    }

    private func ordinal(_ n: Int) -> String {
        let suffix = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(suffix)"
    }
}

/// "Cardio cost" section of a finished workout: status, HR curve with set windows, loads.
struct CardioCostSection: View {
    let workout: ActiveWorkout
    let model: CardioCostModel
    let recompute: () -> Void

    var body: some View {
        Section {
            if model.isComputing {
                ProgressView("Reading heart rate…")
            } else if model.session?.hkWorkoutUUID == nil {
                Label("Start a strength workout on your Watch next time to get set HR data.",
                      systemImage: "applewatch")
                    .font(.subheadline)
                if case .missing(let reason) = model.outcome {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                heartRateChart
            }
            if let session = model.session {
                HStack(alignment: .top) {
                    load("sRPE load", session.srpeLoad, "Foster: session CR-10 × minutes")
                    Divider()
                    load("HR-TRIMP", session.hrTrimp, session.hrMinutes.map {
                        "Banister, \(Int($0.rounded())) min of HR" + ((session.hrCoverage ?? 1) < 0.5 ? " — insufficient HR" : "")
                    } ?? "needs Watch HR")
                }
            }
            Button("Recompute", systemImage: "arrow.clockwise", action: recompute)
                .font(.footnote)
                .disabled(model.isComputing)
        } header: {
            Text("Cardio cost")
        } footer: {
            Text("Cardio cost is how much a set raised your heart rate above its pre-set level "
                 + "(ALGORITHMS.md §6) — not how hard it was: heavy low-rep sets barely move HR. "
                 + "sRPE and HR-TRIMP are shown side by side and never added together.")
        }
    }

    private var heartRateChart: some View {
        let windows = workout.entries.flatMap(\.sets).compactMap { set -> (Date, Date)? in
            guard let start = set.startedAt, let end = set.endedAt else { return nil }
            return (start, end)
        }
        let ticks = workout.entries.flatMap(\.sets).filter { $0.startedAt == nil }.compactMap(\.endedAt)
        let low = (model.heartRate.map(\.bpm).min() ?? 60) - 5, high = (model.heartRate.map(\.bpm).max() ?? 180) + 5
        return Chart {
            ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                RectangleMark(xStart: .value("Set start", window.0), xEnd: .value("Set end", window.1),
                              yStart: .value("Low", low), yEnd: .value("High", high))
                    .foregroundStyle(.tint.opacity(0.18))
            }
            ForEach(Array(ticks.enumerated()), id: \.offset) { _, end in
                RuleMark(x: .value("Set done", end)).foregroundStyle(.tint.opacity(0.35))
            }
            ForEach(Array(model.heartRate.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Time", point.date), y: .value("HR", point.bpm))
                    .foregroundStyle(.red)
                    .interpolationMethod(.monotone)
            }
        }
        .chartYScale(domain: low...high)
        .chartYAxisLabel("bpm")
        .frame(height: 180)
        .accessibilityLabel("Heart rate during the workout with set windows shaded")
    }

    private func load(_ title: String, _ value: Double?, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.map { "\(Int($0.rounded())) AU" } ?? "—").font(.title3.weight(.semibold))
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
