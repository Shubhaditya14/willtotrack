import Foundation
import HealthKit
import WillToTrackModels

/// HealthKit-backed `HealthDataSource`. The only file in the project that imports HealthKit;
/// everything else sees plain `HealthSample` / `SleepNight` values.
nonisolated struct HealthKitDataSource: HealthDataSource {
    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Every type in docs/DATA_MODEL.md "HealthKit (read)", plus date of birth and biological
    /// sex (HRmax and TRIMP constants, Phase 5), so one permission sheet covers everything.
    static var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .heartRate, .restingHeartRate, .heartRateVariabilitySDNN, .heartRateRecoveryOneMinute,
            .vo2Max, .walkingHeartRateAverage, .respiratoryRate, .oxygenSaturation, .stepCount,
            .activeEnergyBurned, .bodyMass, .dietaryCaffeine, .dietaryWater,
            .numberOfAlcoholicBeverages,
        ]
        var types = Set<HKObjectType>(quantities.map { HKQuantityType($0) })
        types.formUnion([HKCategoryType(.sleepAnalysis), HKCategoryType(.mindfulSession)])
        types.formUnion([HKObjectType.workoutType(), HKSeriesType.heartbeat(),
                         HKSeriesType.workoutRoute()])
        types.formUnion([HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)])
        return types
    }

    func authorizationRequest() async throws -> HealthAuthorizationRequest {
        switch try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes) {
        case .shouldRequest: .shouldRequest
        case .unnecessary: .alreadyRequested
        default: .unknown
        }
    }

    func requestReadAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    func latestRestingHeartRate() async throws -> HealthSample? {
        try await latest(.restingHeartRate, unit: .count().unitDivided(by: .minute()), label: "bpm")
    }

    func latestHeartRateVariability() async throws -> HealthSample? {
        try await latest(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), label: "ms")
    }

    func latestVO2Max() async throws -> HealthSample? {
        try await latest(.vo2Max, unit: HKUnit(from: "ml/kg*min"), label: "mL/kg/min")
    }

    /// Apple Watch sleep stages from the 48 h before noon today, grouped into sessions.
    func lastNightSleep(now: Date) async throws -> SleepNight? {
        let calendar = Calendar.current
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) else {
            return nil
        }
        let window = HKQuery.predicateForSamples(
            withStart: noon.addingTimeInterval(-48 * 3600), end: noon, options: [])
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: window)],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let segments = try await query.result(for: store).compactMap { sample -> SleepSegment? in
            // Apple Watch only (like research watch_only): skips iPhone "In Bed" schedules.
            guard sample.sourceRevision.productType?.hasPrefix("Watch") == true,
                  let stage = Self.stage(sample.value)
            else { return nil }
            return SleepSegment(start: sample.startDate, end: sample.endDate, stage: stage,
                                source: Self.sourceName(sample))
        }
        return SleepNight.lastNight(from: segments, now: now, calendar: calendar)
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit,
                        label: String) async throws -> HealthSample? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1)
        guard let sample = try await query.result(for: store).first else { return nil }
        return HealthSample(date: sample.endDate, value: sample.quantity.doubleValue(for: unit),
                            unit: label, source: Self.sourceName(sample))
    }

    /// "Apple Watch" when HealthKit knows the device, otherwise the app or device name.
    private static func sourceName(_ sample: HKSample) -> String {
        sample.device?.name ?? sample.sourceRevision.source.name
    }

    private static func stage(_ value: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .asleepCore: .core
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .asleepUnspecified: .unspecified
        case .awake: .awake
        default: nil   // inBed
        }
    }
}
