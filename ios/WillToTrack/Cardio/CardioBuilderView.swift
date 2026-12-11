import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Create or edit a structured cardio plan: activity, location, warm-up, repeating blocks of
/// work/recovery steps, cool-down. Apple's support checks run live at the bottom.
struct CardioBuilderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var template: CardioTemplate
    let zones: HeartRateZones?
    var onSave: (CardioTemplate) -> Void = { _ in }

    private var problems: [String] { CardioWorkoutKit.problems(template.plan, zones: zones) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $template.name)
                    Picker("Activity", selection: $template.plan.activity) {
                        ForEach(CardioWorkoutKit.supportedActivities) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                    }
                    Picker("Location", selection: $template.plan.location) {
                        Text("Outdoor").tag(CardioPlan.Location.outdoor)
                        Text("Indoor").tag(CardioPlan.Location.indoor)
                    }
                    .pickerStyle(.segmented)
                }

                optionalStep("Warm-up", kind: .warmup, step: $template.plan.warmup, defaultGoal: .time(seconds: 600))

                ForEach($template.plan.blocks) { $block in
                    let number = (template.plan.blocks.firstIndex { $0.id == block.id } ?? 0) + 1
                    Section {
                        Stepper("Repeat \(block.iterations)×", value: $block.iterations, in: 1...30)
                        ForEach($block.steps) { $step in
                            NavigationLink {
                                StepEditorView(step: $step, zones: zones, allowsKindChange: true)
                            } label: {
                                StepRow(step: step, zones: zones)
                            }
                        }
                        .onDelete { block.steps.remove(atOffsets: $0) }
                        .onMove { block.steps.move(fromOffsets: $0, toOffset: $1) }
                        Menu("Add step", systemImage: "plus") {
                            Button("Work") { block.steps.append(.init(kind: .work, goal: .time(seconds: 240))) }
                            Button("Recovery") { block.steps.append(.init(kind: .recovery, goal: .time(seconds: 120))) }
                        }
                    } header: {
                        HStack {
                            Text("Block \(number)")
                            Spacer()
                            Button("Remove", role: .destructive) {
                                template.plan.blocks.removeAll { $0.id == block.id }
                            }
                            .font(.caption)
                        }
                    }
                }
                Section {
                    Button("Add interval block", systemImage: "plus.square.on.square") {
                        template.plan.blocks.append(.init(iterations: 4, steps: [
                            .init(kind: .work, goal: .time(seconds: 240)), .init(kind: .recovery, goal: .time(seconds: 120)),
                        ]))
                    }
                }

                optionalStep("Cool-down", kind: .cooldown, step: $template.plan.cooldown, defaultGoal: .open)

                Section {
                    if problems.isEmpty {
                        Label("Apple's Workout app accepts this plan", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    LabeledContent("Planned time", value: CardioFormat.planned(template.plan))
                } header: {
                    Text("Checks")
                } footer: {
                    Text("Zone and % HRmax targets become bpm ranges when you send the plan, using your zones at that moment.")
                }
            }
            .navigationTitle(template.name.isEmpty ? "New plan" : template.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            try? await app.database.saveCardioTemplate(template)
                            onSave(template)
                            dismiss()
                        }
                    }
                    .disabled(template.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
        }
    }

    @ViewBuilder
    private func optionalStep(_ title: String, kind: CardioPlan.StepKind, step: Binding<CardioPlan.Step?>,
                              defaultGoal: CardioPlan.Goal) -> some View {
        Section(title) {
            Toggle(title, isOn: Binding(
                get: { step.wrappedValue != nil },
                set: { step.wrappedValue = $0 ? CardioPlan.Step(kind: kind, goal: defaultGoal) : nil }))
            if let value = step.wrappedValue {
                NavigationLink {
                    StepEditorView(step: Binding(get: { step.wrappedValue ?? value }, set: { step.wrappedValue = $0 }),
                                   zones: zones, allowsKindChange: false)
                } label: {
                    StepRow(step: value, zones: zones)
                }
            }
        }
    }
}

struct StepRow: View {
    let step: CardioPlan.Step
    let zones: HeartRateZones?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(step.kind.title).fontWeight(step.kind == .work ? .semibold : .regular)
                Spacer()
                Text(CardioFormat.goal(step.goal)).monospacedDigit().foregroundStyle(.secondary)
            }
            if let target = CardioFormat.target(step.target, zones: zones) {
                Text(target).font(.caption).foregroundStyle(.tint)
            }
            if let note = step.note, !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One step: kind, goal (open / time / distance), target (zone / bpm / % HRmax / pace), note.
struct StepEditorView: View {
    @Binding var step: CardioPlan.Step
    let zones: HeartRateZones?
    let allowsKindChange: Bool

    private enum GoalKind: String, CaseIterable { case time = "Time", distance = "Distance", open = "Open" }
    private enum TargetKind: String, CaseIterable {
        case none = "None", zone = "HR zone", heartRate = "HR range", percent = "% HRmax", pace = "Pace"
    }

