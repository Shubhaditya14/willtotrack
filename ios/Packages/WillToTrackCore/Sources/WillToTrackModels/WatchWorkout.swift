import Foundation

/// A routine as the Watch needs it: exercises with their sets already pre-filled from last time
/// (the same rule as "Start routine" on the iPhone), so the Watch never needs the database.
public struct WatchRoutine: Codable, Equatable, Hashable, Identifiable, Sendable {
    public struct Exercise: Codable, Equatable, Hashable, Identifiable, Sendable {
        /// routine_item id
        public var id: String
        public var exerciseID: String
        public var name: String
        public var tracking: ExerciseTracking
        public var restSeconds: Int
        public var targetRepMin: Int?
        public var targetRepMax: Int?
        public var targetHoldSeconds: Int?
        public var supersetGroup: Int?
        public var notes: String?
        public var sets: [PlannedSet]

        public init(id: String, exerciseID: String, name: String, tracking: ExerciseTracking, restSeconds: Int,
                    targetRepMin: Int? = nil, targetRepMax: Int? = nil, targetHoldSeconds: Int? = nil,
                    supersetGroup: Int? = nil, notes: String? = nil, sets: [PlannedSet]) {
            self.id = id
            self.exerciseID = exerciseID
            self.name = name
            self.tracking = tracking
            self.restSeconds = restSeconds
            self.targetRepMin = targetRepMin
            self.targetRepMax = targetRepMax
            self.targetHoldSeconds = targetHoldSeconds
            self.supersetGroup = supersetGroup
            self.notes = notes
            self.sets = sets
        }
    }

    public struct PlannedSet: Codable, Equatable, Hashable, Sendable {
        public var setType: SetType
        public var reps: Int?
        public var weightKg: Double?
        public var durationSeconds: Double?

        public init(setType: SetType, reps: Int?, weightKg: Double?, durationSeconds: Double?) {
            self.setType = setType
            self.reps = reps
            self.weightKg = weightKg
            self.durationSeconds = durationSeconds
        }
    }

    public var id: String
    public var name: String
    public var exercises: [Exercise]

    public init(id: String, name: String, exercises: [Exercise]) {
        self.id = id
        self.name = name
        self.exercises = exercises
    }
}

/// What the Watch sends: the whole session. The iPhone replaces its copy when `revision` is newer,
/// so a resent or duplicated transfer changes nothing (idempotent; ids are UUIDs made on the Watch).
public struct WatchWorkoutPayload: Codable, Equatable, Sendable {
    public var session: WorkoutSession
    public var exercises: [SessionExercise]
    public var sets: [SetLog]
    public var revision: Int
    public var discarded: Bool

    public init(session: WorkoutSession, exercises: [SessionExercise], sets: [SetLog], revision: Int, discarded: Bool = false) {
        self.session = session
        self.exercises = exercises
        self.sets = sets
        self.revision = revision
        self.discarded = discarded
    }

    public static func encoded(_ p: WatchWorkoutPayload) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try e.encode(p)
    }

    public static func decoded(_ data: Data) throws -> WatchWorkoutPayload {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(WatchWorkoutPayload.self, from: data)
    }
}

/// The workout in progress on the Watch. Pure value type: every tap mutates it, the Watch app
/// saves it to disk (crash recovery) and sends `payload` to the iPhone.
public struct WatchWorkoutState: Codable, Equatable, Sendable {
    public struct Exercise: Codable, Equatable, Identifiable, Sendable {
        public var item: SessionExercise
        public var name: String
        public var sets: [SetLog]
        public var id: String { item.id }
    }

    /// The set on screen.
    public struct Cursor: Codable, Equatable, Sendable {
        public var exercise: Int
        public var set: Int
    }

    public var session: WorkoutSession
    public var exercises: [Exercise]
    public var cursor: Cursor?
    public var restEndsAt: Date?
    /// Bumped on every change; the iPhone keeps the highest it has seen.
    public var revision: Int
    /// The Apple Health workout saved for this session (set when it finishes).
    public var hkWorkoutUUID: String?

