import SwiftUI
import WillToTrackModels

/// Latest resting HR, HRV, VO2 max and last night's sleep from Apple Health.
/// Long-press the "Today" title for the database debug screen.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @State private var phase = Phase.loading
    @State private var showDebug = false

    enum Phase {
        case loading, unavailable, needsPermission
        case ready(TodayValues)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    content
                }
                .padding()
            }
            .refreshable { await load() }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDebug) {
                NavigationStack { DatabaseDebugView() }
            }
        }
        .task(id: app.activations) { await load() }   // also refreshes on return to the app
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Today")
                .font(.largeTitle.bold())
        }
        .contentShape(Rectangle())
        .onLongPressGesture { showDebug = true }
        .accessibilityAction(named: "Show database info") { showDebug = true }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 200)
        case .unavailable:
            ContentUnavailableView(
                "Apple Health isn't available", systemImage: "heart.slash",
                description: Text("This device doesn't support HealthKit."))
        case .needsPermission:
            connectCard
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't read Apple Health", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await load() } }
            }
        case .ready(let values):
            readyContent(values)
        }
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "heart.text.square.fill")
                .font(.largeTitle)
                .foregroundStyle(.pink)
            Text("Connect Apple Health").font(.title2.bold())
            Text("WillToTrack reads your heart rate, HRV, VO2 max, sleep, workouts and a few other "
                 + "values to compute your own metrics. It never writes to Health and nothing "
                 + "leaves this iPhone.")
                .foregroundStyle(.secondary)
            Button("Connect Apple Health") { Task { await connect() } }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func readyContent(_ values: TodayValues) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                MetricCard(title: "Resting HR", systemImage: "heart.fill", reading: values.rhr,
                           format: { $0.formatted(.number.precision(.fractionLength(0))) })
                MetricCard(title: "HRV (SDNN)", systemImage: "waveform.path.ecg",
                           reading: values.hrv,
                           format: { $0.formatted(.number.precision(.fractionLength(0))) })
                MetricCard(title: "VO2 max", systemImage: "lungs.fill", reading: values.vo2,
                           format: { $0.formatted(.number.precision(.fractionLength(1))) })
            }
            SleepCard(reading: values.sleep)
            if values.anyEmpty {
                Text("A value stays empty when nothing has been recorded yet, or when access to it "
                     + "is off — HealthKit doesn't tell apps which types you declined. Check the "
                     + "Health app ▸ your profile picture ▸ Apps ▸ WillToTrack.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Loading

    private func load() async {
        let health = app.health
        guard health.isAvailable else {
            phase = .unavailable
            return
        }
        do {
            if try await health.authorizationRequest() == .shouldRequest {
                phase = .needsPermission
                return
            }
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        async let rhr = Self.reading { try await health.latestRestingHeartRate() }
        async let hrv = Self.reading { try await health.latestHeartRateVariability() }
        async let vo2 = Self.reading { try await health.latestVO2Max() }
        async let sleep = Self.reading { try await health.lastNightSleep(now: .now) }
        phase = .ready(TodayValues(rhr: await rhr, hrv: await hrv, vo2: await vo2, sleep: await sleep))
    }

    private func connect() async {
        do {
            try await app.health.requestReadAuthorization()
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        await load()
    }

    /// One card's result: a failure in one query doesn't hide the others.
    nonisolated private static func reading<T: Sendable>(
        _ fetch: @Sendable () async throws -> T?
    ) async -> Reading<T> {
        do {
            return try await fetch().map(Reading.value) ?? .empty
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

enum Reading<Value: Sendable>: Sendable {
    case value(Value)
    case empty
    case failed(String)

    var isEmpty: Bool {
        if case .empty = self { true } else { false }
    }
}

struct TodayValues: Sendable {
    var rhr: Reading<HealthSample>
    var hrv: Reading<HealthSample>
    var vo2: Reading<HealthSample>
    var sleep: Reading<SleepNight>

    var anyEmpty: Bool { rhr.isEmpty || hrv.isEmpty || vo2.isEmpty || sleep.isEmpty }
}

// MARK: - Cards

private struct MetricCard: View {
    let title: String
    let systemImage: String
    let reading: Reading<HealthSample>
    let format: (Double) -> String

    var body: some View {
        CardBox(title: title, systemImage: systemImage) {
            switch reading {
            case .value(let sample):
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(format(sample.value))
                        .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text(sample.unit).font(.subheadline).foregroundStyle(.secondary)
                }
                Text("\(timestamp(sample.date)) · \(sample.source)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .empty:
                Text("No data yet").font(.title3).foregroundStyle(.secondary)
            case .failed(let message):
                Text("Couldn't read").font(.title3).foregroundStyle(.red)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SleepCard: View {
    let reading: Reading<SleepNight>

    var body: some View {
        CardBox(title: "Last night's sleep", systemImage: "bed.double.fill") {
            switch reading {
            case .value(let night):
                Text(duration(night.asleep))
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                HStack(spacing: 12) {
                    ForEach(SleepStage.allCases, id: \.self) { stage in
                        if let seconds = night.stages[stage], seconds > 0 {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(stage.displayName).font(.caption).foregroundStyle(.secondary)
                                Text(duration(seconds)).font(.subheadline.weight(.medium))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                Text("\(night.start.formatted(date: .omitted, time: .shortened)) – "
                     + "\(timestamp(night.end)) · \(night.source)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .empty:
                Text("No sleep recorded").font(.title3).foregroundStyle(.secondary)
            case .failed(let message):
                Text("Couldn't read").font(.title3).foregroundStyle(.red)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CardBox<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// "Today 6:41 AM", "Yesterday 11:02 PM" or "8 Dec, 7:15 AM".
private func timestamp(_ date: Date) -> String {
    let calendar = Calendar.current
    let time = date.formatted(date: .omitted, time: .shortened)
    if calendar.isDateInToday(date) { return "Today \(time)" }
    if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
    return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
}

/// "7h 15m".
private func duration(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded())
    return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
}

#Preview("Data") {
    TodayView().environment(AppModel.preview())
}

#Preview("No data") {
    TodayView().environment(AppModel.preview(health: FakeHealthDataSource(hasData: false)))
}

#Preview("First launch") {
    TodayView().environment(AppModel.preview(health: FakeHealthDataSource(request: .shouldRequest)))
}
