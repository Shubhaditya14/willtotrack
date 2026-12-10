import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let utc = TimeZone(identifier: "UTC")!
private let kolkata = TimeZone(identifier: "Asia/Kolkata")!
private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)   // 2026-05-09T…Z

/// Minimal RFC 4180 reader, used only to check what the writer produced.
private func parseCSV(_ text: String) -> [[String]] {
    var rows: [[String]] = [], row: [String] = [], field = ""
    var quoted = false, index = text.startIndex
    while index < text.endIndex {
        let c = text[index]
        if quoted {
            if c == "\"" {
                let next = text.index(after: index)
                if next < text.endIndex && text[next] == "\"" { field.append("\""); index = next } else { quoted = false }
            } else { field.append(c) }
        } else if c == "\"" { quoted = true }
        else if c == "," { row.append(field); field = "" }
        else if c == "\r\n" || c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
        else { field.append(c) }
        index = text.index(after: index)
    }
    if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
    return rows
}

private func tempFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "export-test-\(UUID().uuidString)")
}

// MARK: CSV / JSON

@Test func csvEscapesCommasQuotesNewlinesAndKeepsUnicode() {
    #expect(ExportEncoder.csvField("plain") == "plain")
    #expect(ExportEncoder.csvField("a,b") == "\"a,b\"")
    #expect(ExportEncoder.csvField("say \"hi\"") == "\"say \"\"hi\"\"\"")
    #expect(ExportEncoder.csvField("line1\nline2") == "\"line1\nline2\"")
    #expect(ExportEncoder.csvField("cr\rhere") == "\"cr\rhere\"")
    #expect(ExportEncoder.csvField("Zercher 🏋️ Übung — ok") == "Zercher 🏋️ Übung — ok")
    let encoder = ExportEncoder(timeZone: utc)
    #expect(encoder.csvRow([.null, .int(3), .double(62.5), .double(60), .bool(true)]) == ",3,62.5,60,true\r\n")
    #expect(encoder.csvText(.list(["quads", "glutes"])) == "quads | glutes")
}

@Test func csvFileRoundTripsTrickyValues() throws {
    let folder = tempFolder()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "t.csv")
    let tricky = ["comma, inside", "quote \" inside", "new\nline", "crlf\r\nline", "ünïcödé 💪", "", "  spaces  "]
    let file = try DatasetFileWriter(url: url, columns: ["text", "n", "missing"], format: .csv,
                                     encoder: ExportEncoder(timeZone: utc))
    for (i, text) in tricky.enumerated() { try file.write([.string(text), .int(i), .null]) }
    #expect(try file.finish() == tricky.count)
    let rows = parseCSV(try String(contentsOf: url, encoding: .utf8))
    #expect(rows.first == ["text", "n", "missing"])
    #expect(rows.dropFirst().map { $0[0] } == tricky)
    #expect(rows.dropFirst().allSatisfy { $0.count == 3 && $0[2] == "" })
}

@Test func jsonRoundTripsEveryValueKind() throws {
    let folder = tempFolder()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "t.json")
    let encoder = ExportEncoder(timeZone: kolkata)
    let file = try DatasetFileWriter(url: url, columns: ["s", "i", "d", "b", "t", "day", "l", "nil"],
                                     format: .json, encoder: encoder)
    try file.write([.string("q\"uo\\te\n💪\u{1}"), .int(-4), .double(62.5), .bool(false), .timestamp(t0),
                    .date("2026-12-10"), .list(["quads", "glutes"]), .null])
    try file.finish()
    let parsed = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
    let row = try #require(parsed.first)
    #expect(row["s"] as? String == "q\"uo\\te\n💪\u{1}")
    #expect(row["i"] as? Int == -4 && row["d"] as? Double == 62.5 && row["b"] as? Bool == false)
    #expect(row["t"] as? String == encoder.timestamp(t0) && encoder.timestamp(t0).hasSuffix("+05:30"))
    #expect(row["day"] as? String == "2026-12-10" && row["l"] as? [String] == ["quads", "glutes"])
    #expect(row["nil"] is NSNull)
    // Keys keep column order.
    let text = try String(contentsOf: url, encoding: .utf8)
    #expect(text.range(of: "\"s\":")!.lowerBound < text.range(of: "\"nil\":")!.lowerBound)
    let empty = try DatasetFileWriter(url: folder.appending(path: "e.json"), columns: ["a"], format: .json, encoder: encoder)
    try empty.finish()
    #expect((try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "e.json"))) as? [Any])?.isEmpty == true)
}

