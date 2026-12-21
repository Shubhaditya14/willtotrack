import Foundation
import HealthKit
import WillToTrackAlgorithms
import WillToTrackModels
import WorkoutKit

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
            .distanceWalkingRunning, .distanceCycling, .distanceRowing,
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

    func latestBodyMassKg() async throws -> Double? {
        try await latest(.bodyMass, unit: .gramUnit(with: .kilo), label: "kg")?.value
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

    // MARK: Journal

    func dayTotals(day: String) async throws -> HealthDayTotals {
        guard let interval = JournalDay.interval(day) else { return HealthDayTotals() }
        let window = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end,
                                                 options: .strictStartDate)
        let caffeine = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.dietaryCaffeine), predicate: window)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1).result(for: store)
        let mindful = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.mindfulSession), predicate: window)],
            sortDescriptors: []).result(for: store)
        return HealthDayTotals(
            lastCaffeine: caffeine.first?.endDate,
            alcoholDrinks: try await sum(.numberOfAlcoholicBeverages, .count(), window),
            waterML: try await sum(.dietaryWater, .literUnit(with: .milli), window),
            mindfulMinutes: mindful.isEmpty ? nil
                : mindful.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } / 60)
    }

    /// Per wake-day: Apple Watch sleep (longest session ending that morning; 3 h gap rule),
    /// mean HRV SDNN during that session, and the day's resting HR.
    func dailyOutcomes(from start: Date, to end: Date) async throws -> [DailyOutcome] {
        let window = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-86_400), end: end, options: [])
        let sleepSamples = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: window)],
            sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        let segments = sleepSamples.compactMap { sample -> SleepSegment? in
            guard sample.sourceRevision.productType?.hasPrefix("Watch") == true,
                  let stage = Self.stage(sample.value) else { return nil }
            return SleepSegment(start: sample.startDate, end: sample.endDate, stage: stage, source: "")
        }
        var nights: [String: SleepNight] = [:]
        for night in SleepNight.sessions(from: segments) where night.asleep > 0 {
            let day = JournalDay.string(night.end)
            if (nights[day]?.asleep ?? 0) < night.asleep { nights[day] = night }
        }
        let hrv = try await quantities(.heartRateVariabilitySDNN, .secondUnit(with: .milli), window)
        let rhr = try await quantities(.restingHeartRate, .count().unitDivided(by: .minute()), window)
        var rhrByDay: [String: [Double]] = [:]
        for (date, value) in rhr { rhrByDay[JournalDay.string(date), default: []].append(value) }

        return Set(nights.keys).union(rhrByDay.keys).sorted().map { day in
            let night = nights[day]
            let hrvValues = night.map { n in hrv.filter { $0.0 >= n.start && $0.0 <= n.end }.map(\.1) } ?? []
            return DailyOutcome(
                day: day,
                hrvMs: hrvValues.isEmpty ? nil : hrvValues.reduce(0, +) / Double(hrvValues.count),
                hrvLnMean: hrvValues.isEmpty ? nil : hrvValues.map { Foundation.log($0) }.reduce(0, +) / Double(hrvValues.count),
                rhrBpm: rhrByDay[day].map { $0.reduce(0, +) / Double($0.count) },
                sleepMinutes: night.map { $0.asleep / 60 },
                deepSleepMinutes: night.map { ($0.stages[.deep] ?? 0) / 60 })
        }
    }

    // MARK: Set cost (Phase 6)

    func workouts(overlapping interval: DateInterval) async throws -> [HealthWorkoutSummary] {
        let window = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: [])
        let strength: Set<HKWorkoutActivityType> = [.traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining]
        return try await HKSampleQueryDescriptor(predicates: [.workout(window)], sortDescriptors: [SortDescriptor(\.startDate)])
            .result(for: store).map { workout in
                HealthWorkoutSummary(uuid: workout.uuid.uuidString, start: workout.startDate, end: workout.endDate,
                                     activity: HealthKitExporter.activityName(workout.workoutActivityType),
                                     isStrength: strength.contains(workout.workoutActivityType),
                                     source: workout.sourceRevision.source.name,
                                     externalID: workout.metadata?[HKMetadataKeyExternalUUID] as? String)
            }
    }

    // MARK: Cardio analysis (Phase 7)

    func workoutDetail(uuid: String) async throws -> HealthWorkoutDetail? {
        guard let id = UUID(uuidString: uuid),
              let workout = try await HKSampleQueryDescriptor(
                predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: [], limit: 1)
                .result(for: store).first else { return nil }
        let strength: Set<HKWorkoutActivityType> = [.traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining]
        let summary = HealthWorkoutSummary(uuid: uuid, start: workout.startDate, end: workout.endDate,
                                           activity: HealthKitExporter.activityName(workout.workoutActivityType),
                                           isStrength: strength.contains(workout.workoutActivityType),
                                           source: workout.sourceRevision.source.name)
        // Pause → resume pairs (manual and auto-pause).
        var pauses: [DateInterval] = [], pausedAt: Date?
        for event in (workout.workoutEvents ?? []).sorted(by: { $0.dateInterval.start < $1.dateInterval.start }) {
            switch event.type {
            case .pause, .motionPaused:
                if pausedAt == nil { pausedAt = event.dateInterval.start }
            case .resume, .motionResumed:
                if let p = pausedAt { pauses.append(DateInterval(start: p, end: max(p, event.dateInterval.start))) }
                pausedAt = nil
            default:
                break
            }
        }
        if let p = pausedAt, p < workout.endDate { pauses.append(DateInterval(start: p, end: workout.endDate)) }

        var distance: [HealthWorkoutDetail.DistanceSample] = [], total: Double?
        if let type = Self.distanceType(workout.workoutActivityType) {
            distance = try await HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForObjects(from: workout))],
                sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
                .map { .init(start: $0.startDate, end: $0.endDate, meters: $0.quantity.doubleValue(for: .meter())) }
            total = workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .meter())
        }

        var plan: CardioPlan?, planID: String?, planName: String?
        if let p = try? await workout.workoutPlan {
            planID = p.id.uuidString
            if let mapped = CardioWorkoutKit.cardioPlan(from: p) {
                plan = mapped.plan
                planName = mapped.name
            }
        }
        let hrr = try await quantities(.heartRateRecoveryOneMinute, .count().unitDivided(by: .minute()),
                                       HKQuery.predicateForSamples(withStart: workout.endDate.addingTimeInterval(-300),
                                                                   end: workout.endDate.addingTimeInterval(1800), options: []))
            .first?.1
        return HealthWorkoutDetail(summary: summary, pauses: pauses, distance: distance, totalDistanceM: total,
                                   plan: plan, planID: planID, planName: planName, appleHRR60: hrr)
    }

    private static func distanceType(_ type: HKWorkoutActivityType) -> HKQuantityType? {
        switch type {
        case .running, .walking, .hiking: HKQuantityType(.distanceWalkingRunning)
        case .cycling: HKQuantityType(.distanceCycling)
        case .rowing: HKQuantityType(.distanceRowing)
        default: nil
        }
    }

    func heartRate(from start: Date, to end: Date) async throws -> [HeartRatePoint] {
        try await quantities(.heartRate, .count().unitDivided(by: .minute()),
                             HKQuery.predicateForSamples(withStart: start, end: end, options: []))
            .map { HeartRatePoint(date: $0.0, bpm: $0.1) }
    }

    func restingHeartRateMedian(days: Int, endingAt date: Date) async throws -> Double? {
        let values = try await quantities(.restingHeartRate, .count().unitDivided(by: .minute()),
                                          HKQuery.predicateForSamples(withStart: date.addingTimeInterval(-Double(days) * 86_400),
                                                                      end: date, options: []))
            .map(\.1).sorted()
        guard !values.isEmpty else { return nil }
        let mid = values.count / 2
        return values.count % 2 == 1 ? values[mid] : (values[mid - 1] + values[mid]) / 2
    }

    func observedHRMax(days: Int, endingAt date: Date) async throws -> Double? {
        let all = try await workouts(overlapping: DateInterval(start: date.addingTimeInterval(-Double(days) * 86_400), end: date))
        var best: Double?
        for workout in all {
            let hr = try await heartRate(from: workout.start, to: workout.end).map(\.bpm)
            if let value = HeartRateMetrics.observedHRMax(hr) { best = max(best ?? value, value) }
        }
        return best
    }

    func vo2MaxSamples(from start: Date) async throws -> [HealthSample] {
        try await quantities(.vo2Max, HKUnit(from: "ml/kg*min"),
                             HKQuery.predicateForSamples(withStart: start, end: Date(), options: []))
            .map { HealthSample(date: $0.0, value: $0.1, unit: "mL/kg/min", source: "Apple Watch") }
    }

    func profile() async -> HealthProfile {
        let sex: String? = switch (try? store.biologicalSex())?.biologicalSex {
        case .male: "male"
        case .female: "female"
        default: nil
        }
        return HealthProfile(sex: sex, dateOfBirth: try? store.dateOfBirthComponents())
    }

    private func sum(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ window: NSPredicate) async throws -> Double? {
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: window), options: .cumulativeSum)
        return try await query.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    private func quantities(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit,
                            _ window: NSPredicate) async throws -> [(Date, Double)] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: window)],
            sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
            .map { ($0.startDate, $0.quantity.doubleValue(for: unit)) }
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
