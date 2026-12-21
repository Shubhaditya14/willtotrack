import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels

/// What a dial or card can explain.
enum ExplainTopic: String, Identifiable {
    case recovery, strain, sleep, hrv, rhr, load, vo2, workouts, journal
    var id: String { rawValue }
}

/// "Why is it 62%?": today's inputs, the formula in words, the source, data-quality notes.
struct ExplainSheet: View {
    let topic: ExplainTopic
    let day: DailyMetrics?
    let loads: [WorkoutLoad]
    /// Up to 90 days ending on the day shown (charts).
    var history: [DailyMetrics] = []
    var vo2: [HealthSample] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if hasChart {
                    Section { chart.padding(.vertical, Theme.Space.s) }
                }
                Section("Today's inputs") {
                    ForEach(inputs, id: \.0) { LabeledContent($0.0, value: $0.1) }
                    if inputs.isEmpty { Text("No data for this day.").foregroundStyle(.secondary) }
                }
                Section("How it's calculated") { Text(formula) }
                Section("Source") {
                    Text(source).font(.footnote)
                }
                if !notes.isEmpty {
                    Section("Data quality") {
                        ForEach(notes, id: \.self) { Text($0).font(.footnote) }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var hasChart: Bool {
        switch topic {
        case .hrv: history.contains { $0.hrvLn != nil }
        case .rhr: history.contains { $0.rhr != nil }
        case .load: !history.isEmpty
        case .vo2: vo2.count > 1
        default: false
        }
    }

    @ViewBuilder
    private var chart: some View {
        switch topic {
        case .hrv: HRVBandChart(days: Array(history.suffix(60)))
        case .rhr: RHRChart(days: Array(history.suffix(60)))
        case .load: LoadChart(days: history)
        case .vo2: VO2Chart(samples: vo2)
        default: EmptyView()
        }
    }

    private var title: String {
        switch topic {
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .sleep: "Sleep"
        case .hrv: "HRV vs your normal range"
        case .rhr: "Resting heart rate"
        case .load: "Fitness, fatigue & form"
        case .vo2: "VO2 max"
        case .workouts: "Workouts & strain"
        case .journal: "Journal"
        }
    }

    private func f(_ v: Double?, _ digits: Int = 0, _ unit: String = "") -> String {
        v.map { $0.formatted(.number.precision(.fractionLength(digits))) + unit } ?? "—"
    }

    private var components: [String: Double] {
        guard let json = day?.recoveryComponents, let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    private var inputs: [(String, String)] {
        guard let d = day else { return [] }
        switch topic {
        case .recovery:
            return [("Recovery", f(d.recovery, 0, "%")),
                    ("HRV last night", f(d.hrvLn.map(exp), 0, " ms")), ("HRV baseline", f(d.hrvBaseline.map(exp), 0, " ms")),
                    ("HRV z (higher = better)", f(components["hrv"], 2)),
                    ("Resting HR", f(d.rhr, 0, " bpm")), ("RHR baseline", f(d.rhrBaseline, 0, " bpm")),
                    ("RHR z (sign flipped)", f(components["rhr"], 2)),
                    ("Sleep", f(d.sleepMinutes.map { $0 / 60 }, 1, " h")), ("Sleep z (≤ 0 counts)", f(components["sleep"], 2))]
        case .strain:
            return [("Strain score", f(d.strainScore)), ("Today's load", f(d.strain, 0, " AU")),
                    ("Reference (90-day P95)", f(d.strainReference, 0, " AU"))]
        case .sleep:
            return [("Asleep", f(d.sleepMinutes.map { $0 / 60 }, 1, " h")), ("Need", f(d.sleepNeed.map { $0 / 60 }, 1, " h")),
                    ("Sleep score", f(d.sleepScore, 0, "%"))]
        case .hrv:
            return [("Last night", f(d.hrvLn.map(exp), 0, " ms")), ("7-day average", f(d.hrvRolling.map(exp), 0, " ms")),
                    ("Normal range", "\(f(d.hrvLower.map(exp), 0)) – \(f(d.hrvUpper.map(exp), 0)) ms")]
        case .rhr:
            return [("Today", f(d.rhr, 0, " bpm")), ("Baseline (60 days)", f(d.rhrBaseline, 1, " bpm")),
                    ("Baseline SD", f(d.rhrBaselineSD, 1, " bpm"))]
        case .load:
            return [("Fitness (42-day)", f(d.fitness, 1, " AU")), ("Fatigue (7-day)", f(d.fatigue, 1, " AU")),
                    ("Form", f(d.form, 1, " AU")), ("Today's load", f(d.strain, 0, " AU"))]
        case .workouts:
            return loads.map { ($0.activity.replacingOccurrences(of: "_", with: " ").capitalized,
                                "\(f($0.load, 0, " AU")) · \($0.source.label)") }
        case .vo2, .journal:
            return []
        }
    }

    private var formula: String {
        switch topic {
        case .recovery:
            "Each input becomes a z-score against your own previous 60 days: HRV (higher is better), resting HR "
                + "(lower is better, so its sign is flipped) and sleep (only a shortfall counts). Recovery = 100 × Φ(mean "
                + "of the z-scores), where Φ is the normal curve — 50% means a perfectly typical day."
        case .strain:
            "Today's load is the Banister TRIMP of your workouts (minutes weighted by how high your heart rate was "
                + "in its reserve). Strain = 100 × ln(1 + load) ÷ ln(1 + your 95th-percentile training day of the last "
                + "90 days), capped at 100 — doubling the load adds a constant number of points."
        case .sleep:
            "Sleep score = time asleep ÷ your sleep need. Need = the larger of 7 hours and your median over the "
                + "previous 60 nights (nights under 3 h are treated as the Watch being off)."
        case .hrv:
            "HRV is Apple's SDNN measured during your sleep, compared on a log scale. The shaded normal range is "
                + "your previous 60 days' mean ± 0.5 SD; the line is your 7-day mean, so one odd night doesn't flip it."
        case .rhr:
            "Apple's daily resting heart rate compared with the mean of your previous 60 days. A rise of 3+ bpm is "
                + "mentioned in the status line."
        case .load:
            "Fitness and fatigue are exponentially weighted averages of daily load with 42- and 7-day time constants. "
                + "Form = yesterday's fitness − fatigue: positive means fresh, negative means you're carrying fatigue."
        case .vo2:
            "Apple's VO2 max estimate from outdoor walks and runs with your Watch (shown as recorded, not recomputed)."
        case .workouts:
            "Each workout adds its Banister TRIMP when Watch heart rate covers at least half of it. Strength sessions "
                + "without usable heart rate use your session RPE × minutes × a factor fitted on your own sessions "
                + "that have both (once 10 exist); otherwise they count as 0."
        case .journal:
            "How many of today's check-in items you've answered. Insights compare next-morning HRV, resting HR and "
                + "sleep on yes vs no days."
        }
    }

    private var source: String {
        switch topic {
        case .recovery: "ALGORITHMS.md §4 [OUR DESIGN — draft] built on §3 (Plews 2012/2013, Buchheit 2014)."
        case .strain: "ALGORITHMS.md §1 Banister 1991 TRIMP; §1b log mapping [OUR DESIGN]."
        case .sleep: "ALGORITHMS.md §4b [OUR DESIGN]; 7 h floor: Watson et al. 2015, Sleep 38(6):843–844."
        case .hrv: "ALGORITHMS.md §3: Plews et al. 2012/2013; Buchheit 2014 (SWC = 0.5 × CV)."
        case .rhr: "ALGORITHMS.md shared inputs (Apple restingHeartRate); baseline window mirrors §3."
        case .load: "ALGORITHMS.md §2: Banister 1975 systems model, normalized EWMA (CTL/ATL)."
        case .vo2: "Apple Health VO2 max (ALGORITHMS.md §8 draft)."
        case .workouts: "ALGORITHMS.md §1, §1b; sRPE: Foster 2001 (§5)."
        case .journal: "ALGORITHMS.md §10."
        }
    }

    private var notes: [String] {
        guard let d = day else { return [] }
        var notes: [String] = []
        switch topic {
        case .recovery:
            notes.append("Draft formula: fixes for disagreeing inputs and a robust baseline are still OPEN.")
            if d.recoveryCalibrating > 0 { notes.append("Calibrating: \(d.recoveryCalibrating) more nights of HRV needed.") }
            if d.hrvLn == nil { notes.append("No HRV during last night's sleep — scored from the other inputs.") }
            if d.rhr == nil { notes.append("No resting HR today.") }
        case .strain:
            if d.strainCalibrating > 0 { notes.append("Calibrating: \(d.strainCalibrating) more training days needed.") }
            if loads.contains(where: { $0.source == .none }) {
                notes.append("A workout had no usable heart rate and no calibrated sRPE factor, so it adds 0.")
            }
        case .sleep:
            if d.sleepCalibrating > 0 { notes.append("Calibrating: \(d.sleepCalibrating) more nights needed.") }
            if d.sleepMinutes == nil { notes.append("No Apple Watch sleep recorded for last night.") }
        case .hrv:
            if d.hrvLower == nil { notes.append("Normal range needs 14 nights of HRV in the last 60 days.") }
        default:
            break
        }
        return notes
    }
}