// MARK: Registry and README

@Test func everyExportedColumnIsDocumented() throws {
    #expect(Set(ExportRegistry.all.map(\.id)).count == ExportRegistry.all.count)
    for spec in ExportRegistry.all {
        #expect(!spec.title.isEmpty && !spec.description.isEmpty, "\(spec.id)")
        #expect(Set(spec.columns.map(\.name)).count == spec.columns.count, "duplicate column in \(spec.id)")
        for column in spec.columns {
            #expect(!column.description.trimmingCharacters(in: .whitespaces).isEmpty,
                    "\(spec.id).\(column.name) has no description")
            #expect(column.name == column.name.lowercased() && !column.name.contains(" "),
                    "\(spec.id).\(column.name) is not snake_case")
        }
    }
    let readme = ExportReadme.markdown(datasets: ExportRegistry.all.map { ($0, 0) }, format: .csv,
                                       range: ExportPreset.all.range(now: t0),
                                       encoder: ExportEncoder(timeZone: utc), exportedAt: t0)
    for spec in ExportRegistry.all {
        #expect(readme.contains("`\(spec.id).csv`"))
        for column in spec.columns {
            #expect(readme.contains("| `\(column.name)` |"), "README lacks \(spec.id).\(column.name)")
        }
    }
}

@Test func registryCoversEveryDatabaseTableAndColumn() async throws {
    let db = try AppDatabase.inMemory()
    let schema = try await db.writer.read { db in
        try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type = 'table'
            AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'
            """).map { table in
            (table, try Row.fetchAll(db, sql: "PRAGMA table_info(\(table))").map { $0["name"] as String })
        }
    }
    let byTable = Dictionary(uniqueKeysWithValues: ExportRegistry.sqlite.compactMap { spec in
        spec.table.map { ($0, spec) }
    })
    for (table, columns) in schema {
        let spec = try #require(byTable[table], "table \(table) is not exported")
        let exported = Set(spec.columns.map(\.sql))
        for column in columns {
            #expect(exported.contains(column), "\(table).\(column) is not in the export registry")
        }
    }
}

// MARK: Whole export

private func seededDatabase() async throws -> AppDatabase {
    let db = try AppDatabase.inMemory()
    let squat = Exercise(id: "hasaneyldrm:0043", name: "Barbell Full Squat, \"ATG\"", equipment: .barbell,
                         primaryMuscles: [.quads], secondaryMuscles: [.glutes], source: "hasaneyldrm")
    try await db.writer.write { try squat.insert($0) }
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    try await db.addSet(to: try #require(try await db.activeWorkout()).entries[0].item.id)
    for (index, set) in try #require(try await db.activeWorkout()).entries[0].sets.enumerated() {
        var edited = set
        edited.weightKg = 100
        edited.reps = 5
        edited.notes = index == 0 ? "felt heavy,\nback ok" : nil
        try await db.updateSet(edited)
        if index == 0 { try await db.completeSet(id: set.id, at: t0.addingTimeInterval(60)) }
    }
    _ = try await db.finishWorkout(sessionID: session.id, at: t0.addingTimeInterval(1800))
    _ = try await db.saveWorkoutAsRoutine(sessionID: session.id, name: "Legs")
    return db
}

@Test func exportWritesEveryFileReadmeManifestAndZip() async throws {
    let db = try await seededDatabase()
    let parent = tempFolder()
    defer { try? FileManager.default.removeItem(at: parent) }
    let package = try ExportPackage(in: parent, format: .csv, range: ExportPreset.all.range(now: t0.addingTimeInterval(3600)),
                                    timeZone: kolkata, now: t0.addingTimeInterval(3600))
    for spec in ExportRegistry.sqlite { try db.exportSQLite(spec, into: package) }
    let zip = try package.finish(appVersion: "1.0 (1)", currentAlgoVersion: 1,
                                 algoVersionsInExport: try db.algoVersionsInUse())

    let rows = Dictionary(uniqueKeysWithValues: package.datasets.map { ($0.spec.id, $0.rows) })
    #expect(rows["sets_with_exercise"] == 1 && rows["set_log"] == 1)       // unticked set dropped at finish
    #expect(rows["workout_session"] == 1 && rows["routine"] == 1 && rows["exercise"] == 1)

    let joined = parseCSV(try String(contentsOf: package.folder.appending(path: "sets_with_exercise.csv"), encoding: .utf8))
    let header = joined[0], values = joined[1]
    func value(_ column: String) -> String { values[header.firstIndex(of: column)!] }
    #expect(value("exercise_name") == "Barbell Full Squat, \"ATG\"")
    #expect(value("primary_muscles") == "quads" && value("secondary_muscles") == "glutes")
    #expect(value("weight_kg") == "100" && value("reps") == "5" && value("volume_kg") == "500")
    #expect(value("completed") == "true" && value("started_at") == "" && value("notes") == "felt heavy,\nback ok")
    #expect(value("ended_at").hasSuffix("+05:30") && value("session_date").count == 10)

    let manifest = try #require(try JSONSerialization.jsonObject(
        with: Data(contentsOf: package.folder.appending(path: "manifest.json"))) as? [String: Any])
    #expect(manifest["time_zone"] as? String == "Asia/Kolkata" && manifest["utc_offset"] as? String == "+05:30")
    #expect((manifest["datasets"] as? [[String: Any]])?.count == ExportRegistry.sqlite.count)
    let computed = try #require(manifest["computed_fields"] as? [String: Any])
    #expect(computed["current_algo_version"] as? Int == 1 && computed["daily_metrics"] != nil)

    let readme = try String(contentsOf: package.folder.appending(path: "README.md"), encoding: .utf8)
    #expect(readme.contains("| `volume_kg` | real | kg |"))
    let size = try FileManager.default.attributesOfItem(atPath: zip.path(percentEncoded: false))[.size] as? Int
    #expect(zip.pathExtension == "zip" && (size ?? 0) > 500)
}

@Test func dateRangeFiltersActivityButNotReferenceData() async throws {
    let db = try await seededDatabase()
    let parent = tempFolder()
    defer { try? FileManager.default.removeItem(at: parent) }
    // Last 7 days, 30 days after the workout: the workout is out of range, the library is not.
    let package = try ExportPackage(in: parent, format: .json, range: ExportPreset.week.range(now: t0.addingTimeInterval(30 * 86_400)),
                                    timeZone: utc, now: t0)
    for spec in ExportRegistry.sqlite { try db.exportSQLite(spec, into: package) }
    let rows = Dictionary(uniqueKeysWithValues: package.datasets.map { ($0.spec.id, $0.rows) })
    #expect(rows["sets_with_exercise"] == 0 && rows["workout_session"] == 0 && rows["set_log"] == 0)
    #expect(rows["exercise"] == 1 && rows["routine"] == 1 && rows["routine_item"] == 1)
}

@Test func presetsCoverTheRightSpan() {
    let now = t0
    #expect(ExportPreset.week.range(now: now).start == now.addingTimeInterval(-7 * 86_400))
    #expect(ExportPreset.year.range(now: now).start == now.addingTimeInterval(-365 * 86_400))
    #expect(ExportPreset.all.range(now: now).start == nil)
}
