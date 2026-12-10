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
                ForEach(workout.entries) { entry in
                    Section(entry.exercise.name) {
                        let numbers = WorkoutFormat.setNumbers(entry.sets)
                        ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                            HStack {
                                Text(numbers[index])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 28)
                                Text(WorkoutFormat.set(weightKg: set.weightKg, reps: set.reps,
                                                       durationSeconds: set.durationSeconds,
                                                       tracking: entry.item.tracking))
                                Spacer()
                                if let rpe = set.rpe {
                                    Text("RPE \(WorkoutFormat.rpe(rpe))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(workout?.session.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        workout = try? await app.database.workout(sessionID: sessionID)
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
