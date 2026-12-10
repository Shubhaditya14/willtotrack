import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Database path, schema version, applied migrations and row counts (Today ▸ long-press title).
struct DatabaseDebugView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var info: DatabaseDebugInfo?
    @State private var loadError: String?

    var body: some View {
        List {
            if let info {
                Section("File") {
                    Text(info.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    LabeledContent("Inside App Group", value: isInsideAppGroup(info.path) ? "Yes" : "No")
                    LabeledContent("App Group", value: AppGroup.identifier)
                }
                Section("Schema") {
                    LabeledContent("Version", value: info.appliedMigrations.last ?? "none")
                }
                Section("Applied migrations") {
                    ForEach(info.appliedMigrations, id: \.self) { Text($0).font(.callout.monospaced()) }
                }
                Section("Rows per table") {
                    ForEach(info.tables, id: \.table) { item in
                        LabeledContent(item.table, value: item.rows.formatted())
                    }
                }
            } else if let loadError {
                Text(loadError).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Database")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .task {
            do {
                info = try await app.database.debugInfo()
            } catch {
                loadError = String(describing: error)
            }
        }
    }

    private func isInsideAppGroup(_ path: String) -> Bool {
        guard let container = AppDatabase.appGroupContainer else { return false }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().path(percentEncoded: false)
        return file.hasPrefix(container.resolvingSymlinksInPath().path(percentEncoded: false))
    }
}

#Preview {
    NavigationStack { DatabaseDebugView() }
        .environment(AppModel.preview())
}
