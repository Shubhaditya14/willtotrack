import SwiftUI

struct RootView: View {
    var body: some View {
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
    }
}

#Preview {
    let app = AppModel.preview()
    RootView()
        .environment(app)
        .task { await app.seedIfNeeded() }
}