    public static func start(_ routine: WatchRoutine, at date: Date, timeZone: TimeZone = .current) -> WatchWorkoutState {
        let session = WorkoutSession(name: routine.name, startedAt: date, timeZone: timeZone.identifier,
                                     routineID: routine.id, source: .watch)
        let exercises = routine.exercises.enumerated().map { i, e in
            let item = SessionExercise(sessionID: session.id, exerciseID: e.exerciseID, position: i, tracking: e.tracking,
                                       restSeconds: e.restSeconds, supersetGroup: e.supersetGroup, notes: e.notes,
                                       targetRepMin: e.targetRepMin, targetRepMax: e.targetRepMax,
                                       targetHoldSeconds: e.targetHoldSeconds)
            let sets = (e.sets.isEmpty ? [WatchRoutine.PlannedSet(setType: .working, reps: nil, weightKg: nil, durationSeconds: nil)] : e.sets)
                .enumerated().map { n, p in
                    SetLog(sessionID: session.id, sessionExerciseID: item.id, exerciseID: e.exerciseID, position: n,
                           setType: p.setType, reps: p.reps, weightKg: p.weightKg, durationSeconds: p.durationSeconds)
                }
            return Exercise(item: item, name: e.name, sets: sets)
        }
        var state = WatchWorkoutState(session: session, exercises: exercises, cursor: nil, restEndsAt: nil, revision: 1)
        state.cursor = state.nextOpen(after: nil)
        return state
    }

    // MARK: Reading

    public var currentExercise: Exercise? { cursor.map { exercises[$0.exercise] } }
    public var currentSet: SetLog? { cursor.map { exercises[$0.exercise].sets[$0.set] } }
    public var isFinished: Bool { session.endedAt != nil }
    public var completedSets: Int { exercises.reduce(0) { $0 + $1.sets.filter(\.isCompleted).count } }
    public var totalSets: Int { exercises.reduce(0) { $0 + $1.sets.count } }

    /// The most recently completed set (RPE is picked right after "Done").
    public var lastCompleted: SetLog? {
        exercises.flatMap(\.sets).filter(\.isCompleted).max { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }
    }

    /// The first set not yet done, in workout order, after `cursor` (wrapping to the start).
    func nextOpen(after cursor: Cursor?) -> Cursor? {
        let all = exercises.indices.flatMap { e in exercises[e].sets.indices.map { Cursor(exercise: e, set: $0) } }
        let start = cursor.flatMap { c in all.firstIndex(of: c).map { $0 + 1 } } ?? 0
        let order = Array(all[min(start, all.count)...]) + Array(all[..<min(start, all.count)])
        return order.first { !exercises[$0.exercise].sets[$0.set].isCompleted }
    }

    // MARK: Changes

    private mutating func change(_ body: (inout WatchWorkoutState) -> Void) {
        body(&self)
        revision += 1
    }

    /// "Start": the set's precise start time (and the rest timer stops).
    public mutating func startSet(at date: Date) {
        guard let c = cursor, exercises[c.exercise].sets[c.set].startedAt == nil else { return }
        change {
            $0.exercises[c.exercise].sets[c.set].startedAt = date
            $0.restEndsAt = nil
        }
    }

    /// "Done": end time, rest timer for this exercise, move to the next open set.
    public mutating func completeSet(at date: Date) {
        guard let c = cursor else { return }
        change {
            $0.exercises[c.exercise].sets[c.set].endedAt = date
            let rest = $0.exercises[c.exercise].item.restSeconds ?? RestTime.defaultSeconds
            $0.restEndsAt = rest > 0 ? date.addingTimeInterval(Double(rest)) : nil
            $0.cursor = $0.nextOpen(after: c)
        }
    }

