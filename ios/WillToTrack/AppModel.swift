import Foundation
import Observation
import WillToTrackStorage

/// App-wide state shared through the SwiftUI environment.
@Observable
final class AppModel {
    enum SeedStatus: Equatable {
        case idle, seeding
        case done(SeedResult)
        case failed(String)
    }

    let database: AppDatabase
    private(set) var seedStatus = SeedStatus.idle

    init(database: AppDatabase) {
        self.database = database
    }

    /// Seeds the exercise table from the bundled exercises.json when its version changed.
    func seedIfNeeded() async {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") else {
            seedStatus = .failed("exercises.json is missing from the app bundle.")
            return
        }
        seedStatus = .seeding
        do {
            seedStatus = .done(try await database.seedExercisesIfNeeded(from: url))
        } catch {
            seedStatus = .failed(String(describing: error))
        }
    }

    /// In-memory database for SwiftUI previews.
    static func preview() -> AppModel {
        AppModel(database: try! AppDatabase.inMemory())
    }
}
