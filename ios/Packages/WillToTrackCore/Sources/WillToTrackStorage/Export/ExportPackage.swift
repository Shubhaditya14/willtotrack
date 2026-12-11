import Foundation
import GRDB

/// Date range of an export. `start == nil` means everything.
public struct ExportRange: Sendable, Equatable {
    public var start: Date?
    public var end: Date
    public var label: String

    public init(start: Date?, end: Date, label: String) {
        self.start = start
        self.end = end
        self.label = label
    }
}

public enum ExportPreset: String, CaseIterable, Identifiable, Sendable {
    case week = "7d", month = "30d", quarter = "90d", year = "1y", all = "All"

    public var id: String { rawValue }

    public func range(now: Date = Date()) -> ExportRange {
        let days: Double? = switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .year: 365
        case .all: nil
        }
        return ExportRange(start: days.map { now.addingTimeInterval(-$0 * 86_400) },
                           end: now.addingTimeInterval(1), label: rawValue)
    }
}

/// Builds one export: a folder of dataset files + README.md + manifest.json, zipped.
public final class ExportPackage {
    public let folder: URL
    public let format: ExportFormat
    public let range: ExportRange
    public let encoder: ExportEncoder
    public let createdAt: Date
    public private(set) var datasets: [(spec: ExportDatasetSpec, rows: Int)] = []

    public init(in parent: URL, format: ExportFormat, range: ExportRange, timeZone: TimeZone,
                now: Date = Date()) throws {
        let stamp = now.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: timeZone, calendar: Calendar(identifier: .gregorian)))
        folder = parent.appending(path: "WillToTrack-export-\(stamp)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.format = format
        self.range = range
        self.encoder = ExportEncoder(timeZone: timeZone)
        self.createdAt = now
    }

    public func fileName(for spec: ExportDatasetSpec) -> String {
        "\(spec.id).\(format.fileExtension)"
    }

    public func writer(for spec: ExportDatasetSpec) throws -> DatasetFileWriter {
        try DatasetFileWriter(url: folder.appending(path: fileName(for: spec)),
                              columns: spec.columns.map(\.name), format: format, encoder: encoder)
    }

    /// Call after a dataset's writer is finished.
    public func record(_ spec: ExportDatasetSpec, rows: Int) {
        datasets.append((spec, rows))
    }

    /// Writes README.md and manifest.json, zips the folder next to it, and returns the zip.
    public func finish(appVersion: String, currentAlgoVersion: Int,
                       algoVersionsInExport: [String: [Int]]) throws -> URL {
        let manifest = manifestObject(appVersion: appVersion, currentAlgoVersion: currentAlgoVersion,
                                      algoVersionsInExport: algoVersionsInExport)
        let manifestData = try JSONSerialization.data(
            withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try manifestData.write(to: folder.appending(path: "manifest.json"))
        try Data(readme().utf8).write(to: folder.appending(path: "README.md"))
        let zip = folder.deletingLastPathComponent().appending(path: folder.lastPathComponent + ".zip")
        try Self.zip(folder, to: zip)
        return zip
    }

    /// README generated from the column registry, so it always matches the files.
    public func readme() -> String {
        ExportReadme.markdown(datasets: datasets, format: format, range: range, encoder: encoder,
                              exportedAt: createdAt)
    }

    func manifestObject(appVersion: String, currentAlgoVersion: Int,
                        algoVersionsInExport: [String: [Int]]) -> [String: Any] {
        var computed: [String: Any] = ["current_algo_version": currentAlgoVersion]
        for (spec, _) in datasets where spec.isComputed {
            computed[spec.id] = [
                "algo_versions_in_export": algoVersionsInExport[spec.id] ?? [],
                "fields": spec.columns.filter { $0.name != "algo_version" && $0.kind == .real }.map(\.name),
            ]
        }
        return [
            "app": "WillToTrack",
            "app_version": appVersion,
            "exported_at": encoder.timestamp(createdAt),
            "time_zone": encoder.timeZone.identifier,
            "utc_offset": String(encoder.timestamp(createdAt).suffix(6)),
            "format": format.rawValue,
            "date_range": [
                "preset": range.label,
                "start": range.start.map(encoder.timestamp) ?? NSNull(),
                "end": encoder.timestamp(range.end),
            ] as [String: Any],
            "datasets": datasets.map { spec, rows in
                [
                    "id": spec.id, "file": fileName(for: spec), "title": spec.title, "rows": rows,
                    "date_filtered": spec.dateFilter != nil && range.start != nil,
                ] as [String: Any]
            },
            "computed_fields": computed,
            "not_exported": ExportRegistry.notExportedYet,
        ]
    }

    /// Zips with Foundation (NSFileCoordinator "for uploading"): no third-party code, no network.
    static func zip(_ folder: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading,
                                       error: &coordinatorError) { zipped in
            do {
                if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: zipped, to: destination)
            } catch {
                copyError = error
            }
        }
        if let error = coordinatorError ?? copyError { throw error }
    }
}

