import Charts
import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Cardio tab ▸ "Recent cardio": Apple Health cardio workouts of the last 30 days, analysed in
/// the background when the tab opens.
struct RecentCardioSection: View {
    @Environment(AppModel.self) private var app
    @State private var workouts: [HealthWorkoutSummary] = []
    @State private var analysed: [String: CardioSession] = [:]
    @State private var loaded = false

    var body: some View {
        Section {
            if loaded && workouts.isEmpty {
                Text("No cardio workouts in Apple Health in the last 30 days.").foregroundStyle(.secondary)
            }
            ForEach(workouts, id: \.uuid) { w in
                NavigationLink {
                    CardioAnalysisView(uuid: w.uuid)
                } label: {
                    CardioWorkoutRow(workout: w, session: analysed[w.uuid])
                }
            }
        } header: {
            Text("Recent cardio")
        } footer: {
            Text("From Apple Health (any app). Each counts toward daily strain once — the analysis here never adds load.")
        }
        .task(id: app.activations) {
            let range = DateInterval(start: Date().addingTimeInterval(-30 * 86_400), end: Date())
            workouts = ((try? await app.health.workouts(overlapping: range)) ?? []).filter { !$0.isStrength }.reversed()
            loaded = true
            await CardioAnalysisJob(database: app.database, health: app.health).analyzeMissing(workouts)
        }
        .task(id: app.activations) {
            do {
                for try await sessions in app.database.observeCardioSessions() {
                    analysed = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                }
            } catch {}
        }
    }
}

