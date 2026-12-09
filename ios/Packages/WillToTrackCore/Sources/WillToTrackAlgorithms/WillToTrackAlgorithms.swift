/// Pure functions only: numbers and timestamps in, numbers out.
/// No HealthKit, SwiftUI or database imports — keeps everything testable with `swift test`.
public enum WillToTrackAlgorithms {
    /// Must equal ALGO_VERSION in research/src/willtotrack_research/metrics/__init__.py.
    public static func algoVersion() -> Int { 1 }
}
