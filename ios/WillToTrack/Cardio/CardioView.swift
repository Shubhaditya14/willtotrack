import SwiftUI
import WillToTrackModels
import WillToTrackStorage

/// Cardio tab: my zones, my plans (+ presets), and recent cardio workouts with their analysis.
struct CardioView: View {
    @Environment(AppModel.self) private var app
    @State private var templates: [CardioTemplate] = []
    @State private var zones: HeartRateZones?
    @State private var editing: CardioTemplate?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink {
                        HeartRateZonesView()
                    } label: {
                        ZonesSummary(zones: zones)
                    }
                }
                Section("My plans") {
                    if templates.isEmpty {
                        Text("Tap + to build a plan or start from a preset.").foregroundStyle(.secondary)
                    }
                    ForEach(templates) { t in
                        NavigationLink(value: t.id) {
                            HStack(spacing: Theme.Space.m) {
                                SymbolBadge(systemName: t.plan.activity.systemImage, tint: Theme.Palette.cardio, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).font(.headline)
                                    Text(CardioFormat.summary(t.plan)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { templates[$0].id }
                        Task { for id in ids { try? await app.database.deleteCardioTemplate(id: id) } }
                    }
                }
                RecentCardioSection()
            }
            .navigationTitle("Cardio")
            .navigationDestination(for: String.self) { CardioPlanDetailView(templateID: $0) }
            .toolbar {
                Menu("New plan", systemImage: "plus") {
                    Button("Blank plan", systemImage: "square.and.pencil") {
                        editing = CardioTemplate(name: "", plan: CardioPlan(
                            activity: .running, location: .outdoor,
                            blocks: [.init(iterations: 4, steps: [.init(kind: .work, goal: .time(seconds: 240)),
                                                                  .init(kind: .recovery, goal: .time(seconds: 120))])]))
                    }
                    Section("Presets") {
                        ForEach(CardioPlan.Preset.allCases) { preset in
                            Button(preset.name) { editing = CardioTemplate(name: preset.name, plan: preset.plan) }
                        }
                    }
                }
            }
            .sheet(item: $editing) { t in
                CardioBuilderView(template: t, zones: zones) { saved in path = [saved.id] }
            }
        }
        .task(id: app.activations) {
            zones = await CardioZones.current(database: app.database, health: app.health)
            do {
                for try await list in app.database.observeCardioTemplates() { templates = list }
            } catch {}
        }
    }
}

/// "Z1 121–135 · Z2 135–149 …" in zone colours.
struct ZonesSummary: View {
    let zones: HeartRateZones?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardHeader(title: "Heart rate zones", systemName: "heart.fill", tint: .red)
            if let zones {
                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { z in
                        VStack(spacing: 1) {
                            Text("Z\(z)").font(.caption2.weight(.bold))
                            Text("\(Int(zones.range(z).lowerBound.rounded()))").font(.caption2.monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(Self.color(z).opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                Text(zones.source == "custom" ? "Your custom zones" : "Karvonen, from HRmax \(Int(zones.hrMax.rounded())) and resting HR")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Needs your HRmax (or date of birth) and a week of resting HR.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: .blue
        case 2: .green
        case 3: .yellow
        case 4: .orange
        case 5: .red
        default: .gray
        }
    }
}
