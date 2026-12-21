import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Today: the three scores and what they mean, four trend tiles, the day's workouts and the
/// journal. Everything taps through to an Explain sheet (full chart, inputs, formula, source).
/// Previous days: ◀ ▶, the calendar, or a swipe across the rings. Long-press the title for the
/// database debug screen.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var access = Access.checking
    @State private var showDebug = false
    @State private var showCalendar = false
    @State private var all: [DailyMetrics] = []
    @State private var selected = JournalDay.string(.now)
    @State private var loads: [WorkoutLoad] = []
    @State private var vo2: [HealthSample] = []
    @State private var journal: (answered: Int, total: Int) = (0, 0)
    @State private var explaining: ExplainTopic?

    enum Access { case checking, unavailable, needsPermission, granted }

    private var day: DailyMetrics? { all.first { $0.date == selected } }
    private var isToday: Bool { selected == JournalDay.string(.now) }
    private var selectedDate: Date { JournalDay.interval(selected)?.start ?? .now }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    header
                    switch access {
                    case .checking:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                    case .unavailable:
                        ContentUnavailableView("Apple Health isn't available", systemImage: "heart.slash",
                                               description: Text("This device doesn't support HealthKit."))
                    case .needsPermission:
                        connectCard
                    case .granted:
                        pipelineStatus
                        scoresCard
                        tiles
                        workoutsCard
                        journalCard
                    }
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.bottom, Theme.Space.xxl)
            }
            .groupedBackground()
            .refreshable { await app.refreshDailyMetrics(force: true) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDebug) { NavigationStack { DatabaseDebugView() } }
            .sheet(isPresented: $showCalendar) { calendarSheet }
            .sheet(item: $explaining) { topic in
                ExplainSheet(topic: topic, day: day, loads: loads, history: recent(90), vo2: vo2)
                    .presentationDetents([.medium, .large])
                    // Solid, not glass: a chart over blurred tiles stops being legible.
                    .presentationBackground(Color(.systemGroupedBackground))
            }
            .sensoryFeedback(.selection, trigger: selected)
        }
        .task(id: app.activations) { await checkAccess() }
        #if DEBUG
        .task { if let topic = DemoMode.explain { try? await Task.sleep(for: .seconds(18)); explaining = topic } }
        #endif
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
                Eyebrow(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                Text(isToday ? "Today" : selectedDate.formatted(.dateTime.weekday(.wide)))
                    .font(.largeTitle.bold())
                    .onLongPressGesture { showDebug = true }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: "Show database info") { showDebug = true }
            }
            Spacer()
            HStack(spacing: Theme.Space.s) {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous day")
                Button { showCalendar = true } label: { Image(systemName: "calendar") }
                    .accessibilityLabel("Choose a day")
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(isToday)
                    .accessibilityLabel("Next day")
            }
            .font(.body.weight(.semibold))
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
        .padding(.top, Theme.Space.s)
    }

    private func shift(_ days: Int) {
        guard let next = JournalDay.adding(days, to: selected), next <= JournalDay.string(.now) else { return }
        withAnimation(Theme.Motion.ifAllowed(Theme.Motion.standard, reduceMotion: reduceMotion)) { selected = next }
    }

    private var calendarSheet: some View {
        NavigationStack {
            DatePicker("Day", selection: Binding(
                get: { selectedDate },
                set: { selected = JournalDay.string($0); showCalendar = false }), in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                .navigationTitle("Choose a day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Today") {
                            selected = JournalDay.string(.now)
                            showCalendar = false
                        }
                    }
                }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var pipelineStatus: some View {
        switch app.dailyStatus {
        case .running(let progress):
            HStack(spacing: Theme.Space.m) {
                if let fraction = progress.fraction {
                    ProgressView(value: fraction).frame(width: 56)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(all.isEmpty ? "Reading your last year of Health data… \(progress.message)" : progress.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.m)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        case .failed(let message):
            Label("Couldn't update: \(message)", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
        case .idle, .done:
            EmptyView()
        }
    }

    // MARK: Scores

    private var scoresCard: some View {
        let parts = day.map(TodayStatus.parts)
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(alignment: .top, spacing: Theme.Space.xs) {
                ring(.recovery, "Recovery", day?.recovery, percent: true, Theme.Palette.recovery(day?.recovery),
                     day?.recoveryCalibrating ?? 14, "nights")
                ring(.strain, "Strain", day?.strainScore, percent: false, Theme.Palette.strain,
                     day?.strainCalibrating ?? 14, "days")
                ring(.sleep, "Sleep", day?.sleepScore, percent: true, Theme.Palette.sleep,
                     day?.sleepCalibrating ?? 14, "nights")
            }
            .gesture(DragGesture(minimumDistance: 30).onEnded { drag in
                if drag.translation.width > 60 { shift(-1) } else if drag.translation.width < -60 { shift(1) }
            })
            Divider()
            Button { explaining = .recovery } label: {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    Circle()
                        .fill(Theme.Palette.recovery(day?.recovery))
                        .frame(width: 9, height: 9)
                        .padding(.top, 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(parts?.headline ?? "No data for this day yet").font(.headline)
                        Text(parts?.detail ?? (day?.recovery == nil ? "" : "No single input is far off — tap to see what moved the score."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
        }
        .card(padding: Theme.Space.xl)
    }

    private func ring(_ topic: ExplainTopic, _ title: String, _ value: Double?, percent: Bool, _ color: Color,
                      _ calibrating: Int, _ unit: String) -> some View {
        Button { explaining = topic } label: {
            ScoreRing(title: title, value: value, isPercent: percent, color: color,
                      calibratingRemaining: calibrating, calibratingUnit: unit)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Trend tiles

    /// Days up to the selected one (charts end on the day being looked at).
    private func recent(_ count: Int) -> [DailyMetrics] {
        guard let end = all.lastIndex(where: { $0.date <= selected }) else { return [] }
        return Array(all[max(0, end - count + 1)...end])
    }

    private var tiles: some View {
        let month = recent(30)
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.m), GridItem(.flexible(), spacing: Theme.Space.m)],
                         spacing: Theme.Space.m) {
            Button { explaining = .hrv } label: { hrvTile(month) }.buttonStyle(.pressable)
            Button { explaining = .rhr } label: { rhrTile(month) }.buttonStyle(.pressable)
            Button { explaining = .vo2 } label: { vo2Tile }.buttonStyle(.pressable)
            Button { explaining = .load } label: { formTile(month) }.buttonStyle(.pressable)
        }
    }

    private func hrvTile(_ month: [DailyMetrics]) -> some View {
        let night = day?.hrvLn.map(exp) ?? day?.hrvRolling.map(exp)
        let (caption, color): (String, Color) = switch day?.hrvLower == nil ? nil : day?.hrvFlag {
        case .some(let f) where f < 0: ("Below your normal range", .orange)
        case .some(let f) where f > 0: ("Above your normal range", Theme.Palette.hrv)
        case .some: ("In your normal range", .secondary)
        case .none: ("Range after 14 nights", .secondary)
        }
        return MetricTile(title: "HRV", systemName: "waveform.path.ecg", tint: Theme.Palette.hrv,
                          value: night.map { "\(Int($0.rounded()))" }, unit: "ms", caption: caption, captionColor: color) {
            Sparkline(points: month.compactMap { d in d.hrvRolling.map { (date(d), exp($0)) } }, tint: Theme.Palette.hrv,
                      band: month.compactMap { d in
                          guard let lo = d.hrvLower, let hi = d.hrvUpper else { return nil }
                          return (date(d), exp(lo), exp(hi))
                      })
        }
    }

    private func rhrTile(_ month: [DailyMetrics]) -> some View {
        let delta = day.flatMap { d in d.rhr.flatMap { r in d.rhrBaseline.map { r - $0 } } }
        let caption = delta.map { d in
            abs(d) < 0.5 ? "At your baseline" : "\(d > 0 ? "+" : "−")\(abs(d).formatted(.number.precision(.fractionLength(0)))) vs baseline"
        }
        let color: Color = delta.map { $0 >= 3 ? .orange : $0 <= -1 ? Theme.Palette.hrv : .secondary } ?? .secondary
        return MetricTile(title: "Resting HR", systemName: "heart.fill", tint: Theme.Palette.restingHR,
                          value: day?.rhr.map { "\(Int($0.rounded()))" }, unit: "bpm", caption: caption, captionColor: color) {
            Sparkline(points: month.compactMap { d in d.rhr.map { (date(d), $0) } }, tint: Theme.Palette.restingHR)
        }
    }

    private var vo2Tile: some View {
        let upTo = vo2.filter { $0.date <= selectedDate.addingTimeInterval(86_400) }
        let latest = upTo.last
        let quarter = upTo.first { $0.date >= selectedDate.addingTimeInterval(-90 * 86_400) }
        let change = latest.flatMap { l in quarter.map { l.value - $0.value } }
        return MetricTile(title: "VO2 max", systemName: "lungs.fill", tint: Theme.Palette.vo2,
                          value: latest.map { $0.value.formatted(.number.precision(.fractionLength(1))) }, unit: "ml/kg/min",
                          caption: change.map { "\($0 >= 0 ? "+" : "−")\(abs($0).formatted(.number.precision(.fractionLength(1)))) in 90 days" }
                              ?? (latest == nil ? "No estimates yet" : nil)) {
            Sparkline(points: upTo.suffix(12).map { ($0.date, $0.value) }, tint: Theme.Palette.vo2)
        }
    }

    private func formTile(_ month: [DailyMetrics]) -> some View {
        MetricTile(title: "Form", systemName: "chart.line.uptrend.xyaxis", tint: Theme.Palette.load,
                   value: day.map { $0.form.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false))) },
                   caption: day.map { "Fitness \(Int($0.fitness.rounded())) · Fatigue \(Int($0.fatigue.rounded()))" }) {
            BarSparkline(points: month.map { (date($0), $0.form) }, tint: Theme.Palette.load)
        }
    }

    // MARK: Workouts and journal

    private var workoutsCard: some View {
        Button { explaining = .workouts } label: {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                CardHeader(title: isToday ? "Today's workouts" : "Workouts", systemName: "figure.run", tint: Theme.Palette.strain) {
                    if !loads.isEmpty {
                        Text("+\(Int(loads.reduce(0) { $0 + $1.load }.rounded())) AU")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if loads.isEmpty {
                    Text(isToday ? "Nothing logged yet — strain builds as you train." : "No workouts that day.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(loads) { load in
                    HStack(spacing: Theme.Space.m) {
                        SymbolBadge(systemName: Self.icon(load.activity), tint: load.activity.contains("strength") ? Theme.Palette.strength : Theme.Palette.cardio, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(load.activity.replacingOccurrences(of: "_", with: " ").capitalized)
                                .font(.subheadline.weight(.semibold))
                            Text("\(load.start.formatted(date: .omitted, time: .shortened)) · \(load.source.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("+\(Int(load.load.rounded()))").font(.metric(17)).monospacedDigit()
                    }
                }
            }
            .card()
        }
        .buttonStyle(.pressable)
    }

    static func icon(_ activity: String) -> String {
        switch activity {
        case let a where a.contains("strength"): "dumbbell.fill"
        case "running": "figure.run"
        case "walking": "figure.walk"
        case "hiking": "figure.hiking"
        case "cycling": "figure.outdoor.cycle"
        case "rowing": "figure.rower"
        case "elliptical": "figure.elliptical"
        default: "figure.mixed.cardio"
        }
    }

    private var journalCard: some View {
        Button { app.selectedTab = .journal } label: {
            HStack(spacing: Theme.Space.l) {
                let fraction = journal.total > 0 ? Double(journal.answered) / Double(journal.total) : 0
                ZStack {
                    Circle().stroke(Theme.Palette.journal.opacity(0.15), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(Theme.Palette.journal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "checklist").font(.footnote.weight(.bold)).foregroundStyle(Theme.Palette.journal)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Journal").font(.headline)
                    Text(journal.total == 0 ? "Start your daily check-in"
                         : "\(journal.answered) of \(journal.total) answered \(isToday ? "today" : "that day")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.pressable)
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SymbolBadge(systemName: "heart.text.square.fill", tint: .pink, size: 52)
            Text("Connect Apple Health").font(.title2.bold())
            Text("WillToTrack reads your heart rate, HRV, VO2 max, sleep, workouts and a few other values to compute "
                 + "your own recovery, strain and sleep scores. It never writes to Health and nothing leaves this iPhone.")
                .foregroundStyle(.secondary)
            Button {
                Task {
                    try? await app.health.requestReadAuthorization()
                    await checkAccess()
                    await app.refreshDailyMetrics(force: true)
                }
            } label: {
                Text("Connect Apple Health").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .card(padding: Theme.Space.xl)
    }

    // MARK: Loading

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
