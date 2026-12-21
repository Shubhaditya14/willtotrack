import SwiftUI
import WillToTrackModels
import WillToTrackStorage

struct ExerciseDetailView: View {
    let exercise: Exercise

    var body: some View {
        List {
            Section {
                ExerciseDemoView(exercise: exercise)
                    .frame(maxWidth: .infinity)
            }

            ExerciseProgressSections(exercise: exercise)

            Section("Muscles") {
                LabeledContent("Primary", value: names(exercise.primaryMuscles))
                if !exercise.secondaryMuscles.isEmpty {
                    LabeledContent("Secondary", value: names(exercise.secondaryMuscles))
                }
            }

            Section("Details") {
                if !exercise.aliases.isEmpty {
                    LabeledContent("Also called", value: exercise.aliases.joined(separator: ", "))
                }
                LabeledContent("Equipment", value: exercise.equipment.displayName)
                LabeledContent("Category", value: exercise.category.displayName)
                if let level = exercise.level { LabeledContent("Level", value: level.capitalized) }
                if let mechanic = exercise.mechanic {
                    LabeledContent("Mechanic", value: mechanic.capitalized)
                }
                if let force = exercise.force { LabeledContent("Force", value: force.capitalized) }
            }

            if !exercise.instructions.isEmpty {
                Section("Instructions") {
                    ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(step)
                        }
                    }
                }
            }

            Section("Source") {
                LabeledContent("Dataset", value: exercise.source)
                if let sourceID = exercise.sourceID { LabeledContent("ID", value: sourceID) }
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func names(_ muscles: [Muscle]) -> String {
        muscles.isEmpty ? "—" : muscles.map(\.displayName).joined(separator: ", ")
    }
}

/// Looping GIF, two-photo flipbook, or a placeholder, with the media's copyright notice.
/// An `alias` demo shows another exercise's demo (and that exercise's notice).
struct ExerciseDemoView: View {
    let exercise: Exercise
    @Environment(AppModel.self) private var app
    @State private var source: Exercise?
    @State private var gif: UIImage?
    @State private var frames: [UIImage] = []
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 8) {
            demo
            if let source, source.id != exercise.id {
                Text("Demo: \(source.name)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let attribution = source?.attribution {
                Text(attribution)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: exercise.id) { await load() }
    }

    @ViewBuilder
    private var demo: some View {
        Group {
            if let gif {
                AnimatedImage(image: gif)
                    .frame(width: 240, height: 240)
            } else if !frames.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let index = Int(context.date.timeIntervalSinceReferenceDate) % frames.count
                    Image(uiImage: frames[index]).resizable().scaledToFit()
                }
                .frame(maxHeight: 260)
            } else if loaded {
                ContentUnavailableView(
                    "No demo", systemImage: "photo",
                    description: Text((source ?? exercise).demoFiles.isEmpty
                        ? "This exercise has no demo yet."
                        : "Demo media isn't in this build — run scripts/import_exercises.py and rebuild."))
            } else {
                ProgressView().frame(height: 240)
            }
        }
    }

    private func load() async {
        var shown = exercise
        if exercise.demoKind == .alias, let ref = exercise.demoRef,
           let target = try? await app.database.exercise(id: ref) {
            shown = target
        }
        source = shown
        switch shown.demoKind {
        case .datasetGIF:
            if let file = shown.demoFiles.first {
                gif = await ExerciseMedia.animatedGIF(named: file)
            }
        case .datasetFrames:
            var images: [UIImage] = []
            for file in shown.demoFiles {
                if let image = await ExerciseMedia.image(named: file) { images.append(image) }
            }
            frames = images
        case .alias, .userVideo, .none:
            break  // user videos: Phase 2.3
        }
        loaded = true
    }
}

#Preview {
    NavigationStack {
        ExerciseDetailView(exercise: Exercise(
            id: "hasaneyldrm:0001", name: "3/4 Sit-Up", equipment: .bodyweight,
            primaryMuscles: [.abs], secondaryMuscles: [.lowerBack],
            instructions: ["Lie flat on your back.", "Curl up to 45°."], demoKind: .datasetGIF,
            demoFiles: ["gv_0001.gif"], attribution: "© Gym visual — https://gymvisual.com/",
            source: "hasaneyldrm", sourceID: "0001"))
    }
    .environment(AppModel.preview())
}
