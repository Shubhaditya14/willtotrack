import SwiftUI
import WidgetKit
import WillToTrackModels

/// Recovery colours (Today dials): red < 34, yellow 34–66, green ≥ 67.
func recoveryColor(_ value: Double?) -> Color {
    guard let value else { return .gray }
    return value < 34 ? .red : value < 67 ? .yellow : .green
}

/// "Updated 6 hr, 5 min ago" once the scores are stale; "Yesterday's scores" after midnight.
/// `Text(_:style: .relative)` keeps counting without a timeline reload.
struct StaleLabel: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        if snapshot.isPreviousDay(at: now) {
            Label("Yesterday's scores", systemImage: "clock.arrow.circlepath")
        } else if snapshot.isStale(at: now) {
            if let updated = snapshot.updatedAt {
                Label { Text("Updated \(updated, style: .relative) ago") } icon: { Image(systemName: "clock") }
            } else {
                Label("Open the app to update", systemImage: "clock")
            }
        }
    }
}

/// A ring with the number inside; dashed with an hourglass while calibrating.
struct DialRing: View {
    let title: String
    let dial: WidgetSnapshot.Dial
    let color: Color
    var isPercent = true
    var lineWidth: CGFloat = 7

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
                if let value = dial.value {
                    Circle()
                        .trim(from: 0, to: min(max(value / 100, 0), 1))
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(value.rounded()))\(isPercent ? "%" : "")")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                } else {
                    Circle().stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: lineWidth, dash: [3, 5]))
                    VStack(spacing: 0) {
                        Image(systemName: "hourglass").foregroundStyle(color)
                        if dial.calibratingRemaining > 0 {
                            Text("\(dial.calibratingRemaining) more").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Home Screen

struct SmallTodayView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        VStack(spacing: 6) {
            DialRing(title: "RECOVERY", dial: snapshot.recovery, color: recoveryColor(snapshot.recovery.value), lineWidth: 10)
            Group {
                if snapshot.isStale(at: now) || snapshot.isPreviousDay(at: now) {
                    StaleLabel(snapshot: snapshot, now: now)
                } else {
                    Text(snapshot.hrv.text)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

struct MediumTodayView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                DialRing(title: "RECOVERY", dial: snapshot.recovery, color: recoveryColor(snapshot.recovery.value))
                    .frame(maxWidth: .infinity)
                DialRing(title: "STRAIN", dial: snapshot.strain, color: .blue, isPercent: false)
                    .frame(maxWidth: .infinity)
                DialRing(title: "SLEEP", dial: snapshot.sleep, color: .indigo)
                    .frame(maxWidth: .infinity)
            }
            Text(snapshot.status).font(.caption).lineLimit(2)
            HStack {
                if let r = snapshot.routine {
                    Label(r.doneToday ? "\(r.name) done" : "Next: \(r.name)",
                          systemImage: r.doneToday ? "checkmark.circle" : "dumbbell")
                }
                Spacer()
                StaleLabel(snapshot: snapshot, now: now)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

// MARK: - Lock Screen / complications (accessory families)

struct RecoveryGaugeView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        if let value = snapshot.recovery.value {
            Gauge(value: min(max(value, 0), 100), in: 0...100) {
                Text("REC")
            } currentValueLabel: {
                Text("\(Int(value.rounded()))")
            }
            .gaugeStyle(.accessoryCircular)
            .tint(recoveryColor(value))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "hourglass")
                    Text("\(snapshot.recovery.calibratingRemaining)").font(.caption2)
                }
            }
        }
    }
}

struct RectangularTodayView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    private func text(_ dial: WidgetSnapshot.Dial, percent: Bool = true) -> String {
        dial.value.map { "\(Int($0.rounded()))\(percent ? "%" : "")" } ?? "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Recovery \(text(snapshot.recovery))")
                .font(.headline)
                .widgetAccentable()
            Text("Strain \(text(snapshot.strain, percent: false)) · Sleep \(text(snapshot.sleep))")
                .font(.caption)
            Group {
                if snapshot.isStale(at: now) || snapshot.isPreviousDay(at: now) {
                    StaleLabel(snapshot: snapshot, now: now)
                } else {
                    Text(snapshot.hrv.text)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InlineTodayView: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        if let r = snapshot.recovery.value {
            Text("Recovery \(Int(r.rounded()))% · Strain \(snapshot.strain.value.map { "\(Int($0.rounded()))" } ?? "…")")
        } else {
            Text("Recovery calibrating · \(snapshot.recovery.calibratingRemaining) nights")
        }
    }
}