enum ExportReadme {
    static func markdown(datasets: [(spec: ExportDatasetSpec, rows: Int)], format: ExportFormat,
                         range: ExportRange, encoder: ExportEncoder, exportedAt: Date) -> String {
        var lines = [
            "# WillToTrack export", "",
            "- Exported: \(encoder.timestamp(exportedAt)) (time zone \(encoder.timeZone.identifier))",
            "- Date range: \(range.label)"
                + (range.start.map { " — \(encoder.timestamp($0)) to \(encoder.timestamp(range.end))" } ?? " — everything"),
            "- Format: \(format.rawValue.uppercased()); details in `manifest.json`.", "",
            "## Conventions", "",
            "- Column names are snake_case and carry their unit (`weight_kg`, `hr_bpm`, `duration_s`).",
            "- Timestamps are ISO-8601 with the UTC offset of the export time zone, e.g. `2026-12-10T18:30:05.120+05:30`.",
            "- Dates (`*_date`, `date`) are local calendar dates `YYYY-MM-DD`.",
            "- CSV: RFC 4180 (comma-separated, `\"` quoting, CRLF line ends); an empty field means no value; lists are joined with ` | `.",
            "- JSON: an array of objects with keys in column order; `null` for no value; lists are arrays.",
            "- Reference tables (exercise library, routines, settings) are always complete; the date range filters the rest.",
            "", "## Files", "",
            "| File | Rows | What |", "|---|---|---|",
        ]
        for (spec, rows) in datasets {
            lines.append("| `\(spec.id).\(format.fileExtension)` | \(rows) | \(spec.description) |")
        }
        for (spec, rows) in datasets {
            lines += ["", "## \(spec.title) — `\(spec.id).\(format.fileExtension)`", "",
                      "\(spec.description) \(rows) rows. "
                        + (spec.dateFilter.map { "Date range applies to `\($0.column.contains("SELECT") ? "the workout start" : $0.column)`." }
                           ?? "Not date-filtered."),
                      "", "| Column | Type | Unit | Description |", "|---|---|---|---|"]
            for column in spec.columns {
                lines.append("| `\(column.name)` | \(column.kind.rawValue) | \(column.unit ?? "—") | "
                             + column.description.replacingOccurrences(of: "|", with: "\\|") + " |")
            }
        }
        lines += ["", "## Not exported yet", ""] + ExportRegistry.notExportedYet.map { "- \($0)" } + [""]
        return lines.joined(separator: "\n")
    }
}

// MARK: - SQLite datasets

extension AppDatabase {
    /// Streams one SQLite dataset into the package (rows read with a cursor, never all at once).
    @discardableResult
    public func exportSQLite(_ spec: ExportDatasetSpec, into package: ExportPackage) throws -> Int {
        guard let from = spec.from else { return 0 }
        var sql = "SELECT " + spec.columns.map(\.sql).joined(separator: ", ") + " " + from
        var arguments = StatementArguments()
        if let filter = spec.dateFilter, let start = package.range.start {
            if filter.isDate {
                sql += " WHERE \(filter.column) >= ? AND \(filter.column) <= ?"
                arguments = [Self.localDate(start, package.encoder.timeZone),
                             Self.localDate(package.range.end, package.encoder.timeZone)]
            } else {
                sql += " WHERE \(filter.column) >= ? AND \(filter.column) < ?"
                arguments = [start, package.range.end]
            }
        }
        if let order = spec.orderBy { sql += " ORDER BY \(order)" }
        let file = try package.writer(for: spec)
        let kinds = spec.columns.map(\.kind)
        let timeZone = package.encoder.timeZone
        try writer.read { db in
            let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
            while let row = try rows.next() {
                try file.write(kinds.indices.map { Self.exportValue(row[$0], kinds[$0], timeZone) })
            }
        }
        let count = try file.finish()
        package.record(spec, rows: count)
        return count
    }

    /// Distinct algo_version values present in each computed table.
    public func algoVersionsInUse() throws -> [String: [Int]] {
        try writer.read { db in
            try Dictionary(uniqueKeysWithValues: ExportRegistry.sqlite.filter(\.isComputed).compactMap { spec in
                // Child tables (cardio_step, cardio_split) carry their parent row's version.
                guard let table = spec.table, spec.columns.contains(where: { $0.name == "algo_version" }) else { return nil }
                return (spec.id, try Int.fetchAll(db, sql: "SELECT DISTINCT algo_version FROM \(table) ORDER BY 1"))
            })
        }
    }

    static func exportValue(_ value: DatabaseValue, _ kind: ExportColumn.Kind,
                            _ timeZone: TimeZone) -> ExportValue {
        if value.isNull { return .null }
        switch kind {
        case .text, .json:
            return .string(String.fromDatabaseValue(value) ?? value.description)
        case .integer:
            return Int.fromDatabaseValue(value).map(ExportValue.int) ?? .null
        case .real:
            return Double.fromDatabaseValue(value).map(ExportValue.double) ?? .null
        case .boolean:
            return Bool.fromDatabaseValue(value).map(ExportValue.bool) ?? .null
        case .timestamp:
            return Date.fromDatabaseValue(value).map(ExportValue.timestamp) ?? .null
        case .date:
            guard let text = String.fromDatabaseValue(value) else { return .null }
            if text.count == 10 { return .date(text) }                  // already a local date
            return Date.fromDatabaseValue(value).map { .date(localDate($0, timeZone)) } ?? .null
        case .list:
            guard let text = String.fromDatabaseValue(value),
                  let items = try? JSONDecoder().decode([String].self, from: Data(text.utf8))
            else { return .null }
            return .list(items)
        }
    }

    /// "YYYY-MM-DD" in the given time zone.
    static func localDate(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
