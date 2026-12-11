import SwiftUI
import WillToTrackModels
import WillToTrackStorage
import WorkoutKit

/// One plan: its steps with targets in bpm, Apple's checks, "Preview & send to Watch" (system
/// sheet) and scheduling into the Watch's Workout app.
struct CardioPlanDetailView: View {
    @Environment(AppModel.self) private var app
    let templateID: String
    @State private var template: CardioTemplate?
    @State private var zones: HeartRateZones?
    @State private var showPreview = false
    @State private var editing: CardioTemplate?
    @State private var scheduling = false
    @State private var scheduleDate = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now
    @State private var scheduled: [ScheduledWorkoutPlan] = []
    @State private var message: String?

    var body: some View {
        Group {
            if let template {
                content(template)
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func content(_ template: CardioTemplate) -> some View {
        let problems = CardioWorkoutKit.problems(template.plan, zones: zones)
        let plan = CardioWorkoutKit.workoutPlan(template, zones: zones)
        return List {
            Section {
                Label("\(template.plan.activity.title) · \(template.plan.location.rawValue.capitalized)",
                      systemImage: template.plan.activity.systemImage)
                LabeledContent("Planned time", value: CardioFormat.planned(template.plan))
            }
            if let w = template.plan.warmup {
                Section("Warm-up") { StepRow(step: w, zones: zones) }
            }
            ForEach(Array(template.plan.blocks.enumerated()), id: \.element.id) { i, block in
                Section(template.plan.blocks.count > 1 ? "Block \(i + 1) · \(block.iterations)×" : "\(block.iterations)×") {
                    ForEach(block.steps) { StepRow(step: $0, zones: zones) }
                }
            }
            if let c = template.plan.cooldown {
                Section("Cool-down") { StepRow(step: c, zones: zones) }
            }
            Section {
                if problems.isEmpty {
                    Button("Preview & send to Watch", systemImage: "applewatch.radiowaves.left.and.right") { showPreview = true }
                    Button("Schedule…", systemImage: "calendar.badge.plus") { scheduling = true }
                } else {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Preview opens Apple's sheet — tap its send button to put the workout on your Watch "
                     + "(Workout app ▸ Custom). Scheduled workouts appear at the top of the Workout app on that day. "
                     + "HR targets are frozen as bpm when sent.")
            }
            if !scheduled.isEmpty {
                Section("Scheduled") {
                    ForEach(scheduled, id: \.self) { item in
                        Text(Calendar.current.date(from: item.date)?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    }
                    .onDelete { offsets in
                        let items = offsets.map { scheduled[$0] }
                        Task {
                            for item in items { await WorkoutScheduler.shared.remove(item.plan, at: item.date) }
                            await loadScheduled()
                        }
                    }
                }
            }
        }
        .navigationTitle(template.name)
        .toolbar { Button("Edit") { editing = template } }
        .workoutPreview(plan, isPresented: $showPreview)
        .sheet(item: $editing) { t in
            CardioBuilderView(template: t, zones: zones) { saved in self.template = saved }
        }
        .sheet(isPresented: $scheduling) {
            NavigationStack {
                Form {
                    DatePicker("When", selection: $scheduleDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                }
                .navigationTitle("Schedule")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scheduling = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Schedule") { Task { await schedule(plan) } }
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    private func load() async {
        template = try? await app.database.cardioTemplate(id: templateID)
        zones = await CardioZones.current(database: app.database, health: app.health)
        await loadScheduled()
    }

    private func loadScheduled() async {
        guard WorkoutScheduler.isSupported, await SchedulerAccess.current(requestIfNeeded: false) == .authorized else { return }
        let id = UUID(uuidString: templateID)
        scheduled = await WorkoutScheduler.shared.scheduledWorkouts.filter { $0.plan.id == id }
    }

    /// WorkoutKit asks once for permission to put workouts on the Watch.
    private func schedule(_ plan: WorkoutPlan) async {
        scheduling = false
        guard WorkoutScheduler.isSupported else {
            message = "Scheduling needs an Apple Watch paired with this iPhone."
            return
        }
        let scheduler = WorkoutScheduler.shared
        guard await SchedulerAccess.current(requestIfNeeded: true) == .authorized else {
            message = "WillToTrack isn't allowed to schedule workouts. You can allow it in the Settings app "
                + "(Privacy & Security ▸ Health ▸ WillToTrack)."
            return
        }
        guard await scheduler.scheduledWorkouts.count < WorkoutScheduler.maxAllowedScheduledWorkoutCount else {
            message = "The Watch already has \(WorkoutScheduler.maxAllowedScheduledWorkoutCount) scheduled workouts — remove one first."
            return
        }
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: scheduleDate)
        await scheduler.schedule(plan, at: when)
        message = "Scheduled for \(scheduleDate.formatted(date: .abbreviated, time: .shortened))."
        await loadScheduled()
    }
}
