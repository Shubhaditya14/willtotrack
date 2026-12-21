import SwiftUI
import WillToTrackModels
import WillToTrackStorage

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var exerciseCount: Int?
    @State private var datasetVersion: String?
    @State private var sex: String?
    @State private var birthDay: String?
    @State private var bodyweight: Double?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Default rest timer", selection: Binding(
                        get: { app.workout.defaultRest },
                        set: { seconds in Task { await app.workout.setDefaultRest(seconds) } })) {
                        ForEach(RestTime.choices, id: \.self) { Text(WorkoutFormat.rest($0)).tag($0) }
                    }
                } header: {
                    Text("Workouts")
                } footer: {
                    Text("Starts automatically when you tick a set. Each exercise can override it "
                         + "from its ⋯ menu during a workout.")
                }
                Section {
                    Picker("Biological sex", selection: Binding(
                        get: { sex },
                        set: { value in
                            sex = value
                            Task { try? await app.database.setProfileValue("sex", value) }
                        })) {
                        Text("Not set").tag(String?.none)
                        Text("Male").tag(Optional("male"))
                        Text("Female").tag(Optional("female"))
                    }
                    if let birthDay, let date = JournalDay.interval(birthDay)?.start {
                        DatePicker("Date of birth", selection: Binding(
                            get: { date },
                            set: { setBirthDay(JournalDay.string($0)) }), in: ...Date(), displayedComponents: .date)
                    } else {
                        Button("Add date of birth") { setBirthDay("2000-01-01") }
                    }
                    LabeledContent("Bodyweight") {
                        TextField("kg", value: Binding(
                            get: { bodyweight },
                            set: { value in
                                bodyweight = value.flatMap { $0 > 0 ? $0 : nil }
                                Task { try? await app.database.setBodyweightKg(bodyweight) }
                            }), format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Button("Fill from Apple Health") {
                        Task {
                            if let kg = try? await app.health.latestBodyMassKg() {
                                bodyweight = (kg * 10).rounded() / 10
                                try? await app.database.setBodyweightKg(bodyweight)
                            }
                            let profile = await app.health.profile()
                            if let value = profile.sex {
                                sex = value
                                try? await app.database.setProfileValue("sex", value)
                            }
                            if let birth = profile.dateOfBirth, let y = birth.year, let m = birth.month, let d = birth.day {
                                setBirthDay(String(format: "%04d-%02d-%02d", y, m, d))
                            }
                        }
                    }
                } header: {
                    Text("Profile")
                } footer: {
                    Text("Stays on this iPhone. Sex selects the Banister TRIMP constants; age gives the "
                         + "Tanaka HRmax fallback until your Watch has recorded a hard effort; bodyweight unlocks "
                         + "the bodyweight trophies.")
                }
                Section("Cardio") {
                    NavigationLink {
                        HeartRateZonesView()
                    } label: {
                        Label("Heart rate zones", systemImage: "heart.circle")
                    }
                }
                Section("Exercise library") {
                    LabeledContent("Exercises", value: exerciseCount.map(String.init) ?? "—")
                    LabeledContent("Dataset version", value: datasetVersion ?? "—")
                    if case .failed(let message) = app.seedStatus {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                }
                Section("Data") {
                    NavigationLink {
                        ExportView()
                    } label: {
                        Label("Export data", systemImage: "square.and.arrow.up.on.square")
                    }
                }
                Section {
                    NavigationLink("Attributions") { AttributionsView() }
                }
            }
            .navigationTitle("Settings")
            .task {
                sex = try? await app.database.profileValue("sex")
                birthDay = try? await app.database.profileValue("birth_date")
                bodyweight = try? await app.database.bodyweightKg()
            }
            .task(id: app.seedStatus) {
                exerciseCount = try? await app.database.exerciseCount()
                datasetVersion = try? await app.database.seededDatasetVersion()
            }
        }
    }
}

extension SettingsView {
    private func setBirthDay(_ day: String) {
        birthDay = day
        Task { try? await app.database.setProfileValue("birth_date", day) }
    }
}

#Preview {
    SettingsView().environment(AppModel.preview())
}
