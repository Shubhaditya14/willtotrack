import SwiftUI
import UserNotifications
import WillToTrackModels
import WillToTrackStorage

/// Strength tab home: start (or resume) a workout, browse exercises, recent workouts.
/// Routines are added in the next step.
struct StrengthView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?
    @State private var recent: [SessionListItem] = []
    @State private var routines: [RoutineSummary] = []
    @State private var showNewRoutine = false
    @State private var routineToDelete: RoutineSummary?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    startButton
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    NavigationLink {
                        ExerciseLibraryView()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Exercises")
                                if let exerciseCount {
                                    Text("\(exerciseCount.formatted()) in the library")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: "list.bullet.rectangle")
                        }
                    }
                }
                Section {
                    ForEach(routines) { summary in
                        NavigationLink {
                            RoutinePreviewView(routineID: summary.id)
                        } label: {
                            RoutineRow(summary: summary)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                routineToDelete = summary
                            }
                            Button("Duplicate", systemImage: "plus.square.on.square") {
                                Task { _ = try? await app.database.duplicateRoutine(id: summary.id) }
                            }
                            .tint(.indigo)
                        }
                    }
                    .onMove { offsets, destination in
                        var ids = routines.map(\.id)
                        ids.move(fromOffsets: offsets, toOffset: destination)
                        Task { try? await app.database.reorderRoutines(ids) }
                    }
                    Button {
                        showNewRoutine = true
                    } label: {
                        Label("New routine", systemImage: "plus.circle.fill")
                    }
                } header: {
                    HStack {
                        Text("My Routines")
                        Spacer()
                        if routines.count > 1 { EditButton().font(.caption) }
                    }
                }
                Section("This week") {
                    WeeklyMuscleCard()
                }
                Section {
                    NavigationLink {
                        TrophiesView()
                    } label: {
                        Label("Trophies", systemImage: "trophy.fill")
                    }
                }
                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("Finished workouts show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(recent) { item in
                        NavigationLink {
                            SessionDetailView(sessionID: item.id)
                        } label: {
                            RecentWorkoutRow(item: item)
                        }
                    }
                }
            }
            .navigationTitle("Strength")
            .sheet(isPresented: $showNewRoutine) {
                NavigationStack { RoutineEditorView() }
            }
            .confirmationDialog("Delete “\(routineToDelete?.routine.name ?? "")”?",
                                isPresented: Binding(get: { routineToDelete != nil },
                                                     set: { if !$0 { routineToDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete routine", role: .destructive) {
                    if let id = routineToDelete?.id {
                        Task { try? await app.database.deleteRoutine(id: id) }
                    }
                }
            } message: {
                Text("Workouts you already did from it are kept.")
            }
            .task(id: app.activations) {
                do {
                    for try await items in app.database.observeRoutines() { routines = items }
                } catch {}
            }
            .task(id: app.seedStatus) {
                exerciseCount = try? await app.database.exerciseCount()
            }
            .task(id: app.activations) {
                do {
                    for try await items in app.database.observeRecentSessions() { recent = items }
                } catch {}
            }
        }
    }

    @ViewBuilder
    private var startButton: some View {
        if let active = app.workout.active {
            Button {
                app.workout.isPresented = true
            } label: {
                VStack(spacing: 2) {
                    Text("Resume workout").font(.headline)
                    Text(active.session.startedAt, style: .timer).font(.caption).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else {
            Button {
                Task { await app.workout.startEmptyWorkout() }
            } label: {
                Label("Start empty workout", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}

private struct RoutineRow: View {
    let summary: RoutineSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.routine.name).font(.headline)
            Text("\(summary.exerciseNames.count) exercises · \(summary.totalSets) sets")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !summary.exerciseNames.isEmpty {
                Text(summary.exerciseNames.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}

private struct RecentWorkoutRow: View {
    let item: SessionListItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.session.name ?? "Workout").font(.headline)
            Text(item.session.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(WorkoutFormat.duration(item.summary.duration)) · "
                 + "\(WorkoutFormat.volume(item.summary.volumeKg)) · \(item.summary.completedSets) sets")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// A finished workout: totals, session RPE (rate it here if I chose "remind me"), all sets.
struct SessionDetailView: View {
    let sessionID: String
    @Environment(AppModel.self) private var app
    @State private var workout: ActiveWorkout?
    @State private var cardio = CardioCostModel()
    @State private var records: [RecordLine] = []
    @State private var editing = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let workout {
                let sets = workout.entries.flatMap(\.sets)
                let summary = WorkoutSummary(start: workout.session.startedAt,
                                             end: workout.session.endedAt ?? workout.session.startedAt,
                                             sets: sets)
                Section {
                    LabeledContent("Started", value: workout.session.startedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Duration", value: WorkoutFormat.duration(summary.duration))
                    LabeledContent("Volume", value: WorkoutFormat.volume(summary.volumeKg))
                    LabeledContent("Sets", value: "\(summary.completedSets)")
                    Picker("Session RPE (CR-10)", selection: rpeBinding(workout.session)) {
                        Text("Not rated").tag(Int?.none)
                        ForEach(0...10, id: \.self) { value in
                            Text("\(value) · \(WorkoutFormat.cr10Label(value))").tag(Optional(value))
                        }
                    }
                }
                if !records.isEmpty {
                    RecordsSection(title: "Personal records", records: records)
                }
                CardioCostSection(workout: workout, model: cardio) {
                    Task { await cardio.load(app: app, workout: workout, recompute: true) }
                }
                WorkoutMuscleSection(workout: workout)
                ForEach(workout.entries) { entry in
                    Section(entry.exercise.name) {
                        let numbers = WorkoutFormat.setNumbers(entry.sets)
                        ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                            HStack(alignment: .firstTextBaseline) {
                                Text(numbers[index])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 28)
                                    .overlay(alignment: .topTrailing) {
                                        if prSetIDs.contains(set.id) {
                                            Image(systemName: "trophy.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                                                .offset(x: 2, y: -4)
                                        }
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(WorkoutFormat.set(weightKg: set.weightKg, reps: set.reps,
                                                           durationSeconds: set.durationSeconds,
                                                           tracking: entry.item.tracking))
                                    if let line = cardio.line(for: set) {
                                        Text(line).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Delete workout", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text(workout.session.source == .watch ? "Logged on Apple Watch." : "")
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(workout?.session.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if workout?.session.endedAt != nil { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) {
            SessionEditView(sessionID: sessionID) {
                // Sets changed: reload, and recompute set cost (keyed by set) from Watch HR.
                Task {
                    await load()
                    if let workout { await cardio.load(app: app, workout: workout, recompute: true) }
                }
            }
        }
        .confirmationDialog("Delete this workout? Its sets, PRs and set cost go too.", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) {
                Task {
                    try? await app.database.deleteSession(id: sessionID)
                    dismiss()
                }
            }
        }
        .task { await load() }
    }

    private var prSetIDs: Set<String> { Set(records.compactMap(\.record.setID)) }

    private func load() async {
        workout = try? await app.database.workout(sessionID: sessionID)
        records = (try? await app.database.records(sessionID: sessionID)) ?? []
        if let workout { await cardio.load(app: app, workout: workout) }
    }

    private func rpeBinding(_ session: WorkoutSession) -> Binding<Int?> {
        Binding(
            get: { session.sessionRPE.map { Int($0) } },
            set: { value in
                Task {
                    try? await app.database.setSessionRPE(sessionID: session.id, rpe: value.map(Double.init))
                    UNUserNotificationCenter.current()
                        .removePendingNotificationRequests(withIdentifiers: ["session-rpe-\(session.id)"])
                    await load()
                }
            })
    }
}

#Preview {
    let app = AppModel.preview()
    StrengthView()
        .environment(app)
        .task { await app.seedIfNeeded() }
}
