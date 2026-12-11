import SwiftUI
import WillToTrackModels

/// Home: start a routine (from the iPhone), today's scores, quick journal. During a workout the
/// workout screens take over; after it, the summary.
struct ContentView: View {
    @Environment(WorkoutManager.self) private var manager

    var body: some View {
        if manager.isActive {
            WorkoutView()
        } else if manager.state?.isFinished == true {
            WorkoutSummaryView()
        } else {
            HomeView()
        }
    }
}

struct HomeView: View {
    @Environment(WatchStore.self) private var store
    @Environment(WorkoutManager.self) private var manager

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                List {
                    Section("Start a routine") {
                        if manager.routines.isEmpty {
                            Text("Make routines on your iPhone (Strength ▸ My Routines), then open the app there once.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(manager.routines) { r in
                            Button {
                                Task { await manager.start(r) }
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(r.name).font(.headline)
                                    Text("\(r.exercises.count) exercises · \(r.exercises.reduce(0) { $0 + $1.sets.count }) sets")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let s = store.snapshot {
                        Section("Today") {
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
                        let toggles = s.toggles(at: context.date, watchOnly: true)
                        if !toggles.isEmpty {
                            Section("Journal") {
                                ForEach(toggles) { t in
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
                    } else {
                        Section {
                            Text("Open WillToTrack on your iPhone to send today's scores.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("WillToTrack")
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
    ContentView().environment(WatchStore()).environment(WorkoutManager.shared)
}
