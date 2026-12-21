import Charts
import SwiftUI
import WillToTrackModels

// MARK: - Score ring

/// One of the three Today scores: a gradient ring that fills with a critically damped spring,
/// the number in SF Rounded inside, the label below; a dashed ring while calibrating.
struct ScoreRing: View {
    let title: String
    let value: Double?
    let isPercent: Bool
    let color: Color
    let calibratingRemaining: Int
    let calibratingUnit: String
    var diameter: CGFloat = 86
    var lineWidth: CGFloat = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    private var target: Double { min(max((value ?? 0) / 100, 0), 1) }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            ZStack {
                Circle().stroke(color.opacity(0.14), lineWidth: lineWidth)
                if let value {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(360 * max(progress, 0.001))),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    MetricValue(value: "\(Int(value.rounded()))", unit: isPercent ? "%" : nil, size: diameter * 0.27)
                } else {
                    Circle().stroke(color.opacity(0.4), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [1.5, 7]))
                    Image(systemName: "hourglass").font(.title3.weight(.semibold)).foregroundStyle(color)
                }
            }
            .frame(width: diameter, height: diameter)
            VStack(spacing: 2) {
                Eyebrow(title)
                if value == nil {
                    Text(calibratingRemaining > 0 ? "\(calibratingRemaining) more \(calibratingUnit)" : "No data")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { fill() }
        .onChange(of: value) { fill() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "\(title) \(Int($0.rounded()))\(isPercent ? " percent" : "")" }
                            ?? "\(title) calibrating, \(calibratingRemaining) more \(calibratingUnit)")
    }

    /// From wherever the ring is now (a day change mid-animation just retargets the spring).
    private func fill() {
        withAnimation(Theme.Motion.ifAllowed(Theme.Motion.ring, reduceMotion: reduceMotion)) { progress = target }
    }
}

// MARK: - Metric tile

/// A 2-column grid tile: title, value, a one-line comparison, a sparkline. Tap for the detail.
struct MetricTile<Spark: View>: View {
    let title: String
    let systemName: String
    let tint: Color
    let value: String?
    var unit: String?
    var caption: String?
    var captionColor: Color = .secondary
    @ViewBuilder var spark: Spark

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 6) {
                Image(systemName: systemName).font(.caption.weight(.bold)).foregroundStyle(tint)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
            }
            if let value {
                MetricValue(value: value, unit: unit, size: 26)
            } else {
                Text("—").font(.metric(26)).foregroundStyle(.tertiary)
            }
            Text(caption ?? " ")
                .font(.caption)
                .foregroundStyle(captionColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            spark.frame(height: 34)
        }
        .card(padding: 14, radius: Theme.tileRadius)
    }
}

/// A tiny trend line with a soft fill and an optional shaded normal range.
struct Sparkline: View {
    let points: [(Date, Double)]
    let tint: Color
    var band: [(Date, Double, Double)] = []

    var body: some View {
        if points.count < 2 {
            Rectangle().fill(.clear)
        } else {
            let lo = (points.map(\.1) + band.map(\.1)).min() ?? 0
            let hi = (points.map(\.1) + band.map(\.2)).max() ?? 1
            let pad = max((hi - lo) * 0.15, 0.5)
            Chart {
                ForEach(Array(band.enumerated()), id: \.offset) { _, b in
                    AreaMark(x: .value("Day", b.0), yStart: .value("Low", b.1), yEnd: .value("High", b.2))
                        .foregroundStyle(tint.opacity(0.12))
                }
                ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("Day", p.0), yStart: .value("Base", lo - pad), yEnd: .value("Value", p.1))
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Day", p.0), y: .value("Value", p.1))
                        .foregroundStyle(tint)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
                if let last = points.last {
                    PointMark(x: .value("Day", last.0), y: .value("Value", last.1))
                        .foregroundStyle(tint)
                        .symbolSize(22)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .accessibilityHidden(true)
        }
    }
}

/// Daily values that swing around zero (form): bars, the sign in colour.
struct BarSparkline: View {
    let points: [(Date, Double)]
    let tint: Color

