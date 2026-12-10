import SwiftUI
import WillToTrackStorage

/// Strength tab home. Workouts, routines and history are added in the next sub-steps; the
/// exercise library is reached from here (and from the "Add exercise" picker inside workouts).
struct StrengthView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?

    var body: some View {
        NavigationStack {
            List {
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
            }
            .navigationTitle("Strength")
            .task(id: app.seedStatus) {
                exerciseCount = try? await app.database.exerciseCount()
            }
        }
    }
}

#Preview {
    let app = AppModel.preview()
    StrengthView()
        .environment(app)
        .task { await app.seedIfNeeded() }
}
