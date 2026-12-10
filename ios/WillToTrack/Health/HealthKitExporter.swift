import Foundation
import HealthKit
import WillToTrackStorage

/// Writes the Apple Health datasets of the export registry. Samples are fetched with anchored
/// queries in batches of `batchSize` and written straight to disk, so a year of heart rate never
/// sits in memory; cancellation is checked between batches.
nonisolated struct HealthKitExporter {
    static let batchSize = 2_000
    private let store = HKHealthStore()

    /// Writes one dataset into the package; `onRows` reports rows written so far.
    func export(_ spec: ExportDatasetSpec, into package: ExportPackage,
                onRows: (Int) -> Void) async throws {
        let file = try package.writer(for: spec)
        let window = package.range.start.map {
            HKQuery.predicateForSamples(withStart: $0, end: package.range.end, options: [])
        }
        if let (id, unit, scale) = Self.quantity(spec.id) {
            try await forEachBatch(.quantitySample(type: HKQuantityType(id), predicate: window), onRows) { sample in
                try file.write([.string(sample.uuid.uuidString), .timestamp(sample.startDate),
                                .timestamp(sample.endDate),
                                .double(sample.quantity.doubleValue(for: unit) * scale),
                                .string(sample.sourceRevision.source.name), Self.device(sample)])
            }
        } else {
            switch spec.id {
            case "health_sleep":
                try await forEachBatch(.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: window), onRows) { sample in
                    try file.write([.string(sample.uuid.uuidString), .timestamp(sample.startDate),
                                    .timestamp(sample.endDate),
                                    .double(sample.endDate.timeIntervalSince(sample.startDate)),
                                    .string(Self.sleepStage(sample.value)),
                                    .string(sample.sourceRevision.source.name), Self.device(sample)])
                }
            case "health_mindful":
                try await forEachBatch(.categorySample(type: HKCategoryType(.mindfulSession), predicate: window), onRows) { sample in
                    try file.write([.string(sample.uuid.uuidString), .timestamp(sample.startDate),
                                    .timestamp(sample.endDate),
                                    .double(sample.endDate.timeIntervalSince(sample.startDate)),
                                    .string(sample.sourceRevision.source.name)])
                }
            case "health_workouts":
                try await forEachBatch(.workout(window), onRows) { workout in
                    try file.write(Self.workoutRow(workout))
                }
            case "health_profile":
                try file.write(profileRow())
                onRows(1)
            default:
                break
            }
        }
        package.record(spec, rows: try file.finish())
    }

    private func forEachBatch<Sample: HKSample>(
        _ predicate: HKSamplePredicate<Sample>, _ onRows: (Int) -> Void,
        _ write: (Sample) throws -> Void
    ) async throws {
        var anchor: HKQueryAnchor?
        var rows = 0
        while true {
            try Task.checkCancellation()
            let query = HKAnchoredObjectQueryDescriptor(predicates: [predicate], anchor: anchor,
                                                        limit: Self.batchSize)
            let result = try await query.result(for: store)
            for sample in result.addedSamples { try write(sample) }
            rows += result.addedSamples.count
            anchor = result.newAnchor
            onRows(rows)
            if result.addedSamples.count < Self.batchSize { break }
        }
    }

    private func profileRow() -> [ExportValue] {
        let birth = (try? store.dateOfBirthComponents()).flatMap { c -> ExportValue? in
            guard let y = c.year, let m = c.month, let d = c.day else { return nil }
            return .date(String(format: "%04d-%02d-%02d", y, m, d))
        } ?? .null
        let sex: ExportValue = switch (try? store.biologicalSex())?.biologicalSex {
        case .female: .string("female")
        case .male: .string("male")
        case .other: .string("other")
        case .notSet: .string("not_set")
        default: .null
        }
        return [birth, sex]
    }

    // MARK: Mapping

    /// Dataset id → HealthKit type, unit, and scale (fractions → %).
    static func quantity(_ id: String) -> (HKQuantityTypeIdentifier, HKUnit, Double)? {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        return switch id {
        case "health_heart_rate": (.heartRate, bpm, 1)
        case "health_resting_heart_rate": (.restingHeartRate, bpm, 1)
        case "health_hrv_sdnn": (.heartRateVariabilitySDNN, .secondUnit(with: .milli), 1)
        case "health_hr_recovery": (.heartRateRecoveryOneMinute, bpm, 1)
        case "health_vo2max": (.vo2Max, HKUnit(from: "ml/kg*min"), 1)
        case "health_walking_heart_rate": (.walkingHeartRateAverage, bpm, 1)
        case "health_respiratory_rate": (.respiratoryRate, bpm, 1)
        case "health_oxygen_saturation": (.oxygenSaturation, .percent(), 100)
        case "health_steps": (.stepCount, .count(), 1)
        case "health_active_energy": (.activeEnergyBurned, .kilocalorie(), 1)
        case "health_body_mass": (.bodyMass, .gramUnit(with: .kilo), 1)
        case "health_caffeine": (.dietaryCaffeine, .gramUnit(with: .milli), 1)
        case "health_water": (.dietaryWater, .literUnit(with: .milli), 1)
        case "health_alcohol": (.numberOfAlcoholicBeverages, .count(), 1)
        default: nil
        }
    }

    private static func device(_ sample: HKSample) -> ExportValue {
        sample.device?.name.map(ExportValue.string) ?? .null
    }

    static func sleepStage(_ value: Int) -> String {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: "in_bed"
        case .asleepUnspecified: "asleep_unspecified"
        case .awake: "awake"
        case .asleepCore: "asleep_core"
        case .asleepDeep: "asleep_deep"
        case .asleepREM: "asleep_rem"
        default: "code_\(value)"
        }
    }

    private static func workoutRow(_ workout: HKWorkout) -> [ExportValue] {
        func sum(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Double? {
            workout.statistics(for: HKQuantityType(id))?.sumQuantity()?.doubleValue(for: unit)
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let heart = workout.statistics(for: HKQuantityType(.heartRate))
        let distance = sum(.distanceWalkingRunning, .meter()) ?? sum(.distanceCycling, .meter())
            ?? sum(.distanceSwimming, .meter())
        func number(_ value: Double?) -> ExportValue { value.map(ExportValue.double) ?? .null }
        return [.string(workout.uuid.uuidString), .timestamp(workout.startDate), .timestamp(workout.endDate),
                .double(workout.duration), .string(activityName(workout.workoutActivityType)),
                .int(Int(workout.workoutActivityType.rawValue)),
                number(sum(.activeEnergyBurned, .kilocalorie())), number(distance),
                number(heart?.averageQuantity()?.doubleValue(for: bpm)),
                number(heart?.maximumQuantity()?.doubleValue(for: bpm)),
                .string(workout.sourceRevision.source.name), device(workout)]
    }

    static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining: "traditional_strength_training"
        case .functionalStrengthTraining: "functional_strength_training"
        case .coreTraining: "core_training"
        case .highIntensityIntervalTraining: "hiit"
        case .running: "running"
        case .walking: "walking"
        case .hiking: "hiking"
        case .cycling: "cycling"
        case .swimming: "swimming"
        case .rowing: "rowing"
        case .elliptical: "elliptical"
        case .stairClimbing: "stair_climbing"
        case .stairs: "stairs"
        case .jumpRope: "jump_rope"
        case .mixedCardio: "mixed_cardio"
        case .crossTraining: "cross_training"
        case .yoga: "yoga"
        case .pilates: "pilates"
        case .flexibility: "flexibility"
        case .cooldown: "cooldown"
        case .preparationAndRecovery: "preparation_and_recovery"
        case .mindAndBody: "mind_and_body"
        case .boxing: "boxing"
        case .martialArts: "martial_arts"
        case .soccer: "soccer"
        case .basketball: "basketball"
        case .tennis: "tennis"
        case .badminton: "badminton"
        case .cricket: "cricket"
        case .other: "other"
        default: "code_\(type.rawValue)"
        }
    }
}
