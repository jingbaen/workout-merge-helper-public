import XCTest
@testable import WorkoutMergeCore

final class RouteContinuityTests: XCTestCase {
    func testOnlyAnomalousTransitionsNeedPause() {
        XCTAssertTrue(RouteContinuity.isAbnormal(distance: 11000, elapsed: 4, previousAccuracy: 5, nextAccuracy: 5))
        XCTAssertFalse(RouteContinuity.isAbnormal(distance: 60, elapsed: 1, previousAccuracy: 5, nextAccuracy: 5))
        XCTAssertFalse(RouteContinuity.isAbnormal(distance: 500, elapsed: 120, previousAccuracy: 5, nextAccuracy: 5))
        XCTAssertFalse(RouteContinuity.isAbnormal(distance: 180, elapsed: 1, previousAccuracy: 50, nextAccuracy: 50))
        XCTAssertEqual(RouteContinuity.pause(required: true, existing: 4), 11)
        XCTAssertEqual(RouteContinuity.pause(required: false, existing: 0), 0)
    }
    func testZeroAndMissingTotalsHaveDifferentMeanings() {
        XCTAssertEqual(ResolvedTotal.firstValid([(0, "workout"), (20, "gps")])?.value, 0)
        XCTAssertEqual(ResolvedTotal.firstValid([(.nan, "workout"), (20, "gps")])?.source, "gps")
        XCTAssertNil(ResolvedTotal.firstValid([(nil, "workout"), (-1, "gps")]))
    }
}
