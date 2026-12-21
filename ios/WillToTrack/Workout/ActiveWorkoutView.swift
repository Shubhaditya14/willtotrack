import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Full-screen workout: exercise cards with set tables, rest timer, finish → RPE → summary.
struct ActiveWorkoutView: View {
    @Environment(AppModel.self) private var app
    @State private var showPicker = false
    @State private var showFinish = false
    @State private var confirmDiscard = false
    @State private var finished: FinishedWorkout?
    @State private var detailExercise: Exercise?
    /// Sets that hold a PR in this workout (live).
    @State private var prSetIDs: Set<String> = []

    private var workout: WorkoutModel { app.workout }

    var body: some View {
        NavigationStack {
            Group {
                if let finished {
                    WorkoutSummaryView(finished: finished) { workout.isPresented = false }
                } else if let active = workout.active {
                    content(active)
                } else {
                    ProgressView()
                }
            }
        }
        .onChange(of: workout.active == nil) { _, isGone in
            if isGone && finished == nil { workout.isPresented = false }   // discarded elsewhere
        }
    }

    private func content(_ active: ActiveWorkout) -> some View {
        List {
            Section {
                WorkoutStatsHeader(workout: active)
            }
            ForEach(Array(active.entries.enumerated()), id: \.element.id) { index, entry in
                ExerciseSection(entry: entry, isFirst: index == 0,
                                isLast: index == active.entries.count - 1,
                                defaultRest: workout.defaultRest, workout: workout, prSetIDs: prSetIDs,
                                showDetail: { detailExercise = entry.exercise })
            }
            Section {
                Button {
                    showPicker = true
                } label: {
                    Label("Add exercises", systemImage: "plus.circle.fill")
                        .font(.headline)
                }
                Button("Discard workout", role: .destructive) { confirmDiscard = true }
            }
            if let error = workout.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .task(id: active.session.id) {
            do {
                for try await records in app.database.observeRecords(sessionID: active.session.id) {
                    prSetIDs = Set(records.compactMap(\.setID))
                }
            } catch {}
        }
        .sensoryFeedback(.success, trigger: prSetIDs) { old, new in !new.isSubset(of: old) }   // a new PR
        .safeAreaInset(edge: .bottom) {
            if let end = active.session.restEndsAt, end > .now {
                RestTimerBar(endsAt: end, total: workout.restTotal, workout: workout)
            }
        }
        .navigationTitle(active.session.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(active.session) }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView { ids in await workout.addExercises(ids) }
        }
        .sheet(isPresented: $showFinish) { finishSheet(active) }
        .sheet(item: $detailExercise) { exercise in
            NavigationStack {
                ExerciseDetailView(exercise: exercise)
                    .toolbar { Button("Done") { detailExercise = nil } }
            }
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) { Task { await workout.discard() } }
        } message: {
            Text("All exercises and sets in this workout will be deleted.")
        }
    }
}

extension ActiveWorkoutView {
    @ToolbarContentBuilder
    fileprivate func toolbar(_ session: WorkoutSession) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Minimise", systemImage: "chevron.down") { workout.isPresented = false }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(session.name ?? "Workout").font(.headline)
                Text(session.startedAt, style: .timer)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Finish") { showFinish = true }
                .buttonStyle(.borderedProminent)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                to: nil, from: nil, for: nil)
            }
        }
    }

    fileprivate func finishSheet(_ active: ActiveWorkout) -> some View {
        let hasCompleted = active.entries.contains { $0.sets.contains(where: \.isCompleted) }
        return FinishWorkoutSheet(hasCompletedSets: hasCompleted) { rpe, remind in
            finished = await workout.finish(sessionRPE: rpe, remindToRate: remind)
        } onDiscard: {
            await workout.discard()
        }
    }
}

private struct WorkoutStatsHeader: View {
    let workout: ActiveWorkout

