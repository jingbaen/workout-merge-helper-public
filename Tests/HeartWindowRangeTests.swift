import XCTest
@testable import WorkoutMergeCore

final class HeartWindowRangeTests: XCTestCase {
    private func point(_ t: Double, _ bpm: Double) -> TimedHeartValue {
        TimedHeartValue(time: Date(timeIntervalSinceReferenceDate: t), bpm: bpm)
    }

    func testAllOffsetsAndExactBoundary() {
        let values = [point(22, 119), point(9, 100), point(19, 140), point(0, 110)]
        XCTAssertEqual(HeartWindowRange.maximum(values, seconds: 10), 40)
        XCTAssertEqual(HeartWindowRange.maximum(values, seconds: 9), 21)
    }

    func testSimultaneousValuesAndGaps() {
        XCTAssertNil(HeartWindowRange.maximum([], seconds: 10))
        XCTAssertNil(HeartWindowRange.maximum([point(0, 99), point(11, 140)], seconds: 10))
        XCTAssertEqual(HeartWindowRange.maximum([point(0, 90), point(0, 114)], seconds: 0), 24)
        XCTAssertEqual(HeartWindowRange.maximum([point(0, 90), point(1, 90)], seconds: 10), 0)
    }
}
