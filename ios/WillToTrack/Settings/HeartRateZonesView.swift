import SwiftUI
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Settings ▸ Heart rate zones: my Karvonen zones and an optional override (ALGORITHMS.md §11).
struct HeartRateZonesView: View {
    @Environment(AppModel.self) private var app
    @State private var hrMax: (value: Double, source: String)?
    @State private var hrRest: Double?
    @State private var custom: [Double]?
    @State private var loaded = false

    private var karvonen: [Double]? {
        guard let hrMax, let hrRest, hrMax.value > hrRest else { return nil }
        return CardioMetrics.hrZones(hrRest: hrRest, hrMax: hrMax.value)
    }

    private var shown: HeartRateZones? {
        if let custom { return HeartRateZones(lowerBPM: custom, hrMax: max(hrMax?.value ?? 220, custom[4]), hrRest: hrRest, source: "custom") }
        guard let karvonen, let hrMax else { return nil }
        return HeartRateZones(lowerBPM: karvonen, hrMax: hrMax.value, hrRest: hrRest, source: "karvonen")
    }

    var body: some View {
        List {
            Section("Your zones") {
                if let zones = shown {
                    ForEach(1...5, id: \.self) { z in
                        LabeledContent {
                            Text(CardioFormat.bpm(zones.range(z))).monospacedDigit()
                        } label: {
                            Label("Zone \(z)", systemImage: "circle.fill").foregroundStyle(ZonesSummary.color(z))
                        }
                    }
                } else if loaded {
                    Text("Needs HRmax (a hard Watch workout, or your date of birth in Settings ▸ Profile) and resting HR from the last week.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("HRmax", value: hrMax.map { "\(Int($0.value.rounded())) bpm (\($0.source == "observed" ? "highest recorded" : "Tanaka, from age"))" } ?? "—")
                LabeledContent("Resting HR (7-day median)", value: hrRest.map { "\(Int($0.rounded())) bpm" } ?? "—")
            } header: {
                Text("Inputs")
            } footer: {
                Text("Zone n starts at resting HR + f × (HRmax − resting HR), f = 50 / 60 / 70 / 80 / 90 % "
                     + "(Karvonen 1957 heart-rate reserve; the decile edges are our choice — ALGORITHMS.md §11). "
                     + "Resting HR changes daily, so computed zones move a little.")
            }
            Section {
                Toggle("Use my own zones", isOn: Binding(
                    get: { custom != nil },
                    set: { on in
                        custom = on ? (karvonen ?? [120, 135, 150, 165, 180]).map { $0.rounded() } : nil
                        save()
                    }))
                if let values = custom {
                    ForEach(0..<5, id: \.self) { i in
                        Stepper("Zone \(i + 1) starts at \(Int(values[i])) bpm", value: Binding(
                            get: { values[i] },
                            set: { v in
                                var next = values
                                next[i] = v
                                // Keep edges strictly ascending.
                                for j in (i + 1)..<5 { next[j] = max(next[j], next[j - 1] + 1) }
                                for j in stride(from: i - 1, through: 0, by: -1) { next[j] = min(next[j], next[j + 1] - 1) }
                                custom = next
                                save()
                            }), in: 60...220)
                    }
                }
            } footer: {
                Text("Custom zones are used for new plans and for time-in-zone. Plans already sent to the Watch keep their bpm.")
            }
        }
        .navigationTitle("Heart rate zones")
        .task {
            hrMax = try? await HeartRateProfile.hrMax(database: app.database, health: app.health, at: Date())
            hrRest = try? await app.health.restingHeartRateMedian(days: 7, endingAt: Date())
            custom = try? await app.database.zoneOverride()
            loaded = true
        }
    }

    private func save() {
        let value = custom
        Task { try? await app.database.setZoneOverride(value) }
    }
}
