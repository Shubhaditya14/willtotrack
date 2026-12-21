import SwiftUI
import WillToTrackModels

/// Column widths shared by the set table header and rows.
enum SetColumns {
    static let set: CGFloat = 34
    static let weight: CGFloat = 62
    static let reps: CGFloat = 46
    static let rpe: CGFloat = 38
    static let check: CGFloat = 34
}

struct SetTableHeader: View {
    let tracking: ExerciseTracking

    var body: some View {
        HStack(spacing: 6) {
            Text("SET").frame(width: SetColumns.set)
            Text("PREVIOUS").frame(maxWidth: .infinity)
            switch tracking {
            case .duration:
                Text("SECONDS").frame(width: SetColumns.weight + 6 + SetColumns.reps)
            case .assisted:
                Text("−KG").frame(width: SetColumns.weight)
                Text("REPS").frame(width: SetColumns.reps)
            case .weightReps:
                Text("KG").frame(width: SetColumns.weight)
                Text("REPS").frame(width: SetColumns.reps)
            }
            Text("RPE").frame(width: SetColumns.rpe)
            Image(systemName: "checkmark").frame(width: SetColumns.check)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

/// One row of the set table: SET · PREVIOUS · KG · REPS · RPE · ✓. Every edit is saved at once.
struct SetRow: View {
    let set: SetLog
    let number: String
    let previous: PreviousSet?
    let tracking: ExerciseTracking
    /// Routine target shown in an empty reps/seconds box ("8–12").
    var targetHint: String? = nil
    let workout: WorkoutModel
    /// This set holds a PR set in this workout (trophy badge).
    var isPR = false

    @State private var weight = ""
    @State private var reps = ""
    @State private var seconds = ""
    @FocusState private var focus: Field?

    private enum Field: Hashable { case weight, reps, seconds }

    private static let rpeValues = Array(stride(from: 6.0, through: 10.0, by: 0.5))

    var body: some View {
        HStack(spacing: 6) {
            typeMenu.frame(width: SetColumns.set)
                .overlay(alignment: .topTrailing) {
                    if isPR {
                        Image(systemName: "trophy.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                            .offset(x: 4, y: -4).accessibilityLabel("Personal record")
                    }
                }
            Text(WorkoutFormat.previous(previous, tracking: tracking))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { usePrevious() }
                .accessibilityHint("Copies last time's values")
            if tracking == .duration {
                numberField($seconds, field: .seconds, keyboard: .numberPad, hint: targetHint)
                    .frame(width: SetColumns.weight + 6 + SetColumns.reps)
            } else {
                numberField($weight, field: .weight, keyboard: .decimalPad, hint: nil)
                    .frame(width: SetColumns.weight)
                numberField($reps, field: .reps, keyboard: .numberPad, hint: targetHint)
                    .frame(width: SetColumns.reps)
            }
            rpeMenu.frame(width: SetColumns.rpe)
            Button {
                Task { await toggleComplete() }
            } label: {
                Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(set.isCompleted ? Color.green : Color.secondary)
            }
            .buttonStyle(.borderless)
            .frame(width: SetColumns.check)
            .accessibilityLabel(set.isCompleted ? "Completed" : "Complete set")
        }
        .onAppear(perform: load)
        .onChange(of: set) { if focus == nil { load() } }
        .onChange(of: weight) { persist() }
        .onChange(of: reps) { persist() }
        .onChange(of: seconds) { persist() }
        .sensoryFeedback(.success, trigger: set.isCompleted) { _, done in done }
    }

    private var typeMenu: some View {
        Menu {
            Picker("Set type", selection: Binding(
                get: { set.setType },
                set: { type in
                    var updated = set
                    updated.setType = type
                    Task { await workout.save(updated) }
                })) {
                ForEach(SetType.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            if set.startedAt == nil && !set.isCompleted {
                Button("Start set", systemImage: "play.fill") { Task { await workout.start(set) } }
            }
        } label: {
            Text(number)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color(for: set.setType))
                .frame(width: 28, height: 28)
                .background {
                    if set.startedAt != nil && !set.isCompleted {
                        Circle().fill(.tint.opacity(0.2))   // started, not finished yet
                    }
                }
        }
    }

    private var rpeMenu: some View {
        Menu {
            Button("No RPE") { setRPE(nil) }
            ForEach(Self.rpeValues, id: \.self) { value in
                Button(WorkoutFormat.rpe(value)) { setRPE(value) }
            }
        } label: {
            Text(set.rpe.map(WorkoutFormat.rpe) ?? "–")
                .font(.subheadline)
                .foregroundStyle(set.rpe == nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
    }

    private func numberField(_ text: Binding<String>, field: Field,
                             keyboard: UIKeyboardType, hint: String?) -> some View {
        TextField(hint ?? "–", text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .font(.body.monospacedDigit())
            .focused($focus, equals: field)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
    }

    private func color(for type: SetType) -> Color {
        switch type {
        case .warmup: .orange
        case .working: .primary
        case .drop: .purple
        case .failure: .red
        }
    }

    // MARK: Editing

    private func load() {
        weight = set.weightKg.map { WorkoutFormat.number(tracking == .assisted ? abs($0) : $0) } ?? ""
        reps = set.reps.map(String.init) ?? ""
        seconds = set.durationSeconds.map(WorkoutFormat.number) ?? ""
    }

    private func persist() {
        var updated = set
        if tracking == .duration {
            updated.durationSeconds = WorkoutFormat.parse(seconds)
        } else {
            let kg = WorkoutFormat.parse(weight)
            updated.weightKg = tracking == .assisted ? kg.map { -abs($0) } : kg
            updated.reps = WorkoutFormat.parse(reps).map { Int($0) }
        }
        guard updated != set else { return }
        Task { await workout.save(updated) }
    }

    private func usePrevious() {
        guard let previous else { return }
        if tracking == .duration {
            seconds = previous.durationSeconds.map(WorkoutFormat.number) ?? seconds
        } else {
            weight = previous.weightKg.map { WorkoutFormat.number(tracking == .assisted ? abs($0) : $0) } ?? weight
            reps = previous.reps.map(String.init) ?? reps
        }
    }

    private func setRPE(_ value: Double?) {
        var updated = set
        updated.rpe = value
        Task { await workout.save(updated) }
    }

    private func toggleComplete() async {
        if !set.isCompleted {
            let missing = tracking == .duration ? seconds.isEmpty : reps.isEmpty
            if missing { usePrevious() }
            if tracking == .duration ? seconds.isEmpty : reps.isEmpty {
                focus = tracking == .duration ? .seconds : .reps   // nothing to log yet
                return
            }
        }
        focus = nil
        persist()
        await workout.toggleComplete(set)
    }
}
