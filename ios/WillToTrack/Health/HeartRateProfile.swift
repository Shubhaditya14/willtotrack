import Foundation
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// HRmax and sex for %HRR / TRIMP (ALGORITHMS.md shared inputs), shared by cardio cost and the
/// daily pipeline. HRmax = observed (spike-filtered, last 365 days, cached a week) else Tanaka.
nonisolated enum HeartRateProfile {
    static func hrMax(database: AppDatabase, health: any HealthDataSource,
                      at date: Date) async throws -> (value: Double, source: String)? {
        let checked = try await database.profileValue("hr_max_checked").flatMap(Double.init)
        var observed = try await database.profileValue("hr_max_observed").flatMap(Double.init)
        if checked == nil || Date().timeIntervalSince1970 - (checked ?? 0) > 7 * 86_400 {
            observed = try await health.observedHRMax(days: 365, endingAt: Date())
            try await database.setProfileValue("hr_max_observed", observed.map { String($0) })
            try await database.setProfileValue("hr_max_checked", String(Date().timeIntervalSince1970))
        }
        if let observed { return (observed, "observed") }
        let storedDay = try await database.profileValue("birth_date")
        let stored = storedDay.flatMap { JournalDay.interval($0) }?.start
        let healthBirth = await health.profile().dateOfBirth.flatMap { Calendar.current.date(from: $0) }
        guard let birth = stored ?? healthBirth else { return nil }
        return (HeartRateMetrics.hrMaxTanaka(ageYears: date.timeIntervalSince(birth) / (365.25 * 86_400)), "tanaka")
    }

    static func sex(database: AppDatabase, health: any HealthDataSource) async throws -> HeartRateMetrics.Sex? {
        if let stored = try await database.profileValue("sex") { return HeartRateMetrics.Sex(rawValue: stored) }
        let value = await health.profile().sex
        return value.flatMap(HeartRateMetrics.Sex.init(rawValue:))
    }
}
