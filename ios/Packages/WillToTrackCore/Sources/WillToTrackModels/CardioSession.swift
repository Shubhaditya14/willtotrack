import Foundation

/// Analysis of one Apple Health cardio workout (cardio_session row) — computed, display-only:
/// it never adds to daily strain (that comes from workout_load).
public struct CardioSession: Codable, Hashable, Identifiable, Sendable {
    /// Apple Health workout UUID.
    public var id: String
    public var templateID: String?
    public var planName: String?
    public var start: Date
    public var end: Date
    public var activity: String
    /// Active seconds (pauses excluded).
    public var durationS: Double
    public var distanceM: Double?
    public var avgHR: Double?
    public var maxHR: Double?
    public var hrRestBPM: Double?
    public var hrMaxBPM: Double?
    /// "karvonen" or "custom".
    public var zoneSource: String?
    public var zone1BPM: Double?
    public var zone2BPM: Double?
    public var zone3BPM: Double?
    public var zone4BPM: Double?
    public var zone5BPM: Double?
    public var belowZoneS: Double
    public var zone1S: Double
    public var zone2S: Double
    public var zone3S: Double
    public var zone4S: Double
    public var zone5S: Double
    public var banisterTrimp: Double?
    public var edwardsTrimp: Double?
    public var hrCoverage: Double?
    public var hrr60: Double?
    /// "apple" (Cardio Recovery) or "samples" (§6 hrr60).
    public var hrr60Source: String?
    /// "plan" (steps rebuilt from the plan) or "none" (not a planned workout).
    public var alignment: String
    public var computedAt: Date
    public var algoVersion: Int

    public init(id: String, templateID: String? = nil, planName: String? = nil, start: Date, end: Date,
                activity: String, durationS: Double, distanceM: Double? = nil, avgHR: Double? = nil,
                maxHR: Double? = nil, hrRestBPM: Double? = nil, hrMaxBPM: Double? = nil, zoneSource: String? = nil,
                zoneLowerBPM: [Double]? = nil, zoneSeconds: [Double] = Array(repeating: 0, count: 6),
                banisterTrimp: Double? = nil, edwardsTrimp: Double? = nil, hrCoverage: Double? = nil,
                hrr60: Double? = nil, hrr60Source: String? = nil, alignment: String = "none",
                computedAt: Date = Date(), algoVersion: Int = 1) {
        self.id = id
        self.templateID = templateID
        self.planName = planName
        self.start = start
        self.end = end
        self.activity = activity
        self.durationS = durationS
        self.distanceM = distanceM
        self.avgHR = avgHR
        self.maxHR = maxHR
        self.hrRestBPM = hrRestBPM
        self.hrMaxBPM = hrMaxBPM
        self.zoneSource = zoneSource
        let z = zoneLowerBPM ?? []
        zone1BPM = z.count == 5 ? z[0] : nil
        zone2BPM = z.count == 5 ? z[1] : nil
        zone3BPM = z.count == 5 ? z[2] : nil
        zone4BPM = z.count == 5 ? z[3] : nil
        zone5BPM = z.count == 5 ? z[4] : nil
        let s = zoneSeconds.count == 6 ? zoneSeconds : Array(repeating: 0, count: 6)
        (belowZoneS, zone1S, zone2S, zone3S, zone4S, zone5S) = (s[0], s[1], s[2], s[3], s[4], s[5])
        self.banisterTrimp = banisterTrimp
        self.edwardsTrimp = edwardsTrimp
        self.hrCoverage = hrCoverage
        self.hrr60 = hrr60
        self.hrr60Source = hrr60Source
        self.alignment = alignment
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }

    /// [below zone 1, zone 1 … zone 5] seconds.
    public var zoneSeconds: [Double] { [belowZoneS, zone1S, zone2S, zone3S, zone4S, zone5S] }

    public var zoneLowerBPM: [Double]? {
        guard let a = zone1BPM, let b = zone2BPM, let c = zone3BPM, let d = zone4BPM, let e = zone5BPM else { return nil }
        return [a, b, c, d, e]
    }