struct CardioWorkoutRow: View {
    let workout: HealthWorkoutSummary
    let session: CardioSession?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session?.planName ?? workout.activity.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.headline)
                Spacer()
                Text(workout.start.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let s = session {
                Text([CardioFormat.duration(s.durationS), s.distanceM.map(CardioFormat.distance),
                      s.avgHR.map { "avg \(Int($0.rounded())) bpm" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                ZoneStrip(seconds: s.zoneSeconds).frame(height: 6)
            } else {
                Text("Analysing…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Proportional bar of time below zone 1 and in zones 1–5.
struct ZoneStrip: View {
    let seconds: [Double]

    var body: some View {
        let total = max(seconds.reduce(0, +), 1)
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(Array(seconds.enumerated()), id: \.offset) { z, s in
                    if s > 0 {
                        Rectangle().fill(ZonesSummary.color(z).opacity(z == 0 ? 0.4 : 1))
                            .frame(width: max(geo.size.width * s / total - 1, 1))
                    }
                }
            }
        }
        .clipShape(Capsule())
    }
}

/// One workout: time in zones, TRIMP, HRR60, intervals vs targets, splits, data quality.
struct CardioAnalysisView: View {
    @Environment(AppModel.self) private var app
    let uuid: String
    @State private var analysis: CardioAnalysis?
    @State private var load: WorkoutLoad?
    @State private var working = false
    @State private var failed = false

    var body: some View {
        Group {
            if let analysis {
                content(analysis)
            } else if failed {
                ContentUnavailableView("Workout not found", systemImage: "questionmark.circle",
                                       description: Text("It may have been deleted from Apple Health."))
            } else {
                ProgressView("Analysing…")
            }
        }
        .navigationTitle(analysis?.session.planName ?? "Cardio workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Re-analyse", systemImage: "arrow.clockwise") { Task { await run(force: true) } }
                .disabled(working)
        }
        .task { await run(force: false) }
    }

    private func run(force: Bool) async {
        working = true
        defer { working = false }
        if !force, let stored = try? await app.database.cardioAnalysis(id: uuid) {
            analysis = stored
        } else if let fresh = try? await CardioAnalysisJob(database: app.database, health: app.health).analyze(uuid: uuid) {
            analysis = fresh
        } else if analysis == nil {
            failed = true
        }
        load = try? await app.database.workoutLoad(id: uuid)
    }

    private func content(_ a: CardioAnalysis) -> some View {
        let s = a.session
        return List {
            Section {
                LabeledContent("When", value: s.start.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Activity", value: s.activity.replacingOccurrences(of: "_", with: " ").capitalized)
                LabeledContent("Moving time", value: CardioFormat.duration(s.durationS))
                if let d = s.distanceM, d > 0 {
                    LabeledContent("Distance", value: CardioFormat.distance(d))
                    LabeledContent("Average pace", value: CardioFormat.pace(s.durationS / (d / 1000)))
                }
                LabeledContent("Average HR", value: s.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "—")
                LabeledContent("Max HR", value: s.maxHR.map { "\(Int($0.rounded())) bpm" } ?? "—")
            }
            Section {
                ZoneChart(session: s)
            } header: {
                Text("Time in zones")
            } footer: {
                if let edges = s.zoneLowerBPM {
                    Text("\(s.zoneSource == "custom" ? "Custom" : "Karvonen") zones, lower edges "
                         + edges.map { "\(Int($0.rounded()))" }.joined(separator: " / ") + " bpm.")
                } else {
                    Text("Zones need HRmax and resting HR.")
                }
            }
            Section {
                LabeledContent("Banister TRIMP", value: s.banisterTrimp.map { "\(Int($0.rounded())) AU" } ?? "—")
                LabeledContent("Edwards TRIMP", value: s.edwardsTrimp.map { "\(Int($0.rounded())) AU" } ?? "—")
                LabeledContent("HR coverage", value: s.hrCoverage.map { "\(Int(($0 * 100).rounded())) %" } ?? "—")
                if let load {
                    LabeledContent("Added to daily strain", value: "+\(Int(load.load.rounded())) AU")
                    Text(load.source.label).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Daily strain picks this workout up the next time Today refreshes.").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Load")
            } footer: {
                Text("Banister weights minutes by %HRR exponentially; Edwards counts minutes in 50–100 % HRmax bands × 1–5 "
                     + "(ALGORITHMS.md §1). Strain uses Banister, once per workout.")
            }
            Section("Heart rate recovery") {
                LabeledContent("HRR60", value: s.hrr60.map { "\(Int($0.rounded())) bpm" } ?? "Not available")
                Text(s.hrr60Source == "apple" ? "Apple Watch Cardio Recovery after the workout."
                     : s.hrr60Source == "samples" ? "From heart-rate samples: peak near the end minus HR 60 s later."
                     : "No Cardio Recovery reading and too few HR samples after the workout.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !a.steps.isEmpty {
                Section {
                    ForEach(a.steps, id: \.position) { StepResultRow(step: $0) }
                } header: {
                    Text("Intervals · \(a.steps.filter { $0.hit == true }.count) of \(a.steps.filter { $0.target != nil }.count) targets hit")
                } footer: {
                    Text("Step times are rebuilt from the plan (time goals skip pauses; distance goals use the workout's "
                         + "distance). A HR target counts as hit when ≥ 50 % of the step's HR time — after the first "
                         + "min(90 s, ⅓ of the step) — is inside it. If you skipped a step on the Watch, later steps shift.")
                }
            }
            if !a.splits.isEmpty {
                Section("Splits") {
                    ForEach(a.splits, id: \.position) { split in
                        LabeledContent {
                            Text("\(CardioFormat.duration(split.seconds)) · \(CardioFormat.pace(split.paceSPerKm))").monospacedDigit()
                        } label: {
                            Text(split.distanceM >= 999 ? "km \(split.position)" : "Last \(CardioFormat.distance(split.distanceM))")
                        }
                    }
                }
            }
            if s.alignment == "none" {
                Section {
                    Text("Not started from a WillToTrack plan, so there's no interval breakdown.").font(.footnote)
                }
            }
            if let c = s.hrCoverage, c < 0.5 {
                Section("Data quality") {
                    Text("Heart rate covers only \(Int((c * 100).rounded())) % of this workout — zone times and TRIMP are underestimates.")
                        .font(.footnote)
                }
            }
        }
    }
}

struct ZoneChart: View {
    let session: CardioSession

    var body: some View {
        let seconds = session.zoneSeconds
        let total = max(seconds.reduce(0, +), 1)
        Chart(Array(seconds.enumerated()), id: \.offset) { z, s in
            BarMark(x: .value("Minutes", s / 60), y: .value("Zone", z == 0 ? "Below" : "Zone \(z)"))
                .foregroundStyle(ZonesSummary.color(z).opacity(z == 0 ? 0.4 : 1))
                .annotation(position: .trailing) {
                    Text("\(CardioFormat.duration(s)) · \(Int((s / total * 100).rounded())) %")
                        .font(.caption2).foregroundStyle(.secondary)
                }
        }
        .chartXAxisLabel("min")
        .frame(height: 190)
    }
}

struct StepResultRow: View {
    let step: CardioStepResult

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: step.hit == true ? "checkmark.circle.fill" : step.hit == false ? "xmark.circle.fill" : "circle.dashed")
                .foregroundStyle(step.hit == true ? .green : step.hit == false ? .red : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(step.kind == "work" ? .semibold : .regular))
                Text(planned).font(.caption).foregroundStyle(.secondary)
                if step.startS == nil {
                    Text("Not aligned (after an open step, or the workout ended)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(actual).font(.caption).monospacedDigit()
                }
            }
        }
    }

    private var title: String {
        let kind = CardioPlan.StepKind(rawValue: step.kind)?.title ?? step.kind
        return step.iteration.map { "\(kind) · round \($0)" } ?? kind
    }

    private var planned: String {
        var parts = [goalText]
        if let target = step.target {
            if target.hasPrefix("hr ") { parts.append(String(target.dropFirst(3))) }
            if target.hasPrefix("pace "), let range = target.dropFirst(5).split(separator: " ").first {
                let v = range.split(separator: "–").compactMap { Double($0) }
                if v.count == 2 { parts.append("pace \(CardioFormat.duration(v[0]))–\(CardioFormat.duration(v[1])) /km") }
            }
        }
        return "Planned: " + parts.joined(separator: " · ")
    }

    private var goalText: String {
        let words = step.goal.split(separator: " ")
        guard words.count >= 2, let v = Double(words[1]) else { return "open" }
        return words[0] == "time" ? CardioFormat.duration(v) : CardioFormat.distance(v)
    }

    private var actual: String {
        var parts: [String] = []
        if let a = step.startS, let b = step.endS { parts.append(CardioFormat.duration(b - a)) }
        if let hr = step.meanHR { parts.append("avg \(Int(hr.rounded())) bpm") }
        if let f = step.inFraction {
            var text = "\(Int((f * 100).rounded())) % in target"
            if let below = step.belowFraction, below > 0.25 { text += ", \(Int((below * 100).rounded())) % below" }
            if let above = step.aboveFraction, above > 0.25 { text += ", \(Int((above * 100).rounded())) % above" }
            parts.append(text)
        }
        if let pace = step.paceSPerKm { parts.append(CardioFormat.pace(pace)) }
        return parts.joined(separator: " · ")
    }
}
