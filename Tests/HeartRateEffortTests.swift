import XCTest
@testable import WorkoutMergeCore

final class HeartRateEffortTests: XCTestCase {
    func testAnchorsAndClamping() {
        XCTAssertEqual(HeartRateEffort.estimate(averageBPM: 90, maximumBPM: 120), 1)
        XCTAssertEqual(HeartRateEffort.estimate(averageBPM: 165, maximumBPM: 190), 10)
        XCTAssertEqual(HeartRateEffort.estimate(averageBPM: 200, maximumBPM: 210), 10)
        XCTAssertEqual(HeartRateEffort.estimate(averageBPM: 40, maximumBPM: 60), 1)
        XCTAssertNil(HeartRateEffort.estimate(averageBPM: nil, maximumBPM: 150))
    }

    func testHalfPointRounding() {
        // 1 + (142 - 90) / 8 = 7.5
        XCTAssertEqual(HeartRateEffort.estimate(averageBPM: 142, maximumBPM: 170), 7.5)
    }
}