    var body: some View {
        Chart(Array(points.enumerated()), id: \.offset) { _, p in
            BarMark(x: .value("Day", p.0, unit: .day), y: .value("Value", p.1))
                .foregroundStyle(p.1 >= 0 ? tint : Color.secondary.opacity(0.45))
                .clipShape(Capsule())
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }
}

// MARK: - Full charts (Explain sheets)

/// Shared axis styling: a few trailing labels, faint dashed grid, short date labels.
private extension View {
    func trendAxes() -> some View {
        self
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(.secondary.opacity(0.4))
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
    }
}

/// HRV (ms): normal range shaded, 7-day mean line, nightly dots.
struct HRVBandChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days.filter { $0.hrvLower != nil && $0.hrvUpper != nil }) { d in
                AreaMark(x: .value("Day", date(d)), yStart: .value("Low", exp(d.hrvLower!)), yEnd: .value("High", exp(d.hrvUpper!)))
                    .foregroundStyle(Theme.Palette.hrv.opacity(0.14))
                    .interpolationMethod(.catmullRom)
            }
            ForEach(days.filter { $0.hrvLn != nil }) { d in
                PointMark(x: .value("Day", date(d)), y: .value("Night", exp(d.hrvLn!)))
                    .symbolSize(12)
                    .foregroundStyle(Theme.Palette.hrv.opacity(0.45))
            }
            ForEach(days.filter { $0.hrvRolling != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("7-day", exp(d.hrvRolling!)))
                    .foregroundStyle(Theme.Palette.hrv)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .trendAxes()
        .frame(height: 200)
    }
}

struct RHRChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days.filter { $0.rhrBaseline != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("Baseline", d.rhrBaseline!), series: .value("s", "baseline"))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
            ForEach(days.filter { $0.rhr != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("RHR", d.rhr!), series: .value("s", "rhr"))
                    .foregroundStyle(Theme.Palette.restingHR)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .trendAxes()
        .frame(height: 200)
    }
}

struct LoadChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days) { d in
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.fitness), series: .value("Series", "Fitness"))
                    .foregroundStyle(by: .value("Series", "Fitness"))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.fatigue), series: .value("Series", "Fatigue"))
                    .foregroundStyle(by: .value("Series", "Fatigue"))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.form), series: .value("Series", "Form"))
                    .foregroundStyle(by: .value("Series", "Form"))
                    .interpolationMethod(.catmullRom)
            }
        }
        .chartForegroundStyleScale(["Fitness": Color.blue, "Fatigue": Color.pink, "Form": Theme.Palette.load])
        .chartLegend(position: .top, alignment: .leading)
        .trendAxes()
        .frame(height: 220)
    }
}

struct VO2Chart: View {
    let samples: [HealthSample]

    var body: some View {
        Chart(Array(samples.enumerated()), id: \.offset) { _, s in
            LineMark(x: .value("Date", s.date), y: .value("VO2 max", s.value))
                .foregroundStyle(Theme.Palette.vo2)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .interpolationMethod(.catmullRom)
            PointMark(x: .value("Date", s.date), y: .value("VO2 max", s.value))
                .foregroundStyle(Theme.Palette.vo2)
                .symbolSize(18)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .trendAxes()
        .frame(height: 200)
    }
}

/// Local midnight of a daily_metrics day, for chart x values.
func date(_ day: DailyMetrics) -> Date {
    JournalDay.interval(day.date)?.start ?? .now
}

extension WorkoutLoad.Source {
    var label: String {
        switch self {
        case .hr: "from Watch HR"
        case .srpe: "estimated from session RPE"
        case .none: "no usable HR — counted as 0"
        case .overlap: "same session as another workout — counted once"
        }
    }
}