    public enum CodingKeys: String, CodingKey {
        case id, start, end, activity, alignment
        case templateID = "template_id"
        case planName = "plan_name"
        case durationS = "duration_s"
        case distanceM = "distance_m"
        case avgHR = "avg_hr"
        case maxHR = "max_hr"
        case hrRestBPM = "hr_rest_bpm"
        case hrMaxBPM = "hr_max_bpm"
        case zoneSource = "zone_source"
        case zone1BPM = "zone1_bpm"
        case zone2BPM = "zone2_bpm"
        case zone3BPM = "zone3_bpm"
        case zone4BPM = "zone4_bpm"
        case zone5BPM = "zone5_bpm"
        case belowZoneS = "below_zone_s"
        case zone1S = "zone1_s"
        case zone2S = "zone2_s"
        case zone3S = "zone3_s"
        case zone4S = "zone4_s"
        case zone5S = "zone5_s"
        case banisterTrimp = "banister_trimp"
        case edwardsTrimp = "edwards_trimp"
        case hrCoverage = "hr_coverage"
        case hrr60
        case hrr60Source = "hrr60_source"
        case computedAt = "computed_at"
        case algoVersion = "algo_version"
    }
}

/// One planned step of an analysed workout (cardio_step row).
public struct CardioStepResult: Codable, Hashable, Sendable {
    public var sessionID: String
    public var position: Int
    public var kind: String
    public var block: Int?
    public var iteration: Int?
    /// e.g. "time 240 s", "distance 1000 m", "open".
    public var goal: String
    /// e.g. "hr 171–181 bpm", "pace 270–300 s/km", nil.
    public var target: String?
    public var startS: Double?
    public var endS: Double?
    public var meanHR: Double?
    public var inFraction: Double?
    public var belowFraction: Double?
    public var aboveFraction: Double?
    public var distanceM: Double?
    public var paceSPerKm: Double?
    public var hit: Bool?

    public init(sessionID: String, position: Int, kind: String, block: Int?, iteration: Int?, goal: String,
                target: String?, startS: Double?, endS: Double?, meanHR: Double? = nil, inFraction: Double? = nil,
                belowFraction: Double? = nil, aboveFraction: Double? = nil, distanceM: Double? = nil,
                paceSPerKm: Double? = nil, hit: Bool? = nil) {
        self.sessionID = sessionID
        self.position = position
        self.kind = kind
        self.block = block
        self.iteration = iteration
        self.goal = goal
        self.target = target
        self.startS = startS
        self.endS = endS
        self.meanHR = meanHR
        self.inFraction = inFraction
        self.belowFraction = belowFraction
        self.aboveFraction = aboveFraction
        self.distanceM = distanceM
        self.paceSPerKm = paceSPerKm
        self.hit = hit
    }

    public enum CodingKeys: String, CodingKey {
        case position, kind, block, iteration, goal, target, hit
        case sessionID = "session_id"
        case startS = "start_s"
        case endS = "end_s"
        case meanHR = "mean_hr"
        case inFraction = "in_fraction"
        case belowFraction = "below_fraction"
        case aboveFraction = "above_fraction"
        case distanceM = "distance_m"
        case paceSPerKm = "pace_s_per_km"
    }
}

/// One km split (cardio_split row).
public struct CardioSplit: Codable, Hashable, Sendable {
    public var sessionID: String
    public var position: Int
    public var distanceM: Double
    public var seconds: Double

    public init(sessionID: String, position: Int, distanceM: Double, seconds: Double) {
        self.sessionID = sessionID
        self.position = position
        self.distanceM = distanceM
        self.seconds = seconds
    }

    public var paceSPerKm: Double { distanceM > 0 ? seconds / (distanceM / 1000) : 0 }

    public enum CodingKeys: String, CodingKey {
        case position, seconds
        case sessionID = "session_id"
        case distanceM = "distance_m"
    }
}

/// Everything one analysis screen shows.
public struct CardioAnalysis: Hashable, Sendable {
    public var session: CardioSession
    public var steps: [CardioStepResult]
    public var splits: [CardioSplit]

    public init(session: CardioSession, steps: [CardioStepResult], splits: [CardioSplit]) {
        self.session = session
        self.steps = steps
        self.splits = splits
    }
}
