import SwiftUI
import UserNotifications
import WillToTrackModels
import WillToTrackStorage

/// Strength tab: resume or start the next routine, exercises and trophies, my routines, this
/// week's muscles, recent workouts (with PR counts).
struct StrengthView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?
    @State private var recent: [SessionListItem] = []
    @State private var routines: [RoutineSummary] = []
    @State private var prCounts: [String: Int] = [:]
    @State private var trophyCount = 0
    @State private var next: WidgetSnapshot.RoutineHint?
    @State private var showNewRoutine = false
    @State private var routineToDelete: RoutineSummary?

    var body: some View {
        NavigationStack {
            List {
                Section { hero }
                Section {
                    NavigationLink {
                        ExerciseLibraryView()
                    } label: {
                        IconLabel(title: "Exercises", systemName: "dumbbell.fill", tint: Theme.Palette.strength,
                                  subtitle: exerciseCount.map { "\($0.formatted()) in the library" })
                    }
                    NavigationLink {
                        TrophiesView()
                    } label: {
                        IconLabel(title: "Trophies", systemName: "trophy.fill", tint: .yellow,
                                  subtitle: trophyCount == 0 ? "Earn your first by finishing a workout" : "\(trophyCount) earned")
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
                        Label("New routine", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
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
                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("Finished workouts show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(recent) { item in
                        NavigationLink {
                            SessionDetailView(sessionID: item.id)
                        } label: {
                            RecentWorkoutRow(item: item, prs: prCounts[item.id] ?? 0)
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
                    for try await items in app.database.observeRoutines() {
                        routines = items
                        next = try? await app.database.widgetSnapshot().routine
                    }
                } catch {}
            }
            .task(id: app.seedStatus) {
                exerciseCount = try? await app.database.exerciseCount()
            }
            .task(id: app.activations) {
                do {
                    for try await items in app.database.observeRecentSessions() {
                        recent = items
                        next = try? await app.database.widgetSnapshot().routine
                    }
                } catch {}
            }
            .task(id: app.activations) {
                do {
                    for try await counts in app.database.observeRecordCounts() { prCounts = counts }
                } catch {}
            }
            .task(id: app.activations) {
                do {
                    for try await awards in app.database.observeAwards() { trophyCount = awards.count }
                } catch {}
            }
        }
    }

    /// Resume the workout in progress, or start the next routine in the rotation.
    @ViewBuilder
    private var hero: some View {
        if let active = app.workout.active {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Eyebrow("Workout in progress", color: Theme.Palette.strength)
                HStack(alignment: .firstTextBaseline) {
                    Text(active.session.name ?? "Workout").font(.title2.bold())
                    Spacer()
                    Text(active.session.startedAt, style: .timer)
                        .font(.metric(20))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button {
                    app.workout.isPresented = true
                } label: {
                    Label("Resume", systemImage: "play.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(Theme.Palette.strength)
            }
            .padding(.vertical, Theme.Space.xs)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let next, let summary = routines.first(where: { $0.id == next.id }) {
                    VStack(alignment: .leading, spacing: 3) {
                        Eyebrow(next.doneToday ? "Done today" : "Up next", color: Theme.Palette.strength)
                        Text(summary.routine.name).font(.title2.bold())
                        Text(heroDetail(summary, next)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: Theme.Space.s) {
                        Button {
                            Task { await app.workout.startRoutine(summary.id) }
                        } label: {
                            Label("Start", systemImage: "play.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.Palette.strength)
                        Button {
                            Task { await app.workout.startEmptyWorkout() }
                        } label: {
                            Text("Empty workout").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                    .controlSize(.large)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Eyebrow("Ready when you are", color: Theme.Palette.strength)
                        Text("Start a workout").font(.title2.bold())
                        Text("Add exercises as you go, or make a routine below.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await app.workout.startEmptyWorkout() }
                    } label: {
                        Label("Start empty workout", systemImage: "play.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .tint(Theme.Palette.strength)
                }
            }
            .padding(.vertical, Theme.Space.xs)
        }
    }

    private func heroDetail(_ summary: RoutineSummary, _ hint: WidgetSnapshot.RoutineHint) -> String {
        var parts = ["\(summary.exerciseNames.count) exercises", "\(summary.totalSets) sets"]
        if let minute = hint.usualStartMinute, !hint.doneToday,
           let time = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) {
            parts.append("usually \(time.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }
}

private struct RoutineRow: View {
    let summary: RoutineSummary

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Text(String(summary.routine.name.prefix(1)).uppercased())
                .font(.metric(17))
                .foregroundStyle(Theme.Palette.strength)
                .frame(width: 36, height: 36)
                .background(Theme.Palette.strength.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.routine.name).font(.headline)
                Text(summary.exerciseNames.isEmpty ? "No exercises yet"
                     : "\(summary.exerciseNames.count) exercises · \(summary.totalSets) sets · \(summary.exerciseNames.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct RecentWorkoutRow: View {
    let item: SessionListItem
    let prs: Int

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(spacing: 0) {
                Text(item.session.startedAt.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.Palette.strength)
                Text(item.session.startedAt.formatted(.dateTime.day()))
                    .font(.metric(20))
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.session.name ?? "Workout").font(.headline)
                    if item.session.source == .watch {
                        Image(systemName: "applewatch").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Logged on Apple Watch")
                    }
                }
                Text("\(WorkoutFormat.duration(item.summary.duration)) · \(WorkoutFormat.volume(item.summary.volumeKg)) · \(item.summary.completedSets) sets")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            if prs > 0 {
                Label("\(prs)", systemImage: "trophy.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.yellow.opacity(0.15), in: Capsule())
                    .accessibilityLabel("\(prs) personal records")
            }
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
