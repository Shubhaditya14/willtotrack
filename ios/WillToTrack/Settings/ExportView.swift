import Observation
import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

struct ExportProgress: Sendable, Equatable {
    var index: Int
    var total: Int
    var title: String
    var rows: Int
}

/// Runs one export off the main thread; everything it touches is created inside `run`.
nonisolated struct ExportJob: Sendable {
    let database: AppDatabase
    let datasets: [ExportDatasetSpec]
    let format: ExportFormat
    let range: ExportRange
    let appVersion: String

    @concurrent
    func run(progress: @escaping @Sendable (ExportProgress) -> Void) async throws -> URL {
        let parent = FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: parent)              // previous exports
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let package = try ExportPackage(in: parent, format: format, range: range, timeZone: .current)
        let health = HealthKitExporter()
        for (index, spec) in datasets.enumerated() {
            try Task.checkCancellation()
            progress(ExportProgress(index: index, total: datasets.count, title: spec.title, rows: 0))
            if spec.isSQLite {
                let rows = try database.exportSQLite(spec, into: package)
                progress(ExportProgress(index: index, total: datasets.count, title: spec.title, rows: rows))
            } else {
                try await health.export(spec, into: package) { rows in
                    progress(ExportProgress(index: index, total: datasets.count, title: spec.title, rows: rows))
                }
            }
        }
        progress(ExportProgress(index: datasets.count, total: datasets.count, title: "Packaging", rows: 0))
        return try package.finish(appVersion: appVersion,
                                  currentAlgoVersion: WillToTrackAlgorithms.algoVersion(),
                                  algoVersionsInExport: try database.algoVersionsInUse())
    }
}

@Observable
final class ExportModel {
    var selected = Set(ExportRegistry.all.map(\.id))
    var preset = ExportPreset.all
    var format = ExportFormat.csv
    private(set) var progress: ExportProgress?
    private(set) var result: URL?
    var error: String?
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    func start(app: AppModel, everything: Bool) {
        if everything {
            selected = Set(ExportRegistry.all.map(\.id))
            preset = .all
        }
        var datasets = ExportRegistry.all.filter { selected.contains($0.id) }
        let job = { (datasets: [ExportDatasetSpec]) in
            ExportJob(database: app.database, datasets: datasets, format: self.format,
                      range: self.preset.range(), appVersion: Self.appVersion)
        }
        result = nil
        error = nil
        task = Task {
            // Health datasets need read access (the sheet only appears if never asked).
            if datasets.contains(where: { !$0.isSQLite }) {
                if app.health.isAvailable {
                    try? await app.health.requestReadAuthorization()
                } else {
                    datasets.removeAll { !$0.isSQLite }
                }
            }
            do {
                result = try await job(datasets).run { update in
                    Task { @MainActor in self.progress = update }
                }
            } catch is CancellationError {
                error = "Export cancelled."
            } catch {
                self.error = String(describing: error)
            }
            progress = nil
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

/// Settings ▸ Export data: pick datasets, range and format → one zip via the share sheet.
struct ExportView: View {
    @Environment(AppModel.self) private var app
    @State private var model = ExportModel()

    var body: some View {
        Form {
            if let progress = model.progress {
                Section("Exporting") {
                    ProgressView(value: Double(progress.index), total: Double(max(progress.total, 1))) {
                        Text(progress.title)
                    } currentValueLabel: {
                        Text(progress.rows > 0 ? "\(progress.rows.formatted()) rows" : " ")
                    }
                    Button("Cancel", role: .destructive) { model.cancel() }
                }
            } else if let url = model.result {
                Section {
                    ShareLink(item: url) {
                        Label("Share export", systemImage: "square.and.arrow.up")
                            .font(.headline)
                    }
                    Text(url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("Ready")
                } footer: {
                    Text("Save to Files or AirDrop it. The zip has one file per dataset, README.md "
                         + "(every column explained) and manifest.json.")
                }
            }
            if let error = model.error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button {
                    model.start(app: app, everything: true)
                } label: {
                    Label("Export everything", systemImage: "archivebox.fill").font(.headline)
                }
                .disabled(model.isRunning)
            } footer: {
                Text("All datasets, all dates, as \(model.format.rawValue.uppercased()). Nothing leaves "
                     + "this iPhone until you share it.")
            }

            Section("Date range") {
                Picker("Range", selection: $model.preset) {
                    ForEach(ExportPreset.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Format") {
                Picker("Format", selection: $model.format) {
                    Text("CSV").tag(ExportFormat.csv)
                    Text("JSON").tag(ExportFormat.json)
                }
                .pickerStyle(.segmented)
            }

            ForEach(ExportDatasetSpec.Group.allCases, id: \.self) { group in
                let specs = ExportRegistry.all.filter { $0.group == group }
                Section {
                    ForEach(specs) { spec in
                        Toggle(isOn: Binding(
                            get: { model.selected.contains(spec.id) },
                            set: { on in
                                if on { model.selected.insert(spec.id) } else { model.selected.remove(spec.id) }
                            })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(spec.title)
                                Text("\(spec.id).\(model.format.fileExtension)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(group.rawValue)
                        Spacer()
                        let all = specs.allSatisfy { model.selected.contains($0.id) }
                        Button(all ? "None" : "All") {
                            for spec in specs {
                                if all { model.selected.remove(spec.id) } else { model.selected.insert(spec.id) }
                            }
                        }
                        .font(.caption)
                    }
                }
            }

            Section {
                Button("Export \(model.selected.count) selected") {
                    model.start(app: app, everything: false)
                }
                .disabled(model.isRunning || model.selected.isEmpty)
            }
        }
        .navigationTitle("Export data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { ExportView() }.environment(AppModel.preview())
}