    /// Crown edits of the set on screen (also copied to this exercise's later open sets that
    /// still had the same value, like editing the first set of a pyramid-free routine).
    public mutating func setWeight(_ kg: Double) {
        guard let c = cursor else { return }
        let old = exercises[c.exercise].sets[c.set].weightKg
        change { s in
            for i in s.exercises[c.exercise].sets.indices where i == c.set
                || (i > c.set && !s.exercises[c.exercise].sets[i].isCompleted && s.exercises[c.exercise].sets[i].weightKg == old) {
                s.exercises[c.exercise].sets[i].weightKg = max(kg, 0)
            }
        }
    }

    public mutating func setReps(_ reps: Int) {
        guard let c = cursor else { return }
        change { $0.exercises[c.exercise].sets[c.set].reps = max(reps, 0) }
    }

    public mutating func setDuration(_ seconds: Double) {
        guard let c = cursor else { return }
        change { $0.exercises[c.exercise].sets[c.set].durationSeconds = max(seconds, 0) }
    }

    public mutating func setRPE(_ rpe: Double?, setID: String) {
        change { s in
            for e in s.exercises.indices {
                if let i = s.exercises[e].sets.firstIndex(where: { $0.id == setID }) { s.exercises[e].sets[i].rpe = rpe }
            }
        }
    }

    /// One more set of the exercise on screen (or the last one), copying its last set.
    public mutating func addSet() {
        let e = cursor?.exercise ?? (exercises.isEmpty ? nil : exercises.count - 1)
        guard let e, let last = exercises[e].sets.last else { return }
        change {
            let set = SetLog(sessionID: last.sessionID, sessionExerciseID: last.sessionExerciseID, exerciseID: last.exerciseID,
                             position: last.position + 1, setType: .working, reps: last.reps, weightKg: last.weightKg,
                             durationSeconds: last.durationSeconds)
            $0.exercises[e].sets.append(set)
            if $0.cursor == nil || $0.cursor?.exercise == e && $0.exercises[e].sets[$0.cursor!.set].isCompleted {
                $0.cursor = Cursor(exercise: e, set: $0.exercises[e].sets.count - 1)
            }
        }
    }

    /// Jump to an exercise's first open set.
    public mutating func select(exercise e: Int) {
        guard exercises.indices.contains(e), let s = exercises[e].sets.firstIndex(where: { !$0.isCompleted }) else { return }
        cursor = Cursor(exercise: e, set: s)
    }

    public mutating func skipRest() {
        change { $0.restEndsAt = nil }
    }

    /// Drops sets never ticked and exercises with none done (like the iPhone's finish).
    public mutating func finish(at date: Date, sessionRPE: Double?, hkWorkoutUUID: String?) {
        change { s in
            s.exercises = s.exercises.compactMap { e in
                var e = e
                e.sets = e.sets.filter(\.isCompleted).enumerated().map { i, set in var set = set; set.position = i; return set }
                return e.sets.isEmpty ? nil : e
            }
            for i in s.exercises.indices { s.exercises[i].item.position = i }
            s.session.endedAt = date
            s.session.sessionRPE = sessionRPE
            s.session.hkWorkoutUUID = hkWorkoutUUID ?? s.session.hkWorkoutUUID
            s.hkWorkoutUUID = s.session.hkWorkoutUUID
            s.cursor = nil
            s.restEndsAt = nil
        }
    }

    /// The Apple Health workout was saved (may come after finish).
    public mutating func attach(hkWorkoutUUID: String) {
        change {
            $0.hkWorkoutUUID = hkWorkoutUUID
            $0.session.hkWorkoutUUID = hkWorkoutUUID
        }
    }

    public var payload: WatchWorkoutPayload {
        WatchWorkoutPayload(session: session, exercises: exercises.map(\.item), sets: exercises.flatMap(\.sets), revision: revision)
    }

    // MARK: File (Watch app container — survives a crash or relaunch)

    public static func load(from url: URL) -> WatchWorkoutState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(WatchWorkoutState.self, from: data)
    }

    public func save(to url: URL) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try e.encode(self).write(to: url, options: .atomic)
    }
}
