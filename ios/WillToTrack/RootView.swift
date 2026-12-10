import SwiftUI
import WillToTrackModels

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var restsFinished = 0

    var body: some View {
        @Bindable var workout = app.workout
        TabView {
            Tab("Today", systemImage: "heart.text.square") {
                TodayView()
            }
            Tab("Strength", systemImage: "dumbbell") {
                StrengthView()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .modifier(ResumeWorkoutAccessory())
        .fullScreenCover(isPresented: $workout.isPresented) {
            ActiveWorkoutView()
        }
        .task(id: app.activations) { await app.workout.observe() }
        .task(id: app.workout.active?.session.restEndsAt) {
            // Rest ran out while the app is open: haptic + clear (the notification covers locked).
            guard let end = app.workout.active?.session.restEndsAt else { return }
            if end.timeIntervalSinceNow > 0 {
                try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            }
            guard !Task.isCancelled else { return }
            restsFinished += 1
            await app.workout.endRest()
        }
        .sensoryFeedback(.success, trigger: restsFinished)
    }
}

/// "Workout in progress" bar above the tab bar on every tab; tap to reopen the workout.
private struct ResumeWorkoutAccessory: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: app.workout.active != nil) { ResumeWorkoutBar() }
        } else {
            content.safeAreaInset(edge: .bottom) {
                if app.workout.active != nil {
                    ResumeWorkoutBar()
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(.bar, in: Capsule())
                        .padding(.horizontal)
                        .padding(.bottom, 56)
                }
            }
        }
    }
}

struct ResumeWorkoutBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let workout = app.workout.active {
            Button {
                app.workout.isPresented = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(workout.session.name ?? "Workout")
                            .font(.subheadline.weight(.semibold))
                        if let rest = workout.session.restEndsAt, rest > .now {
                            Text("Rest \(Text(timerInterval: Date.now...rest, countsDown: true))")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text(workout.session.startedAt, style: .timer)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text("Resume").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                }
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Resume workout")
        }
    }
}

#Preview {
    let app = AppModel.preview()
    RootView()
        .environment(app)
        .task { await app.seedIfNeeded() }
}
