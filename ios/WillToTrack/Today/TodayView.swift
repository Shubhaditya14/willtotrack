import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Today: recovery / strain / sleep dials, a plain-English status line, trend cards, and an
/// Explain sheet behind every dial and card. Previous days via ◀ ▶, the date picker or a swipe.
/// Long-press the "Today" title for the database debug screen.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @State private var access = Access.checking
    @State private var showDebug = false
    @State private var all: [DailyMetrics] = []
    @State private var selected = JournalDay.string(.now)
    @State private var loads: [WorkoutLoad] = []
    @State private var vo2: [HealthSample] = []
    @State private var journal: (answered: Int, total: Int) = (0, 0)
    @State private var explaining: ExplainTopic?

    enum Access { case checking, unavailable, needsPermission, granted }

    private var day: DailyMetrics? { all.first { $0.date == selected } }
    private var isToday: Bool { selected == JournalDay.string(.now) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    switch access {
                    case .checking:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    case .unavailable:
                        ContentUnavailableView("Apple Health isn't available", systemImage: "heart.slash",
                                               description: Text("This device doesn't support HealthKit."))
                    case .needsPermission:
                        connectCard
                    case .granted:
                        pipelineStatus
                        dials
                        Text(day.map(TodayStatus.line) ?? "No data for this day yet.")
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        cards
                    }
                }
                .padding()
            }
            .refreshable { await app.refreshDailyMetrics(force: true) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDebug) { NavigationStack { DatabaseDebugView() } }
            .sheet(item: $explaining) { topic in ExplainSheet(topic: topic, day: day, loads: loads) }
        }
        .task(id: app.activations) { await checkAccess() }
        .task(id: app.activations) {
            do {
                for try await days in app.database.observeDailyMetrics() { all = days }
            } catch {}
        }
        .task(id: selected) { await loadDay() }
        .task(id: app.dailyStatus) { await loadDay() }
    }

    // MARK: Header and day navigation

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                DatePicker("Day", selection: Binding(
                    get: { JournalDay.interval(selected)?.start ?? .now },
                    set: { selected = JournalDay.string($0) }), in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
                Text(isToday ? "Today" : "Earlier")
                    .font(.largeTitle.bold())
                    .contentShape(Rectangle())
                    .onLongPressGesture { showDebug = true }
                    .accessibilityAction(named: "Show database info") { showDebug = true }
            }
            Spacer()
            HStack(spacing: 4) {
                Button("Previous day", systemImage: "chevron.left") { shift(-1) }
                Button("Next day", systemImage: "chevron.right") { shift(1) }.disabled(isToday)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
    }

    private func shift(_ days: Int) {
        guard let next = JournalDay.adding(days, to: selected),
              next <= JournalDay.string(.now) else { return }
        selected = next
    }

    @ViewBuilder
    private var pipelineStatus: some View {
        switch app.dailyStatus {
        case .running(let progress):
            HStack(spacing: 10) {
                if let fraction = progress.fraction { ProgressView(value: fraction).frame(width: 60) } else { ProgressView() }
                Text(all.isEmpty ? "Reading your last year of Health data… \(progress.message)" : progress.message)
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .failed(let message):
            Text("Couldn't update: \(message)").font(.caption).foregroundStyle(.red)
        case .idle, .done:
            EmptyView()
        }
    }

    // MARK: Dials

    private var dials: some View {
        HStack(alignment: .top) {
            Button { explaining = .recovery } label: {
                ScoreDial(title: "RECOVERY", value: day?.recovery, isPercent: true,
                          color: ScoreDial.recoveryColor(day?.recovery),
                          calibratingRemaining: day?.recoveryCalibrating ?? 14, calibratingUnit: "nights")
            }
            Button { explaining = .strain } label: {
                ScoreDial(title: "STRAIN", value: day?.strainScore, isPercent: false, color: .blue,
                          calibratingRemaining: day?.strainCalibrating ?? 14, calibratingUnit: "training days")
            }
            Button { explaining = .sleep } label: {
                ScoreDial(title: "SLEEP", value: day?.sleepScore, isPercent: true, color: .indigo,
                          calibratingRemaining: day?.sleepCalibrating ?? 14, calibratingUnit: "nights")
            }
        }
        .buttonStyle(.plain)
        .gesture(DragGesture(minimumDistance: 40).onEnded { drag in
            if drag.translation.width > 60 { shift(-1) } else if drag.translation.width < -60 { shift(1) }
        })
    }

    // MARK: Cards

    private var recent: [DailyMetrics] {
        guard let end = all.firstIndex(where: { $0.date == selected }) else { return [] }
        return Array(all[max(0, end - 59)...end])
    }

    private var cards: some View {
        VStack(spacing: 12) {
            TodayCard(title: "HRV vs your normal range", systemImage: "waveform.path.ecg", onTap: { explaining = .hrv }) {
                if recent.contains(where: { $0.hrvLower != nil }) {
                    HRVBandChart(days: recent)
                } else {
                    Text("The normal range appears after 14 nights of HRV.").font(.caption).foregroundStyle(.secondary)
                }
            }
            TodayCard(title: "Resting heart rate", systemImage: "heart.fill", onTap: { explaining = .rhr }) {
                if let rhr = day?.rhr {
                    Text("\(Int(rhr.rounded())) bpm" + (day?.rhrBaseline.map { " · baseline \(Int($0.rounded()))" } ?? ""))
                        .font(.headline)
                }
                RHRChart(days: recent)
            }
            TodayCard(title: "Fitness · Fatigue · Form", systemImage: "chart.line.uptrend.xyaxis", onTap: { explaining = .load }) {
                if let d = day {
                    Text("Form \(d.form.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always())))")
                        .font(.headline)
                }
                LoadChart(days: Array(all.prefix(through: all.firstIndex { $0.date == selected } ?? all.count - 1).suffix(90)))
            }
            TodayCard(title: "VO2 max", systemImage: "lungs.fill", onTap: { explaining = .vo2 }) {
                if let last = vo2.last {
                    Text("\(last.value.formatted(.number.precision(.fractionLength(1)))) mL/kg/min").font(.headline)
                    VO2Chart(samples: vo2)
                } else {
                    Text("No VO2 max estimates yet.").font(.caption).foregroundStyle(.secondary)
                }
            }
            TodayCard(title: isToday ? "Today's workouts" : "Workouts", systemImage: "figure.run",
                      onTap: { explaining = .workouts }) {
                if loads.isEmpty {
                    Text("No workouts.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(loads) { load in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(load.activity.replacingOccurrences(of: "_", with: " ").capitalized).font(.subheadline)
                            Text("\(load.start.formatted(date: .omitted, time: .shortened)) · \(load.source.label)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("+\(Int(load.load.rounded())) AU").font(.subheadline.monospacedDigit())
                    }
                }
            }
            TodayCard(title: "Journal", systemImage: "checklist", onTap: { app.selectedTab = .journal }) {
                Text(journal.total == 0 ? "Open the Journal tab to start your check-in."
                     : "\(journal.answered) of \(journal.total) answered for \(isToday ? "today" : selected)")
                    .font(.subheadline)
            }
        }
    }

    // MARK: Loading

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "heart.text.square.fill").font(.largeTitle).foregroundStyle(.pink)
            Text("Connect Apple Health").font(.title2.bold())
            Text("WillToTrack reads your heart rate, HRV, VO2 max, sleep, workouts and a few other values to compute "
                 + "your own recovery, strain and sleep scores. It never writes to Health and nothing leaves this iPhone.")
                .foregroundStyle(.secondary)
            Button("Connect Apple Health") {
                Task {
                    try? await app.health.requestReadAuthorization()
                    await checkAccess()
                    await app.refreshDailyMetrics(force: true)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func checkAccess() async {
        guard app.health.isAvailable else { return access = .unavailable }
        access = (try? await app.health.authorizationRequest()) == .shouldRequest ? .needsPermission : .granted
    }

    private func loadDay() async {
        loads = (try? await app.database.workoutLoads(date: selected)) ?? []
        if vo2.isEmpty {
            vo2 = (try? await app.health.vo2MaxSamples(from: Date().addingTimeInterval(-365 * 86_400))) ?? []
        }
        let items = ((try? await app.database.journalItems()) ?? []).filter(\.active)
        let answered = Set(((try? await app.database.journalEntries()) ?? []).filter { $0.date == selected }.map(\.itemID))
        journal = (items.filter { answered.contains($0.id) }.count, items.count)
    }
}

#Preview {
    TodayView().environment(AppModel.preview())
}
