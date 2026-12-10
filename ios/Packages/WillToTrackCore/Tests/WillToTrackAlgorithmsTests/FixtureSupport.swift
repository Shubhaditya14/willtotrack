import Foundation
import Testing

/// research/fixtures/<name>.json, written by `uv run write-fixtures` (synthetic inputs only).
enum Fixture {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "research/fixtures")

    /// Value cases of one function (cases that expect an error are covered by Swift's types or
    /// preconditions and skipped here).
    static func cases(_ file: String, _ function: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: folder.appending(path: "\(file).json"))
        let doc = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let functions = try #require(doc["functions"] as? [String: Any])
        return try #require(functions[function] as? [[String: Any]]).filter { $0["expect_error"] == nil }
    }

    static func doubles(_ value: Any?) -> [Double] {
        (value as? [NSNumber])?.map(\.doubleValue) ?? []
    }

    static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    /// |a − b| ≤ 1e-9 + 1e-9·|b|; nil only matches nil.
    static func close(_ a: Double?, _ b: Any?) -> Bool {
        let expected = double(b)
        guard let a, let expected else { return a == nil && expected == nil }
        return abs(a - expected) <= 1e-9 + 1e-9 * abs(expected)
    }
}
