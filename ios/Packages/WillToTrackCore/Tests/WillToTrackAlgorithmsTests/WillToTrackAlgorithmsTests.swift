import Testing
@testable import WillToTrackAlgorithms

@Test func algoVersionMatchesPython() {
    // research/src/willtotrack_research/metrics/__init__.py: ALGO_VERSION = 1
    #expect(WillToTrackAlgorithms.algoVersion() == 1)
}
