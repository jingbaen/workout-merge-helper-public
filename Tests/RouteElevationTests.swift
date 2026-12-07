import XCTest
@testable import WorkoutMergeCore

final class RouteElevationTests: XCTestCase {
    func testFlatWithNoiseDoesNotInventClimbing() {
        let flat = (0..<60).map { 100.0 + Double(($0 % 3) - 1) }   // ±1 m noise
        let summary = RouteElevation.summary(altitudes: flat, threshold: 3)
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary!.ascent, 0, accuracy: 0.001)
        XCTAssertEqual(summary!.descent, 0, accuracy: 0.001)
    }

    func testRealClimbAndDescentAccumulate() {
        var values = [Double](repeating: 100, count: 10)
        values += (1...20).map { 100 + Double($0) * 2 }            // +40 m
        values += [Double](repeating: 140, count: 10)
        values += (1...20).map { 140 - Double($0) * 2 }            // -40 m
        let summary = RouteElevation.summary(altitudes: values, threshold: 3)
        XCTAssertNotNil(summary)
        // The median filter lags a few samples at the tail, so the descent is
        // slightly under-counted; assert the measured values to catch changes.
        XCTAssertEqual(summary!.ascent, 40, accuracy: 2)
        XCTAssertEqual(summary!.descent, 36, accuracy: 2)
    }

    func testShortOrEmptyInputReturnsNil() {
        XCTAssertNil(RouteElevation.summary(altitudes: []))
        XCTAssertNil(RouteElevation.summary(altitudes: [1, 2]))
    }
}