    private var goalKind: Binding<GoalKind> {
        Binding(get: {
            switch step.goal {
            case .time: .time
            case .distance: .distance
            case .open: .open
            }
        }, set: { kind in
            switch kind {
            case .time: step.goal = .time(seconds: 300)
            case .distance: step.goal = .distance(meters: 1000)
            case .open: step.goal = .open
            }
        })
    }

    private var targetKind: Binding<TargetKind> {
        Binding(get: {
            switch step.target {
            case .none: .none
            case .zone: .zone
            case .heartRate: .heartRate
            case .percentHRMax: .percent
            case .pace: .pace
            }
        }, set: { kind in
            switch kind {
            case .none: step.target = .none
            case .zone: step.target = .zone(2)
            case .heartRate:
                let r = CardioWorkoutKit.bpmRange(.zone(3), zones: zones) ?? 140...155
                step.target = .heartRate(low: r.lowerBound, high: r.upperBound)
            case .percent: step.target = .percentHRMax(low: 0.85, high: 0.9)
            case .pace: step.target = .pace(fast: 300, slow: 330)
            }
        })
    }

    var body: some View {
        Form {
            if allowsKindChange {
                Picker("Type", selection: $step.kind) {
                    Text("Work").tag(CardioPlan.StepKind.work)
                    Text("Recovery").tag(CardioPlan.StepKind.recovery)
                }
                .pickerStyle(.segmented)
            }
            Section("Goal") {
                Picker("Goal", selection: goalKind) {
                    ForEach(GoalKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch step.goal {
                case .time(let seconds):
                    Stepper("Minutes: \(Int(seconds) / 60)", value: Binding(
                        get: { Int(seconds) / 60 }, set: { step.goal = .time(seconds: Double($0 * 60 + Int(seconds) % 60)) }),
                            in: 0...300)
                    Stepper("Seconds: \(Int(seconds) % 60)", value: Binding(
                        get: { Int(seconds) % 60 }, set: { step.goal = .time(seconds: Double(Int(seconds) / 60 * 60 + $0)) }),
                            in: 0...45, step: 15)
                case .distance(let meters):
                    LabeledContent("Kilometres") {
                        TextField("km", value: Binding(get: { meters / 1000 }, set: { step.goal = .distance(meters: max($0, 0.01) * 1000) }),
                                  format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Stepper("± 100 m", value: Binding(get: { meters }, set: { step.goal = .distance(meters: max($0, 100)) }),
                            in: 100...100_000, step: 100)
                case .open:
                    Text("Ends when you tap to move on (a final cool-down ends with the workout).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("Target", selection: targetKind) {
                    ForEach(TargetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                targetEditor
            } header: {
                Text("Target")
            } footer: {
                Text("The Watch alerts you when you drift outside the target.")
            }
            Section("Note") {
                TextField("Shown on the Watch, e.g. “easy jog”", text: Binding(
                    get: { step.note ?? "" }, set: { step.note = $0.isEmpty ? nil : $0 }))
            }
        }
        .navigationTitle(step.kind.title)
    }

    @ViewBuilder
    private var targetEditor: some View {
        switch step.target {
        case .none:
            EmptyView()
        case .zone(let n):
            Picker("Zone", selection: Binding(get: { n }, set: { step.target = .zone($0) })) {
                ForEach(1...5, id: \.self) { z in
                    Text("Zone \(z)" + (zones.map { " · " + CardioFormat.bpm($0.range(z)) } ?? "")).tag(z)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        case .heartRate(let low, let high):
            Stepper("Low: \(Int(low)) bpm", value: Binding(get: { low }, set: { step.target = .heartRate(low: $0, high: max(high, $0)) }),
                    in: 60...220)
            Stepper("High: \(Int(high)) bpm", value: Binding(get: { high }, set: { step.target = .heartRate(low: min(low, $0), high: $0) }),
                    in: 60...220)
        case .percentHRMax(let low, let high):
            Stepper("Low: \(Int((low * 100).rounded())) %", value: Binding(
                get: { low }, set: { step.target = .percentHRMax(low: $0, high: max(high, $0)) }), in: 0.5...1, step: 0.01)
            Stepper("High: \(Int((high * 100).rounded())) %", value: Binding(
                get: { high }, set: { step.target = .percentHRMax(low: min(low, $0), high: $0) }), in: 0.5...1, step: 0.01)
            if let r = CardioWorkoutKit.bpmRange(step.target, zones: zones) {
                LabeledContent("Right now", value: CardioFormat.bpm(r))
            }
        case .pace(let fast, let slow):
            Stepper("Fastest: \(CardioFormat.pace(fast))", value: Binding(
                get: { fast }, set: { step.target = .pace(fast: $0, slow: max(slow, $0)) }), in: 120...900, step: 5)
            Stepper("Slowest: \(CardioFormat.pace(slow))", value: Binding(
                get: { slow }, set: { step.target = .pace(fast: min(fast, $0), slow: $0) }), in: 120...900, step: 5)
        }
    }
}
