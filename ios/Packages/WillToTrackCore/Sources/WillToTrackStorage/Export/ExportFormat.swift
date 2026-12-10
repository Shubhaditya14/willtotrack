import Foundation

/// One cell of an exported row.
public enum ExportValue: Sendable, Equatable {
    case null
    case int(Int)
    case double(Double)
    case bool(Bool)
    case string(String)
    /// Rendered as ISO-8601 with the export's UTC offset.
    case timestamp(Date)
    /// A local calendar date, "YYYY-MM-DD".
    case date(String)
    /// CSV: joined with " | "; JSON: an array.
    case list([String])
}

public enum ExportFormat: String, CaseIterable, Sendable {
    case csv, json

    public var fileExtension: String { rawValue }
}

/// RFC 4180 CSV and ordered JSON encoding of `ExportValue`s.
public struct ExportEncoder: Sendable {
    public let timeZone: TimeZone
    private let iso: Date.ISO8601FormatStyle

    public init(timeZone: TimeZone) {
        self.timeZone = timeZone
        // Explicit colon in the offset (RFC 3339 "+05:30"); the default style prints "+0530".
        iso = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
            .dateSeparator(.dash).dateTimeSeparator(.standard)
            .time(includingFractionalSeconds: true).timeSeparator(.colon)
            .timeZone(separator: .colon)
    }

    /// "2026-12-10T18:30:05.120+05:30".
    public func timestamp(_ date: Date) -> String {
        date.formatted(iso)
    }

    // MARK: CSV

    /// Fields with a comma, quote, CR or LF are quoted; quotes are doubled (RFC 4180).
    public static func csvField(_ text: String) -> String {
        // Check scalars: Swift treats "\r\n" as one Character, which equals neither "\r" nor "\n".
        guard text.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
            return text
        }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public func csvText(_ value: ExportValue) -> String {
        switch value {
        case .null: ""
        case .int(let int): String(int)
        case .double(let double): Self.number(double)
        case .bool(let bool): bool ? "true" : "false"
        case .string(let string): string
        case .timestamp(let date): timestamp(date)
        case .date(let date): date
        case .list(let items): items.joined(separator: " | ")
        }
    }

    public func csvRow(_ values: [ExportValue]) -> String {
        values.map { Self.csvField(csvText($0)) }.joined(separator: ",") + "\r\n"
    }

    public static func csvHeader(_ names: [String]) -> String {
        names.map(csvField).joined(separator: ",") + "\r\n"
    }

    // MARK: JSON

    /// One object with keys in column order.
    public func jsonObject(names: [String], values: [ExportValue]) -> String {
        "{" + zip(names, values).map { Self.jsonString($0) + ":" + json($1) }.joined(separator: ",") + "}"
    }

    public func json(_ value: ExportValue) -> String {
        switch value {
        case .null: "null"
        case .int(let int): String(int)
        case .double(let double): double.isFinite ? Self.number(double) : "null"
        case .bool(let bool): bool ? "true" : "false"
        case .string(let string): Self.jsonString(string)
        case .timestamp(let date): Self.jsonString(timestamp(date))
        case .date(let date): Self.jsonString(date)
        case .list(let items): "[" + items.map(Self.jsonString).joined(separator: ",") + "]"
        }
    }

    public static func jsonString(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    /// Shortest round-tripping decimal ("62.5", "60", "0.1").
    static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return "\(value)"
    }
}

/// Streams one dataset to a file: CSV (header + rows) or a JSON array of objects.
/// Buffers ~64 KB at a time so a year of heart rate never sits in memory.
public final class DatasetFileWriter {
    public let url: URL
    public private(set) var rowCount = 0
    private let names: [String]
    private let format: ExportFormat
    private let encoder: ExportEncoder
    private let handle: FileHandle
    private var buffer = ""

    public init(url: URL, columns: [String], format: ExportFormat, encoder: ExportEncoder) throws {
        self.url = url
        self.names = columns
        self.format = format
        self.encoder = encoder
        guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        buffer = format == .csv ? ExportEncoder.csvHeader(columns) : "["
    }

    public func write(_ values: [ExportValue]) throws {
        precondition(values.count == names.count, "row has \(values.count) values for \(names.count) columns")
        switch format {
        case .csv:
            buffer += encoder.csvRow(values)
        case .json:
            buffer += (rowCount == 0 ? "\n" : ",\n") + encoder.jsonObject(names: names, values: values)
        }
        rowCount += 1
        if buffer.utf8.count > 64_000 { try flush() }
    }

    /// Writes the rest and closes the file; returns the number of rows.
    @discardableResult
    public func finish() throws -> Int {
        if format == .json { buffer += rowCount == 0 ? "]\n" : "\n]\n" }
        try flush()
        try handle.close()
        return rowCount
    }

    private func flush() throws {
        try handle.write(contentsOf: Data(buffer.utf8))
        buffer = ""
    }
}
