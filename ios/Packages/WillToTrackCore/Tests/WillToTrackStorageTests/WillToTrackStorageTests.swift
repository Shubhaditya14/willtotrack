import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

@Test func grdbOpensInMemoryDatabase() throws {
    #expect(try WillToTrackStorage.sqliteVersion().hasPrefix("3."))
}

@Test func modelsPlaceholder() {
    #expect(WillToTrackModels.placeholder() == "WillToTrackModels")
}
