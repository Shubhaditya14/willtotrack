import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Browse, search and filter all exercises. Lives inside the caller's NavigationStack
/// (Strength ▸ Exercises; later the "Add exercise" picker), so it has no stack of its own.
struct ExerciseLibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var exercises: [Exercise] = []
    @State private var filter = ExerciseFilter()
    @State private var loadError: String?
    @State private var showNewExercise = false

    var body: some View {
        let shown = filter.apply(to: exercises)
        List(shown) { exercise in
            NavigationLink(value: exercise) {
                ExerciseRow(exercise: exercise, matchedAlias: filter.matchedAlias(exercise))
            }
        }
        .listStyle(.plain)
        .overlay { emptyState(shownIsEmpty: shown.isEmpty) }
        .safeAreaInset(edge: .top) {
            if filter.isActive { ActiveFiltersBar(filter: $filter, count: shown.count) }
        }
        .navigationTitle("Exercises")
        .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
        .searchable(text: $filter.searchText, prompt: "Search \(exercises.count) exercises")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ExerciseFilterMenu(filter: $filter) }
            ToolbarItem(placement: .topBarTrailing) {
                Button("New exercise", systemImage: "plus") { showNewExercise = true }
            }
        }
        .sheet(isPresented: $showNewExercise) {
            NavigationStack { NewExerciseView(initialName: filter.searchText) { _ in } }
        }
        .task(id: app.activations) {
            // Restarted on every return to the foreground, in case suspension cut it off.
            loadError = nil
            do {
                for try await all in app.database.observeExercises() { exercises = all }
            } catch where AppDatabase.isSuspensionError(error) {
                // Resumes on the next activation.
            } catch {
                loadError = String(describing: error)
            }
        }
    }

    @ViewBuilder
    private func emptyState(shownIsEmpty: Bool) -> some View {
        if let loadError {
            ContentUnavailableView("Can't load exercises", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else if case .failed(let message) = app.seedStatus, exercises.isEmpty {
            ContentUnavailableView("Can't load the exercise library",
                                   systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        } else if exercises.isEmpty {
            ProgressView("Preparing exercise library…")
        } else if shownIsEmpty {
            ContentUnavailableView.search(text: filter.searchText)
        }
    }
}

/// Primary-muscle and equipment filters (shared by the library and the Add-exercise picker).
struct ExerciseFilterMenu: View {
    @Binding var filter: ExerciseFilter

    var body: some View {
        Menu {
            Picker("Primary muscle", selection: $filter.muscle) {
                Text("Any muscle").tag(Muscle?.none)
                ForEach(Muscle.allCases, id: \.self) { Text($0.displayName).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            Picker("Equipment", selection: $filter.equipment) {
                Text("Any equipment").tag(Equipment?.none)
                ForEach(Equipment.allCases, id: \.self) { Text($0.displayName).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            if filter.isActive {
                Button("Clear filters", systemImage: "xmark.circle") {
                    filter.muscle = nil
                    filter.equipment = nil
                }
            }
        } label: {
            Label("Filter", systemImage: filter.isActive
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }
}

struct ActiveFiltersBar: View {
    @Binding var filter: ExerciseFilter
    let count: Int

    var body: some View {
        let parts = [filter.muscle?.displayName, filter.equipment?.displayName].compactMap { $0 }
        HStack {
            Text("\(parts.joined(separator: " · ")) — \(count) exercises")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Clear") {
                filter.muscle = nil
                filter.equipment = nil
            }
            .font(.footnote)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct ExerciseRow: View {
    let exercise: Exercise
    /// The alias the search matched, e.g. "Nordic curl" for Natural Glute Ham Raise.
    var matchedAlias: String?

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumbnail(file: exercise.thumbnail)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                if let matchedAlias {
                    Text("Also called \(matchedAlias)")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        let muscles = exercise.primaryMuscles.map(\.displayName).joined(separator: ", ")
        return [muscles, exercise.equipment.displayName].filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

#Preview {
    let app = AppModel.preview()
    NavigationStack { ExerciseLibraryView() }
        .environment(app)
        .task { await app.seedIfNeeded() }
}
