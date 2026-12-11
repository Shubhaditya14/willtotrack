import SwiftUI
import WillToTrackModels

/// Minimal Watch app: today's dials from the iPhone, and journal buttons.
struct ContentView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            if let s = store.snapshot {
                TimelineView(.everyMinute) { context in
                    List {
                        Section {
                            HStack {
                                WatchDial(title: "REC", dial: s.recovery, color: watchRecoveryColor(s.recovery.value))
                                WatchDial(title: "STRAIN", dial: s.strain, color: .blue, isPercent: false)
                                WatchDial(title: "SLEEP", dial: s.sleep, color: .indigo)
                            }
                            .listRowBackground(Color.clear)
                            Text(s.status).font(.footnote)
                            if s.isPreviousDay(at: context.date) {
                                Label("Yesterday's scores", systemImage: "clock.arrow.circlepath").font(.caption2).foregroundStyle(.secondary)
                            } else if s.isStale(at: context.date), let updated = s.updatedAt {
                                Text("Updated \(updated, style: .relative) ago").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        if let r = s.routine {
                            Section("Today") {
                                Label(r.doneToday ? "\(r.name) done" : r.name, systemImage: r.doneToday ? "checkmark.circle" : "dumbbell")
                            }
                        }
                        Section("Journal") {
                            ForEach(s.toggles(at: context.date, watchOnly: true)) { t in
                                Button {
                                    WatchLink.shared.toggle(itemID: t.id, done: !t.done,
                                                            date: JournalDay.defaultCheckIn(now: context.date))
                                } label: {
                                    Label(t.name, systemImage: t.done ? "checkmark.circle.fill" : "circle")
                                }
                                .tint(t.done ? .green : nil)
                            }
                        }
                    }
                }
                .navigationTitle("WillToTrack")
            } else {
                ContentUnavailableView("No scores yet", systemImage: "iphone.and.arrow.forward",
                                       description: Text("Open WillToTrack on your iPhone to send today's scores."))
            }
        }
    }
}

func watchRecoveryColor(_ value: Double?) -> Color {
    guard let value else { return .gray }
    return value < 34 ? .red : value < 67 ? .yellow : .green
}

struct WatchDial: View {
    let title: String
    let dial: WidgetSnapshot.Dial
    let color: Color
    var isPercent = true

    var body: some View {
        VStack(spacing: 2) {
            Gauge(value: min(max(dial.value ?? 0, 0), 100), in: 0...100) {
                EmptyView()
            } currentValueLabel: {
                if let v = dial.value { Text("\(Int(v.rounded()))") } else { Image(systemName: "hourglass") }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(color)
            Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    ContentView().environment(WatchStore())
}
