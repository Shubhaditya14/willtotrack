import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Sets per muscle and per radar group for a list of counted sets (ALGORITHMS.md §9).
struct MuscleMap: Equatable {
    var perMuscle: [Muscle: Double]
    var perGroup: [MuscleGroup: Double]

    init(_ samples: [MuscleSetSample]) {
        let inputs = samples.map {
            MuscleSetInput(primary: $0.primary.map(\.rawValue), secondary: $0.secondary.map(\.rawValue))
        }
        perMuscle = Dictionary(uniqueKeysWithValues: MuscleVolume.setsPerMuscle(inputs).compactMap { key, value in
            Muscle(rawValue: key).map { ($0, value) }
        })
        let groups = MuscleVolume.setsPerGroup(inputs) { id in
            Muscle(rawValue: id).map { MuscleGroup.of($0).rawValue }
        }
        perGroup = Dictionary(uniqueKeysWithValues: groups.compactMap { key, value in
            MuscleGroup(rawValue: key).map { ($0, value) }
        })
    }

    var isEmpty: Bool { perMuscle.isEmpty }

    static func format(_ sets: Double) -> String {
        sets.formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// Radar ("skill web") chart: one spoke per muscle group, distance = sets.
struct MuscleRadarChart: View {
    let map: MuscleMap

    var body: some View {
        let groups = MuscleGroup.allCases
        let values = groups.map { map.perGroup[$0] ?? 0 }
        let top = Self.scaleMax(values.max() ?? 0)
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let radius = min(geo.size.width, geo.size.height) / 2 - 34
            ZStack {
                ForEach(1...4, id: \.self) { ring in
                    Self.polygon(Array(repeating: Double(ring) / 4, count: groups.count),
                                 center: center, radius: radius)
                        .stroke(.quaternary, lineWidth: ring == 4 ? 1.5 : 1)
                }
                Path { path in
                    for index in groups.indices {
                        path.move(to: center)
                        path.addLine(to: Self.point(index, of: groups.count, fraction: 1,
                                                    center: center, radius: radius))
                    }
                }
                .stroke(.quaternary)
                let shape = Self.polygon(values.map { min($0 / top, 1) }, center: center, radius: radius)
                shape.fill(.tint.opacity(0.25))
                shape.stroke(.tint, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                ForEach(groups.indices, id: \.self) { index in
                    VStack(spacing: 0) {
                        Text(groups[index].displayName)
                            .font(.caption2.weight(.semibold))
                        Text(MuscleMap.format(values[index]))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(values[index] > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    .fixedSize()
                    .position(Self.point(index, of: groups.count, fraction: 1, center: center,
                                         radius: radius + 20))
                }
                Text("\(MuscleMap.format(top)) sets")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .position(x: center.x + 18, y: center.y - radius - 6)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sets per muscle group: " + groups.indices.map {
            "\(groups[$0].displayName) \(MuscleMap.format(values[$0]))"
        }.joined(separator: ", "))
    }

    /// Outer ring: at least 4 sets, rounded up to a multiple of 4 (rings every quarter).
    static func scaleMax(_ value: Double) -> Double {
        max(4, (value / 4).rounded(.up) * 4)
    }

    static func point(_ index: Int, of count: Int, fraction: Double, center: CGPoint,
                      radius: CGFloat) -> CGPoint {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(count)
        return CGPoint(x: center.x + CGFloat(cos(angle) * fraction) * radius,
                       y: center.y + CGFloat(sin(angle) * fraction) * radius)
    }

    static func polygon(_ fractions: [Double], center: CGPoint, radius: CGFloat) -> Path {
        Path { path in
            for (index, fraction) in fractions.enumerated() {
                let p = point(index, of: fractions.count, fraction: fraction, center: center, radius: radius)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        }
    }
}

/// Horizontal bars for individual muscles (all 20, or only the ones hit).
struct MuscleBreakdown: View {
    let map: MuscleMap
    var includeZero = false

    var body: some View {
        let rows = Muscle.allCases
            .map { ($0, map.perMuscle[$0] ?? 0) }
            .filter { includeZero || $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
        let top = max(rows.first?.1 ?? 1, 1)
        ForEach(rows, id: \.0) { muscle, sets in
            HStack(spacing: 10) {
                Text(muscle.displayName)
                    .font(.subheadline)
                    .foregroundStyle(sets > 0 ? .primary : .secondary)
                    .frame(width: 100, alignment: .leading)
                GeometryReader { geo in
                    Capsule()
                        .fill(sets > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: max(geo.size.width * sets / top, sets > 0 ? 6 : 2))
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 8)
                Text(MuscleMap.format(sets))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }
}

/// "Muscles hit" for one workout (summary and session detail).
struct WorkoutMuscleSection: View {
    let workout: ActiveWorkout

    var body: some View {
        let map = MuscleMap(workout.countedMuscleSets)
        if !map.isEmpty {
            Section {
                MuscleRadarChart(map: map).padding(.vertical, 8)
                MuscleBreakdown(map: map)
            } header: {
                Text("Muscles hit")
            } footer: {
                Text(MuscleMapCopy.rule)
            }
        }
    }
}

enum MuscleMapCopy {
    static let rule = "Sets per muscle: each ticked non-warm-up set counts 1 for its primary muscles "
        + "and 0.5 for secondary ones."
}

/// Monday–Sunday week, local time.
enum TrainingWeek {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static func interval(weeksAgo: Int, from now: Date = .now) -> DateInterval {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let shifted = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: start) ?? start
        return DateInterval(start: shifted, end: calendar.date(byAdding: .day, value: 7, to: shifted) ?? shifted)
    }

    static func title(_ interval: DateInterval) -> String {
        let last = interval.end.addingTimeInterval(-1)
        return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – "
            + "\(last.formatted(.dateTime.day().month(.abbreviated)))"
    }
}

/// Strength tab "This week" card content.
struct WeeklyMuscleCard: View {
    @Environment(AppModel.self) private var app
    @State private var map = MuscleMap([])

    var body: some View {
        Group {
            if map.isEmpty {
                Text("Tick sets in a workout to see which muscles you trained this week.")
                    .foregroundStyle(.secondary)
            } else {
                MuscleRadarChart(map: map).padding(.vertical, 4)
            }
            NavigationLink("All muscles and past weeks") { WeeklyMusclesView() }
        }
        .task(id: app.activations) {
            let week = TrainingWeek.interval(weeksAgo: 0)
            do {
                for try await samples in app.database.observeCountedMuscleSets(from: week.start, to: week.end) {
                    map = MuscleMap(samples)
                }
            } catch {}
        }
    }
}

/// Full 20-muscle breakdown with week-by-week navigation.
struct WeeklyMusclesView: View {
    @Environment(AppModel.self) private var app
    @State private var weeksAgo = 0
    @State private var map = MuscleMap([])

    var body: some View {
        let week = TrainingWeek.interval(weeksAgo: weeksAgo)
        List {
            Section {
                HStack {
                    Button("Previous week", systemImage: "chevron.left") { weeksAgo += 1 }
                        .labelStyle(.iconOnly)
                    Spacer()
                    VStack(spacing: 0) {
                        Text(weeksAgo == 0 ? "This week" : weeksAgo == 1 ? "Last week" : "\(weeksAgo) weeks ago")
                            .font(.headline)
                        Text(TrainingWeek.title(week)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Next week", systemImage: "chevron.right") { weeksAgo -= 1 }
                        .labelStyle(.iconOnly)
                        .disabled(weeksAgo == 0)
                }
                .buttonStyle(.borderless)
                MuscleRadarChart(map: map).padding(.vertical, 8)
            }
            Section {
                MuscleBreakdown(map: map, includeZero: true)
            } header: {
                Text("Sets per muscle")
            } footer: {
                Text(MuscleMapCopy.rule + " Chart spokes group the 20 muscles (e.g. Back = lats, "
                     + "upper back, traps, lower back, neck); a set counts once per spoke.")
            }
        }
        .navigationTitle("Muscles")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: weeksAgo) {
            do {
                for try await samples in app.database.observeCountedMuscleSets(from: week.start, to: week.end) {
                    map = MuscleMap(samples)
                }
            } catch {}
        }
    }
}
