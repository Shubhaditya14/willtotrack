import Charts
import SwiftUI
import WillToTrackModels

/// Circular score dial: animated fill, big number, label; "Calibrating" when there's no score yet.
struct ScoreDial: View {
    let title: String
    let value: Double?
    /// Shown as "%" after the number (recovery, sleep) or not (strain).
    let isPercent: Bool
    let color: Color
    let calibratingRemaining: Int
    let calibratingUnit: String
    @State private var shown = 0.0

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 10)
                if let value {
                    Circle()
                        .trim(from: 0, to: shown)
                        .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(Int(value.rounded()))\(isPercent ? "%" : "")")
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                    }
                    .onAppear { animate(to: value) }
                    .onChange(of: value) { _, new in animate(to: new) }
                } else {
                    Circle()
                        .stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 10, dash: [4, 6]))
                    VStack(spacing: 0) {
                        Image(systemName: "hourglass").font(.title3).foregroundStyle(color)
                        if calibratingRemaining > 0 {
                            Text("\(calibratingRemaining) more").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(width: 96, height: 96)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if value == nil {
                Text(calibratingRemaining > 0 ? "Calibrating — \(calibratingRemaining) more \(calibratingUnit)" : "No data")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 110)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "\(title) \(Int($0.rounded()))\(isPercent ? " percent" : "")" }
                            ?? "\(title) calibrating, \(calibratingRemaining) more \(calibratingUnit)")
    }

    private func animate(to value: Double) {
        shown = 0
        withAnimation(.easeOut(duration: 0.9)) { shown = min(max(value / 100, 0), 1) }
    }

    /// Recovery colours: red < 34, yellow 34–66, green ≥ 67.
    static func recoveryColor(_ value: Double?) -> Color {
        guard let value else { return .gray }
        return value < 34 ? .red : value < 67 ? .yellow : .green
    }
}

/// A tappable card with a title; tap opens the Explain sheet.
struct TodayCard<Content: View>: View {
    let title: String
    let systemImage: String
    let onTap: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(title, systemImage: systemImage).font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(.tertiary)
                }
                content
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

/// HRV (ms) last 60 days: normal range shaded, 7-day mean line, nightly dots.
struct HRVBandChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days.filter { $0.hrvLower != nil && $0.hrvUpper != nil }) { d in
                AreaMark(x: .value("Day", date(d)), yStart: .value("Low", exp(d.hrvLower!)),
                         yEnd: .value("High", exp(d.hrvUpper!)))
                    .foregroundStyle(.green.opacity(0.18))
            }
            ForEach(days.filter { $0.hrvRolling != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("7-day", exp(d.hrvRolling!)))
                    .foregroundStyle(.green)
            }
            ForEach(days.filter { $0.hrvLn != nil }) { d in
                PointMark(x: .value("Day", date(d)), y: .value("Night", exp(d.hrvLn!)))
                    .symbolSize(10)
                    .foregroundStyle(.green.opacity(0.5))
            }
        }
        .chartYAxisLabel("ms")
        .frame(height: 150)
    }
}

struct RHRChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days.filter { $0.rhrBaseline != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("Baseline", d.rhrBaseline!), series: .value("s", "baseline"))
                    .foregroundStyle(.gray)
                    .lineStyle(StrokeStyle(dash: [4, 4]))
            }
            ForEach(days.filter { $0.rhr != nil }) { d in
                LineMark(x: .value("Day", date(d)), y: .value("RHR", d.rhr!), series: .value("s", "rhr"))
                    .foregroundStyle(.red)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel("bpm")
        .frame(height: 130)
    }
}

struct LoadChart: View {
    let days: [DailyMetrics]

    var body: some View {
        Chart {
            ForEach(days) { d in
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.fitness), series: .value("Series", "Fitness"))
                    .foregroundStyle(by: .value("Series", "Fitness"))
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.fatigue), series: .value("Series", "Fatigue"))
                    .foregroundStyle(by: .value("Series", "Fatigue"))
                LineMark(x: .value("Day", date(d)), y: .value("AU", d.form), series: .value("Series", "Form"))
                    .foregroundStyle(by: .value("Series", "Form"))
            }
        }
        .chartForegroundStyleScale(["Fitness": Color.blue, "Fatigue": Color.pink, "Form": Color.orange])
        .frame(height: 150)
    }
}

struct VO2Chart: View {
    let samples: [HealthSample]

    var body: some View {
        Chart(Array(samples.enumerated()), id: \.offset) { _, s in
            LineMark(x: .value("Date", s.date), y: .value("VO2 max", s.value)).foregroundStyle(.teal)
            PointMark(x: .value("Date", s.date), y: .value("VO2 max", s.value)).foregroundStyle(.teal).symbolSize(14)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel("mL/kg/min")
        .frame(height: 120)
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
