import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

enum RecordFormat {
    static func kg(_ value: Double) -> String { "\(WorkoutFormat.number(value)) kg" }

    /// "82.5 kg", "10 reps @ 60 kg", "1:05".
    static func value(_ kind: PersonalRecordKind, _ v: Double, weightKg: Double?, tracking: ExerciseTracking) -> String {
        switch kind {
        case .heaviestWeight: tracking == .assisted ? "\(kg(v)) assist" : kg(v)
        case .e1rm: kg(v)
        case .repsAtWeight: "\(Int(v.rounded())) reps @ \(kg(weightKg ?? 0))"
        case .setVolume, .sessionVolume: WorkoutFormat.volume(v)
        case .longestHold: WorkoutFormat.duration(v)
        }
    }

    static func title(_ kind: PersonalRecordKind, tracking: ExerciseTracking) -> String {
        kind == .heaviestWeight && tracking == .assisted ? "Least assistance" : kind.title
    }

    /// "80 kg → 82.5 kg"
    static func change(_ r: RecordLine) -> String {
        let old = r.record.kind == .repsAtWeight ? "\(Int(r.record.previousValue.rounded())) reps"
            : value(r.record.kind, r.record.previousValue, weightKg: nil, tracking: r.tracking)
        return "\(old) → \(value(r.record.kind, r.record.value, weightKg: r.record.weightKg, tracking: r.tracking))"
    }
}

/// "🏆 3 personal records": each PR with old → new (summary, session detail).
struct RecordsSection: View {
    let title: String
    let records: [RecordLine]

    var body: some View {
        Section(title) {
            ForEach(records) { r in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(r.exerciseName) · \(RecordFormat.title(r.record.kind, tracking: r.tracking))")
                            .font(.subheadline.weight(.semibold))
                        Text(RecordFormat.change(r)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Strength tab ▸ Trophies: earned milestones and the next ones with progress.
struct TrophiesView: View {
    @Environment(AppModel.self) private var app
    @State private var awards: [Award] = []
    @State private var progress: [String: Double] = [:]
    @State private var bodyweight: Double?

    private var locked: [Milestones.Definition] {
        let earned = Set(awards.map(\.id))
        return Milestones.catalog(includeBodyweight: bodyweight != nil).filter { !earned.contains($0.id) }
    }

    var body: some View {
        List {
            Section("Earned") {
                if awards.isEmpty { Text("Finish your first workout to earn one.").foregroundStyle(.secondary) }
                ForEach(awards) { a in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).font(.headline)
                            Text(a.achievedAt.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: icon(a.kind)).foregroundStyle(.yellow)
                    }
                }
            }
            Section {
                ForEach(nextUp, id: \.id) { d in
                    let current = current(d)
                    VStack(alignment: .leading, spacing: 4) {
                        Label(d.title, systemImage: icon(d.kind.rawValue)).foregroundStyle(.secondary)
                        ProgressView(value: min(current / d.target, 1))
                        Text("\(format(current, d)) of \(format(d.target, d)) · \(d.detail)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Next up")
            } footer: {
                if bodyweight == nil {
                    Text("Add your bodyweight in Settings ▸ Profile to unlock bodyweight trophies (e.g. a 1× bodyweight bench).")
                } else {
                    Text("Bodyweight trophies use your heaviest actual set (≥ 1 rep) and your current bodyweight.")
                }
            }
        }
        .navigationTitle("Trophies")
        .task {
            bodyweight = try? await app.database.bodyweightKg()
            progress = (try? await app.database.trophyProgress()) ?? [:]
            do {
                for try await list in app.database.observeAwards() { awards = list }
            } catch {}
        }
    }

    /// The next locked trophy of each kind (and each lift).
    private var nextUp: [Milestones.Definition] {
        var seen = Set<String>()
        return locked.filter { d in seen.insert(d.lift.map { "bw_\($0.rawValue)" } ?? d.kind.rawValue).inserted }
    }

    private func current(_ d: Milestones.Definition) -> Double {
        switch d.kind {
        case .firstWorkout, .sessions: progress["sessions"] ?? 0
        case .streak: progress["streak"] ?? 0
        case .volume: progress["volume"] ?? 0
        case .bodyweight: progress["bw_\(d.lift?.rawValue ?? "")"] ?? 0
        }
    }

    private func format(_ v: Double, _ d: Milestones.Definition) -> String {
        switch d.kind {
        case .volume: WorkoutFormat.volume(v)
        case .bodyweight: "\(v.formatted(.number.precision(.fractionLength(2))))×"
        case .streak: "\(Int(v)) wk"
        default: "\(Int(v))"
        }
    }

    private func icon(_ kind: String) -> String {
        switch kind {
        case "first_workout": "star.fill"
        case "sessions": "number.circle.fill"
        case "streak": "flame.fill"
        case "volume": "scalemass.fill"
        default: "figure.strengthtraining.traditional"
        }
    }
}
