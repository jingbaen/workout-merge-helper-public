import XCTest
@testable import WorkoutMergeCore

final class WorkoutEffortTests: XCTestCase {
    func testArithmeticMeanUsesEachSegmentOnce() {
        XCTAssertEqual(WorkoutEffort.mean([3, 6, 9]), 6)
        XCTAssertEqual(WorkoutEffort.mean([4, 5]), 4.5)
    }
    func testMissingOrInvalidRatingsCannotBecomeACompleteScore() {
        let cases: [[Double?]] = [[], [nil, 7], [0, 7], [11, 7], [Double.nan, 7], [Double.infinity, 7]]
        for scores in cases {
            XCTAssertNil(WorkoutEffort.mean(scores))
        }
    }
    func testValidScaleEndpointsRemainValid() {
        XCTAssertEqual(WorkoutEffort.mean([1, 10]), 5.5)
    }
}
