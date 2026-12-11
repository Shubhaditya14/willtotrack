import SwiftUI
import WillToTrackModels

/// The workout in progress: swipe left for controls, right for the exercise list.
struct WorkoutView: View {
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            ControlsPage().tag(0)
            SetPage().tag(1)
            ExercisesPage(page: $page).tag(2)
        }
        .tabViewStyle(.page)
    }
}

// MARK: - Current set

struct SetPage: View {
    @Environment(WorkoutManager.self) private var manager
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var field = Field.weight
    @State private var crown = 0.0
    @State private var rpeSet: SetLog?

    enum Field { case weight, reps, seconds }

    var body: some View {
        if let s = manager.state, let exercise = s.currentExercise, let set = s.currentSet {
            VStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(exercise.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    HStack {
                        Text("Set \(set.position + 1) of \(exercise.sets.count)\(set.setType.badge.map { " · \($0)" } ?? "")")
                        Spacer()
                        if let hr = manager.heartRate {
                            Label("\(Int(hr.rounded()))", systemImage: "heart.fill").foregroundStyle(.red)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                RestBanner(endsAt: s.restEndsAt)

                if dimmed {
                    Text(valueText(set, exercise.item.tracking)).font(.title3.monospacedDigit())
                } else {
                    HStack(spacing: 6) {
                        if exercise.item.tracking == .duration {
                            pill("\(Int(set.durationSeconds ?? 0)) s", label: "TIME", .seconds)
                        } else {
                            pill(weightText(set.weightKg), label: exercise.item.tracking == .assisted ? "ASSIST KG" : "KG", .weight)
                            pill("\(set.reps ?? 0)", label: "REPS", .reps)
                        }
                    }
                    HStack(spacing: 6) {
                        if set.startedAt == nil {
                            Button("Start") { manager.startSet() }.tint(.blue)
                        }
                        Button("Done") {
                            manager.completeSet()
                            rpeSet = manager.state?.lastCompleted
                        }
                        .tint(.green)
                    }
                }
            }
            .focusable()
            .digitalCrownRotation($crown, from: 0, through: field == .weight ? 500 : 3600,
                                  by: field == .weight ? 2.5 : (field == .seconds ? 5 : 1),
                                  sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            .onChange(of: crown) { _, value in apply(value, to: set) }
            .onChange(of: set.id, initial: true) { _, _ in
                field = exercise.item.tracking == .duration ? .seconds : .weight
                syncCrown(set)
            }
            .sheet(item: $rpeSet) { done in
                RPEPicker(title: "RPE for that set", values: Array(stride(from: 6.0, through: 10.0, by: 0.5))) {
                    manager.setRPE($0, setID: done.id)
                    rpeSet = nil
                }
            }
        } else if manager.state != nil {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                Text("All planned sets done").font(.headline)
                Button("Add a set") { manager.addSet() }
                Text("Swipe right to finish.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func pill(_ value: String, label: String, _ f: Field) -> some View {
        Button {
            field = f
            if let set = manager.state?.currentSet { syncCrown(set) }
        } label: {
            VStack(spacing: 0) {
                Text(value).font(.title3.monospacedDigit().weight(.semibold)).minimumScaleFactor(0.6)
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(field == f ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.2),
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Turn the Digital Crown to change")
    }

    private func syncCrown(_ set: SetLog) {
        crown = switch field {
        case .weight: set.weightKg ?? 0
        case .reps: Double(set.reps ?? 0)
        case .seconds: set.durationSeconds ?? 0
        }
    }

    private func apply(_ value: Double, to set: SetLog) {
        switch field {
        case .weight where (set.weightKg ?? 0) != value: manager.setWeight(value)
        case .reps where Double(set.reps ?? 0) != value.rounded(): manager.setReps(Int(value.rounded()))
        case .seconds where (set.durationSeconds ?? 0) != value: manager.setDuration(value)
        default: break
        }
    }

    private func weightText(_ kg: Double?) -> String {
        guard let kg else { return "0" }
        return kg.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func valueText(_ set: SetLog, _ tracking: ExerciseTracking) -> String {
        tracking == .duration ? "\(Int(set.durationSeconds ?? 0)) s" : "\(weightText(set.weightKg)) kg × \(set.reps ?? 0)"
    }
}

/// "Rest 1:24" counting down; disappears when the rest is over (haptics come from the manager).
struct RestBanner: View {
    @Environment(WorkoutManager.self) private var manager
    let endsAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let endsAt, endsAt > context.date {
                HStack {
                    Label { Text(timerInterval: context.date...endsAt, countsDown: true).monospacedDigit() } icon: {
                        Image(systemName: "timer")
                    }
                    .foregroundStyle(.orange)
                    Spacer()
                    Button("Skip") { manager.skipRest() }.font(.caption2).buttonStyle(.bordered).controlSize(.mini)
                }
                .font(.caption)
            }
        }
    }
}

struct RPEPicker: View {
    let title: String
    let values: [Double]
    let pick: (Double?) -> Void

    var body: some View {
        List {
            Section(title) {
                ForEach(values, id: \.self) { v in
                    Button(v.formatted(.number.precision(.fractionLength(0...1)))) { pick(v) }
                }
                Button("Skip", role: .cancel) { pick(nil) }
            }
        }
    }
}

// MARK: - Exercise list

struct ExercisesPage: View {
    @Environment(WorkoutManager.self) private var manager
    @Binding var page: Int

    var body: some View {
        List {
            if let s = manager.state {
                ForEach(Array(s.exercises.enumerated()), id: \.element.id) { i, e in
                    Button {
                        manager.select(exercise: i)
                        page = 1
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(e.name).lineLimit(2)
                                Text("\(e.sets.filter(\.isCompleted).count) of \(e.sets.count) sets")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if e.sets.allSatisfy(\.isCompleted) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if s.cursor?.exercise == i {
                                Image(systemName: "arrow.right.circle").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Controls

struct ControlsPage: View {
    @Environment(WorkoutManager.self) private var manager
    @State private var finishing = false
    @State private var confirmDiscard = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let s = manager.state {
                    HStack {
                        Text(s.session.startedAt, style: .timer).font(.title3.monospacedDigit())
                        Spacer()
                        if let hr = manager.heartRate {
                            Label("\(Int(hr.rounded()))", systemImage: "heart.fill").foregroundStyle(.red)
                        }
                    }
                    Text("\(s.completedSets) of \(s.totalSets) sets").font(.caption).foregroundStyle(.secondary)
                }
                SyncStatusLabel()
                if let error = manager.healthError {
                    Text(error).font(.caption2).foregroundStyle(.orange)
                }
                Button("Water Lock", systemImage: "drop.fill") { manager.waterLock() }
                Button("Add set", systemImage: "plus") { manager.addSet() }
                Button("Finish", systemImage: "flag.checkered") { finishing = true }.tint(.green)
                Button("Discard", systemImage: "trash", role: .destructive) { confirmDiscard = true }
            }
        }
        .sheet(isPresented: $finishing) {
            RPEPicker(title: "How hard was the session? (0–10)", values: Array(stride(from: 0.0, through: 10.0, by: 1))) { rpe in
                finishing = false
                Task { await manager.finish(sessionRPE: rpe) }
            }
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { manager.discard() }
        }
    }
}

struct SyncStatusLabel: View {
    @Environment(WorkoutManager.self) private var manager

    var body: some View {
        switch manager.syncStatus {
        case .synced:
            Label("Synced to iPhone", systemImage: "checkmark.icloud").font(.caption2).foregroundStyle(.green)
        case .waiting(let queued):
            Label(queued > 0 ? "Waiting for iPhone (\(queued) queued)" : "Sending to iPhone…", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - After finishing

struct WorkoutSummaryView: View {
    @Environment(WorkoutManager.self) private var manager

    var body: some View {
        if let s = manager.state {
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
                    Text(s.session.name ?? "Workout").font(.headline)
                    if let end = s.session.endedAt {
                        Text(Duration.seconds(end.timeIntervalSince(s.session.startedAt)).formatted(.time(pattern: .hourMinuteSecond)))
                            .font(.title3.monospacedDigit())
                    }
                    Text("\(s.completedSets) sets · \(s.exercises.count) exercises").font(.caption)
                    if s.hkWorkoutUUID != nil {
                        Label("Saved to Apple Health", systemImage: "heart.text.square").font(.caption2)
                    }
                    SyncStatusLabel()
                    Button("Done") { manager.clear() }
                }
            }
        }
    }
}
