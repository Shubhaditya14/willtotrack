import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Edit a past workout: every change saves at once and recomputes that exercise's PRs (and
/// trophies) in the same database write. Set cost is recomputed when the sheet closes.
struct SessionEditView: View {
    let sessionID: String
    let onDone: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var workout: ActiveWorkout?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Changes save as you type. PRs and trophies update straight away; set cost when you tap Done.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let workout {
                    ForEach(workout.entries) { entry in
                        Section {
                            let sets = entry.sets.filter(\.isCompleted)
                            let numbers = WorkoutFormat.setNumbers(sets)
                            ForEach(Array(sets.enumerated()), id: \.element.id) { i, set in
                                EditSetRow(set: set, number: numbers[i], tracking: entry.item.tracking) { updated in
                                    await run { try await app.database.updateSet(updated) }
                                }
                            }
                            .onDelete { offsets in
                                let ids = offsets.map { sets[$0].id }
                                Task { await run { for id in ids { try await app.database.deleteSet(id: id) } } }
                            }
                            Button("Add set", systemImage: "plus") {
                                Task { await run { try await app.database.addCompletedSet(to: entry.item.id) } }
                            }
                        } header: {
                            HStack {
                                Text(entry.exercise.name)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    Task { await run { try await app.database.removeExercise(sessionExerciseID: entry.item.id) } }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Edit workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone()
                        dismiss()
                    }
                }
            }
            .task { await reload() }
        }
    }

    private func run(_ change: () async throws -> Void) async {
        do {
            try await change()
            error = nil
        } catch {
            self.error = String(describing: error)
        }
        await reload()
    }

    private func reload() async {
        workout = try? await app.database.workout(sessionID: sessionID)
    }
}

/// One past set: type · kg · reps (or seconds) · RPE.
private struct EditSetRow: View {
    let set: SetLog
    let number: String
    let tracking: ExerciseTracking
    let save: (SetLog) async -> Void

    @State private var weight = ""
    @State private var reps = ""
    @State private var seconds = ""

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Set type", selection: Binding(get: { set.setType }, set: { type in
                    var s = set
                    s.setType = type
                    Task { await save(s) }
                })) {
                    ForEach(SetType.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            } label: {
                Text(number).font(.subheadline.weight(.semibold)).frame(width: 30)
            }
            if tracking == .duration {
                field($seconds, "s")
            } else {
                field($weight, tracking == .assisted ? "−kg" : "kg")
                field($reps, "reps")
            }
            Menu {
                Picker("RPE", selection: Binding(get: { set.rpe }, set: { rpe in
                    var s = set
                    s.rpe = rpe
                    Task { await save(s) }
                })) {
                    Text("–").tag(Double?.none)
                    ForEach(Array(stride(from: 6.0, through: 10.0, by: 0.5)), id: \.self) {
                        Text(WorkoutFormat.rpe($0)).tag(Optional($0))
                    }
                }
            } label: {
                Text(set.rpe.map { "RPE \(WorkoutFormat.rpe($0))" } ?? "RPE").font(.caption)
            }
        }
        .onAppear(perform: load)
        .onSubmit(persist)
    }

    private func field(_ text: Binding<String>, _ unit: String) -> some View {
        TextField(unit, text: text)
            .keyboardType(unit == "reps" || unit == "s" ? .numberPad : .decimalPad)
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .onChange(of: text.wrappedValue) { persist() }
    }

    private func load() {
        weight = set.weightKg.map { WorkoutFormat.number(tracking == .assisted ? abs($0) : $0) } ?? ""
        reps = set.reps.map(String.init) ?? ""
        seconds = set.durationSeconds.map { WorkoutFormat.number($0) } ?? ""
    }

    private func persist() {
        var s = set
        if tracking == .duration {
            s.durationSeconds = WorkoutFormat.parse(seconds)
        } else {
            s.weightKg = WorkoutFormat.parse(weight).map { tracking == .assisted ? -abs($0) : $0 }
            s.reps = Int(reps)
        }
        guard s != set else { return }
        Task { await save(s) }
    }
}
