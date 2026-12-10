import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Dataset licences and the Gym visual notice, read from the bundled exercises.json.
/// URLs are plain selectable text, not links: the app makes no network requests.
struct AttributionsView: View {
    @State private var attributions: [DatasetAttribution] = []
    @State private var loadError: String?

    var body: some View {
        List {
            Section("Exercise media") {
                Text("Exercise animations and thumbnails © Gym visual — https://gymvisual.com/")
                Text("Shown at their original 180×180 resolution, with the attribution the rights "
                     + "holder requires. Not covered by the dataset's MIT licence.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(attributions, id: \.source) { item in
                Section(item.title) {
                    LabeledContent("Licence", value: item.license)
                    Text(item.url).font(.footnote).textSelection(.enabled)
                    LabeledContent("Revision", value: String(item.revision.prefix(7)))
                    if let notice = item.mediaNotice {
                        Text(notice).font(.footnote)
                    }
                    if let text = item.licenseText {
                        DisclosureGroup("Licence text") {
                            Text(text).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }

            Section("GRDB.swift") {
                LabeledContent("Licence", value: "MIT")
                Text("Copyright (C) 2015-2025 Gwendal Roué").font(.footnote)
                Text("https://github.com/groue/GRDB.swift").font(.footnote).textSelection(.enabled)
            }

            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.red)
            }
        }
        .navigationTitle("Attributions")
        .task {
            do {
                attributions = try await Self.loadAttributions()
            } catch {
                loadError = String(describing: error)
            }
        }
    }

    @concurrent
    nonisolated private static func loadAttributions() async throws -> [DatasetAttribution] {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") else {
            return []
        }
        return try ExerciseLibraryFile.load(from: url).attributions
    }
}

#Preview {
    NavigationStack { AttributionsView() }
}
