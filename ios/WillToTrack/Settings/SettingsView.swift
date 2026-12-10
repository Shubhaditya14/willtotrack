import SwiftUI
import WillToTrackStorage

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?
    @State private var datasetVersion: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Exercise library") {
                    LabeledContent("Exercises", value: exerciseCount.map(String.init) ?? "—")
                    LabeledContent("Dataset version", value: datasetVersion ?? "—")
                    if case .failed(let message) = app.seedStatus {
                        Text(message).font(.footnote).foregroundStyle(.red)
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