    var body: some View {
        let sets = workout.entries.flatMap(\.sets)
        let summary = WorkoutSummary(start: workout.session.startedAt, end: .now, sets: sets)
        HStack {
            stat("Duration") {
                Text(workout.session.startedAt, style: .timer).monospacedDigit()
            }
            Divider()
            stat("Volume") { Text(WorkoutFormat.volume(summary.volumeKg)) }
            Divider()
            stat("Sets") { Text("\(summary.completedSets)") }
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(spacing: 3) {
            Eyebrow(title)
            value()
                .font(.metric(20))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }
}

/// One exercise: header with options menu, set table, "Add set".
private struct ExerciseSection: View {
    let entry: ActiveWorkout.Entry
    let isFirst: Bool
    let isLast: Bool
    let defaultRest: Int
    let workout: WorkoutModel
    let prSetIDs: Set<String>
    let showDetail: () -> Void

    var body: some View {
        let numbers = WorkoutFormat.setNumbers(entry.sets)
        Section {
            SetTableHeader(tracking: entry.item.tracking)
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                SetRow(set: set, number: numbers[index],
                       previous: index < entry.previous.count ? entry.previous[index] : nil,
                       tracking: entry.item.tracking,
                       targetHint: set.setType == .warmup ? nil : RoutineTarget.placeholder(
                           repMin: entry.item.targetRepMin, repMax: entry.item.targetRepMax,
                           holdSeconds: entry.item.targetHoldSeconds, tracking: entry.item.tracking),
                       workout: workout, isPR: prSetIDs.contains(set.id))
                    .listRowBackground(set.isCompleted ? Color.green.opacity(0.14) : nil)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await workout.delete(set) }
                        }
                    }
            }
            Button {
                Task { await workout.addSet(to: entry.item) }
            } label: {
                Label("Add set", systemImage: "plus")
            }
        } header: {
            header
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            ExerciseThumbnail(file: entry.exercise.thumbnail)
            Button(action: showDetail) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(entry.exercise.name)
                            .font(.headline)
                            .foregroundStyle(Color.primary)   // headers dim .primary; this stays full strength
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            optionsMenu
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let target = RoutineTarget.placeholder(
            repMin: entry.item.targetRepMin, repMax: entry.item.targetRepMax,
            holdSeconds: entry.item.targetHoldSeconds, tracking: entry.item.tracking) {
            parts.append(entry.item.tracking == .duration ? "Target \(target) s" : "Target \(target) reps")
        }
        parts.append("Rest \(WorkoutFormat.rest(entry.item.restSeconds ?? defaultRest))"
                     + (entry.item.restSeconds == nil ? " (default)" : ""))
        if let notes = entry.item.notes, !notes.isEmpty { parts.append(notes) }
        return parts.joined(separator: " · ")
    }

    private var optionsMenu: some View {
        Menu {
            Picker("Track", selection: binding(\.tracking)) {
                ForEach(ExerciseTracking.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Rest timer", selection: binding(\.restSeconds)) {
                Text("Default (\(WorkoutFormat.rest(defaultRest)))").tag(Int?.none)
                ForEach(RestTime.choices, id: \.self) { Text(WorkoutFormat.rest($0)).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            Section {
                if !isFirst {
                    Button("Move up", systemImage: "arrow.up") {
                        Task { await workout.moveExercise(entry.item, by: -1) }
                    }
                }
                if !isLast {
                    Button("Move down", systemImage: "arrow.down") {
                        Task { await workout.moveExercise(entry.item, by: 1) }
                    }
                }
            }
            Button("Remove exercise", systemImage: "trash", role: .destructive) {
                Task { await workout.removeExercise(entry.item) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<SessionExercise, Value>) -> Binding<Value> {
        Binding(
            get: { entry.item[keyPath: keyPath] },
            set: { value in
                var item = entry.item
                item[keyPath: keyPath] = value
                Task { await workout.update(item) }
            })
    }
}

struct RestTimerBar: View {
    let endsAt: Date
    let total: TimeInterval?
    let workout: WorkoutModel

    var body: some View {
        let now = Date()
        let end = max(endsAt, now.addingTimeInterval(1))
        let length = max(total ?? end.timeIntervalSince(now), end.timeIntervalSince(now), 1)
        VStack(spacing: 10) {
            HStack {
                Label("Rest", systemImage: "timer").font(.subheadline.weight(.semibold))
                Spacer()
                Text(timerInterval: now...end, countsDown: true)
                    .font(.title2.weight(.semibold).monospacedDigit())
            }
            ProgressView(timerInterval: end.addingTimeInterval(-length)...end, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            HStack {
                Button("−15 s") { Task { await workout.adjustRest(by: -15) } }
                Spacer()
                Button("Skip") { Task { await workout.endRest() } }
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button("+15 s") { Task { await workout.adjustRest(by: 15) } }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.regularMaterial)
    }
}

/// Finish: session RPE on Foster's CR-10 scale (now, or a reminder in 30 min), or discard.
struct FinishWorkoutSheet: View {
    let hasCompletedSets: Bool
    let onFinish: (Double?, Bool) async -> Void
    let onDiscard: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rpe: Int?

    var body: some View {
        NavigationStack {
            Form {
                if hasCompletedSets {
                    Section {
                        ForEach(0...10, id: \.self) { value in
                            Button {
                                rpe = value
                            } label: {
                                HStack {
                                    Text("\(value)").font(.headline.monospacedDigit()).frame(width: 28)
                                    Text(WorkoutFormat.cr10Label(value))
                                    Spacer()
                                    if rpe == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    } header: {
                        Text("Session RPE (CR-10) — how hard was the whole workout?")
                    } footer: {
                        Text("Foster's method rates the session about 30 minutes after finishing. Rate now, "
                             + "or save and get a reminder. This is a different scale from the per-set RPE.")
                    }
                    Section {
                        Button("Save workout") {
                            Task {
                                await onFinish(rpe.map(Double.init), false)
                                dismiss()
                            }
                        }
                        .font(.headline)
                        Button("Save, remind me to rate in 30 min") {
                            Task {
                                await onFinish(nil, true)
                                dismiss()
                            }
                        }
                    }
                } else {
                    Section {
                        Text("No sets are ticked yet, so there is nothing to save.")
                        Button("Discard workout", role: .destructive) {
                            Task {
                                await onDiscard()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Finish workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Keep going") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}

/// Shown after saving: duration, volume, sets, and each exercise's best set.
struct WorkoutSummaryView: View {
    let finished: FinishedWorkout
    let onDone: () -> Void
    @Environment(AppModel.self) private var app
    @State private var detail: ActiveWorkout?
    @State private var routineName: String?
    @State private var showSaveAs = false
    @State private var newRoutineName = ""
    @State private var routineMessage: String?
    @State private var records: [RecordLine] = []

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.green)
                    Text("Workout saved").font(.title2.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                LabeledContent("Duration", value: WorkoutFormat.duration(finished.summary.duration))
                LabeledContent("Volume", value: WorkoutFormat.volume(finished.summary.volumeKg))
                LabeledContent("Sets", value: "\(finished.summary.completedSets)")
                LabeledContent("Exercises", value: "\(finished.summary.exerciseCount)")
            }
            if !records.isEmpty {
                RecordsSection(title: "🏆 \(records.count) personal record\(records.count == 1 ? "" : "s")", records: records)
            }
            if let detail {
                WorkoutMuscleSection(workout: detail)
                Section("Exercises") {
                    ForEach(detail.entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.exercise.name).font(.headline)
                            Text(bestSetLine(entry)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    if let routineName, detail.session.routineID != nil {
                        Button("Update “\(routineName)” with these changes",
                               systemImage: "arrow.triangle.2.circlepath") {
                            Task {
                                try? await app.database.updateRoutineFromWorkout(sessionID: finished.sessionID)
                                routineMessage = "“\(routineName)” now matches this workout."
                            }
                        }
                    }
                    Button("Save as new routine", systemImage: "square.and.arrow.down") {
                        newRoutineName = detail.session.name ?? ""
                        showSaveAs = true
                    }
                } footer: {
                    if let routineMessage {
                        Text(routineMessage)
                    } else {
                        Text("Routines keep the exercises, their order and how many sets you did.")
                    }
                }
            }
        }
        .alert("Save as routine", isPresented: $showSaveAs) {
            TextField("Routine name", text: $newRoutineName)
            Button("Save") {
                Task {
                    do {
                        let routine = try await app.database.saveWorkoutAsRoutine(
                            sessionID: finished.sessionID, name: newRoutineName)
                        routineMessage = "Saved “\(routine.name)” to My Routines."
                        await load()
                    } catch {
                        routineMessage = String(describing: error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .navigationTitle("Summary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
        }
        .task { await load() }
    }

    private func load() async {
        detail = try? await app.database.workout(sessionID: finished.sessionID)
        records = (try? await app.database.records(sessionID: finished.sessionID)) ?? []
        if let id = detail?.session.routineID {
            routineName = try? await app.database.routine(id: id)?.routine.name
        }
    }

    private func bestSetLine(_ entry: ActiveWorkout.Entry) -> String {
        let done = entry.sets.filter(\.isCompleted)
        let best = done.filter { $0.setType != .warmup }
            .max { ($0.weightKg ?? 0, $0.reps ?? 0, $0.durationSeconds ?? 0)
                < ($1.weightKg ?? 0, $1.reps ?? 0, $1.durationSeconds ?? 0) } ?? done.first
        let text = best.map {
            WorkoutFormat.set(weightKg: $0.weightKg, reps: $0.reps, durationSeconds: $0.durationSeconds,
                              tracking: entry.item.tracking)
        } ?? "–"
        return "\(done.count) sets · best \(text)"
    }
}
