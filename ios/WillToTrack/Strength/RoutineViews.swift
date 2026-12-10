import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Tap a routine in "My Routines": what's in it, then Start.
struct RoutinePreviewView: View {
    let routineID: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var detail: RoutineDetail?
    @State private var editing: RoutineDetail?
    @State private var confirmDelete = false

    var body: some View {
        List {
            if let detail {
                if let notes = detail.routine.notes, !notes.isEmpty {
                    Section { Text(notes) }
                }
                Section("\(detail.entries.count) exercises") {
                    ForEach(detail.entries) { entry in
                        HStack(spacing: 12) {
                            ExerciseThumbnail(file: entry.exercise.thumbnail)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.exercise.name)
                                Text(targetLine(entry.item, routine: detail.routine))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(detail?.routine.name ?? "Routine")
        .safeAreaInset(edge: .bottom) { startButton.padding() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Edit", systemImage: "pencil") { editing = detail }
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        Task { _ = try? await app.database.duplicateRoutine(id: routineID) }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $editing, onDismiss: { Task { await load() } }) { detail in
            NavigationStack { RoutineEditorView(detail: detail) }
        }
        .confirmationDialog("Delete this routine?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete routine", role: .destructive) {
                Task {
                    try? await app.database.deleteRoutine(id: routineID)
                    dismiss()
                }
            }
        } message: {
            Text("Workouts you already did from it are kept.")
        }
        .task { await load() }
    }

    @ViewBuilder
    private var startButton: some View {
        if app.workout.active != nil {
            Button {
                app.workout.isPresented = true
            } label: {
                Text("Finish your current workout first — Resume").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        } else {
            Button {
                Task { await app.workout.startRoutine(routineID) }
            } label: {
                Label("Start routine", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(detail?.entries.isEmpty ?? true)
        }
    }

    private func load() async {
        detail = try? await app.database.routine(id: routineID)
    }

    private func targetLine(_ item: RoutineItem, routine: Routine) -> String {
        let tracking = item.tracking ?? .weightReps
        var parts = [RoutineTarget.text(sets: item.targetSets, repMin: item.repMin, repMax: item.repMax,
                                        holdSeconds: item.holdSeconds, tracking: tracking)]
        if let rest = item.restSeconds ?? routine.restSeconds {
            parts.append("rest \(WorkoutFormat.rest(rest))")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Create or edit a routine: name, notes, default rest, ordered exercises with targets.
struct RoutineEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RoutineDetail
    @State private var showPicker = false
    @State private var error: String?
    private let isNew: Bool

    init(detail: RoutineDetail? = nil) {
        isNew = detail == nil
        _draft = State(initialValue: detail ?? RoutineDetail(routine: Routine(name: ""), entries: []))
    }

    var body: some View {
        Form {
            Section {
                TextField("Name, e.g. Push day", text: $draft.routine.name)
                    .textInputAutocapitalization(.words)
                TextField("Notes", text: Binding(
                    get: { draft.routine.notes ?? "" },
                    set: { draft.routine.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                Picker("Rest between sets", selection: $draft.routine.restSeconds) {
                    Text("Default (\(WorkoutFormat.rest(app.workout.defaultRest)))").tag(Int?.none)
                    ForEach(RestTime.choices, id: \.self) { Text(WorkoutFormat.rest($0)).tag(Optional($0)) }
                }
            }
            Section {
                ForEach($draft.entries) { $entry in
                    NavigationLink {
                        RoutineItemEditor(entry: $entry, routineRest: draft.routine.restSeconds,
                                          defaultRest: app.workout.defaultRest)
                    } label: {
                        HStack(spacing: 12) {
                            ExerciseThumbnail(file: entry.exercise.thumbnail)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.exercise.name)
                                Text(RoutineTarget.text(
                                    sets: entry.item.targetSets, repMin: entry.item.repMin,
                                    repMax: entry.item.repMax, holdSeconds: entry.item.holdSeconds,
                                    tracking: entry.item.tracking ?? .weightReps))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onMove { draft.entries.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { draft.entries.remove(atOffsets: $0) }
                Button {
                    showPicker = true
                } label: {
                    Label("Add exercises", systemImage: "plus.circle.fill")
                }
            } header: {
                HStack {
                    Text("Exercises")
                    Spacer()
                    if draft.entries.count > 1 { EditButton().font(.caption) }
                }
            } footer: {
                Text("Tap an exercise to set its sets, rep range, rest and notes. Swipe to remove.")
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .navigationTitle(isNew ? "New routine" : "Edit routine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(draft.routine.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView { ids in await add(ids) }
        }
    }

    private func add(_ ids: [String]) async {
        for id in ids {
            guard let exercise = try? await app.database.exercise(id: id) else { continue }
            draft.entries.append(.init(
                item: .newItem(routineID: draft.routine.id, exercise: exercise,
                               position: draft.entries.count),
                exercise: exercise))
        }
    }

    private func save() async {
        do {
            try await app.database.saveRoutine(draft)
            dismiss()
        } catch {
            self.error = String(describing: error)
        }
    }
}

/// Targets for one exercise in a routine.
private struct RoutineItemEditor: View {
    @Binding var entry: RoutineDetail.Entry
    let routineRest: Int?
    let defaultRest: Int

    var body: some View {
        let tracking = entry.item.tracking ?? .suggested(for: entry.exercise)
        Form {
            Section {
                Stepper("Sets: \(entry.item.targetSets ?? 1)", value: Binding(
                    get: { entry.item.targetSets ?? 1 },
                    set: { entry.item.targetSets = $0 }), in: 1...20)
                Picker("Track", selection: Binding(
                    get: { tracking },
                    set: { entry.item.tracking = $0 })) {
                    ForEach(ExerciseTracking.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            }
            if tracking == .duration {
                Section("Target hold") {
                    Stepper("\(entry.item.holdSeconds ?? 30) seconds", value: Binding(
                        get: { entry.item.holdSeconds ?? 30 },
                        set: { entry.item.holdSeconds = $0 }), in: 5...600, step: 5)
                }
            } else {
                Section {
                    Stepper("From \(entry.item.repMin ?? 8) reps", value: Binding(
                        get: { entry.item.repMin ?? 8 },
                        set: { value in
                            entry.item.repMin = value
                            if let max = entry.item.repMax, max < value { entry.item.repMax = value }
                        }), in: 1...100)
                    Stepper("To \(entry.item.repMax ?? entry.item.repMin ?? 12) reps", value: Binding(
                        get: { entry.item.repMax ?? entry.item.repMin ?? 12 },
                        set: { entry.item.repMax = max($0, entry.item.repMin ?? 1) }), in: 1...100)
                } header: {
                    Text("Rep range")
                } footer: {
                    Text("Set both to the same number for a fixed target. Shown as the hint in empty reps boxes.")
                }
            }
            Section {
                Picker("Rest", selection: $entry.item.restSeconds) {
                    Text("Routine default (\(WorkoutFormat.rest(routineRest ?? defaultRest)))").tag(Int?.none)
                    ForEach(RestTime.choices, id: \.self) { Text(WorkoutFormat.rest($0)).tag(Optional($0)) }
                }
                TextField("Notes (e.g. pause at the bottom)", text: Binding(
                    get: { entry.item.notes ?? "" },
                    set: { entry.item.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
            }
        }
        .navigationTitle(entry.exercise.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
