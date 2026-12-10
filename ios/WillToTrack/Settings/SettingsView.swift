import SwiftUI
import WillToTrackModels
import WillToTrackStorage

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?
    @State private var datasetVersion: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Default rest timer", selection: Binding(
                        get: { app.workout.defaultRest },
                        set: { seconds in Task { await app.workout.setDefaultRest(seconds) } })) {
                        ForEach(RestTime.choices, id: \.self) { Text(WorkoutFormat.rest($0)).tag($0) }
                    }
                } header: {
                    Text("Workouts")
                } footer: {
                    Text("Starts automatically when you tick a set. Each exercise can override it "
                         + "from its ⋯ menu during a workout.")
                }
                Section("Exercise library") {
                    LabeledContent("Exercises", value: exerciseCount.map(String.init) ?? "—")
                    LabeledContent("Dataset version", value: datasetVersion ?? "—")
                    if case .failed(let message) = app.seedStatus {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                }
                Section("Data") {
                    NavigationLink {
                        ExportView()
                    } label: {
                        Label("Export data", systemImage: "square.and.arrow.up.on.square")
                    }
                }
                Section {
                    NavigationLink("Attributions") { AttributionsView() }
                }
            }
            .navigationTitle("Settings")
            .task(id: app.seedStatus) {
                exerciseCount = try? await app.database.exerciseCount()
                datasetVersion = try? await app.database.seededDatasetVersion()
            }
        }
    }
}

#Preview {
    SettingsView().environment(AppModel.preview())
}
