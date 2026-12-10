import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// "Add exercise": multi-select with search and filters, recently used at the top, and
/// "New exercise" (a name based on an existing exercise) when the one I want isn't there.
struct ExercisePickerView: View {
    let onAdd: ([String]) async -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var exercises: [Exercise] = []
    @State private var recentIDs: [String] = []
    @State private var filter = ExerciseFilter()
    @State private var selection: [String] = []
    @State private var showNewExercise = false

    var body: some View {
        let shown = filter.apply(to: exercises)
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = recentIDs.compactMap { byID[$0] }
        let browsing = filter.searchText.isEmpty && !filter.isActive
        NavigationStack {
            List {
                if browsing && !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent) { row($0) }
                    }
                }
                Section(browsing ? "All exercises" : "\(shown.count) results") {
                    if !filter.searchText.isEmpty {
                        Button {
                            showNewExercise = true
                        } label: {
                            Label("New exercise “\(filter.searchText)”", systemImage: "plus.circle")
                        }
                    }
                    ForEach(shown) { row($0) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if exercises.isEmpty { ProgressView() }
            }
            .safeAreaInset(edge: .top) {
                if filter.isActive { ActiveFiltersBar(filter: $filter, count: shown.count) }
            }
            .safeAreaInset(edge: .bottom) {
                if !selection.isEmpty {
                    Button {
                        Task {
                            await onAdd(selection)
                            dismiss()
                        }
                    } label: {
                        Text("Add \(selection.count) exercise\(selection.count == 1 ? "" : "s")")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding()
                }
            }
            .searchable(text: $filter.searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search exercises")
            .navigationTitle("Add exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { ExerciseFilterMenu(filter: $filter) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New exercise", systemImage: "plus") { showNewExercise = true }
                }
            }
            .sheet(isPresented: $showNewExercise) {
                NavigationStack {
                    NewExerciseView(initialName: filter.searchText) { created in
                        selection.append(created.id)
                        filter.searchText = ""
                    }
                }
            }
        }
        .task {
            recentIDs = (try? await app.database.recentExerciseIDs()) ?? []
            do {
                for try await all in app.database.observeExercises() {
                    exercises = all.filter { !$0.archived }
                }
            } catch {}
        }
    }

    private func row(_ exercise: Exercise) -> some View {
        let selected = selection.contains(exercise.id)
        return Button {
            if selected {
                selection.removeAll { $0 == exercise.id }
            } else {
                selection.append(exercise.id)
            }
        } label: {
            HStack {
                ExerciseRow(exercise: exercise, matchedAlias: filter.matchedAlias(exercise))
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A custom exercise is just a name plus an existing exercise to inherit from (muscles,
/// equipment, category and demo).
struct NewExerciseView: View {
    let initialName: String
    let onCreated: (Exercise) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var base: Exercise?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name, e.g. Zercher RDL", text: $name)
                    .textInputAutocapitalization(.words)
            }
            Section {
                NavigationLink {
                    BaseExercisePicker(selection: $base)
                } label: {
                    if let base {
                        ExerciseRow(exercise: base)
                    } else {
                        Text("Choose an exercise").foregroundStyle(.tint)
                    }
                }
            } header: {
                Text("Based on")
            } footer: {
                Text("Muscles, equipment and the demo are copied from this exercise.")
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .navigationTitle("New exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || base == nil)
            }
        }
        .onAppear { if name.isEmpty { name = initialName } }
    }

    private func save() async {
        guard let base else { return }
        do {
            let created = try await app.database.createCustomExercise(name: name, basedOn: base.id)
            onCreated(created)
            dismiss()
        } catch {
            self.error = String(describing: error)
        }
    }
}

/// Single-choice exercise list for "Based on".
private struct BaseExercisePicker: View {
    @Binding var selection: Exercise?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var exercises: [Exercise] = []
    @State private var filter = ExerciseFilter()

    var body: some View {
        List(filter.apply(to: exercises)) { exercise in
            Button {
                selection = exercise
                dismiss()
            } label: {
                HStack {
                    ExerciseRow(exercise: exercise, matchedAlias: filter.matchedAlias(exercise))
                    Spacer()
                    if selection?.id == exercise.id {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .searchable(text: $filter.searchText, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search exercises")
        .navigationTitle("Based on")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ExerciseFilterMenu(filter: $filter) } }
        .task {
            do {
                for try await all in app.database.observeExercises() {
                    exercises = all.filter { !$0.archived }
                }
            } catch {}
        }
    }
}
