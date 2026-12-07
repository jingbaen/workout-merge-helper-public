import XCTest
@testable import WorkoutMergeCore

final class RouteFidelityTests: XCTestCase {
    private func point(_ latitude: Double = 30, _ longitude: Double = 120, _ time: Double = 100) -> RouteAuditPoint {
        RouteAuditPoint(latitude: latitude, longitude: longitude, time: time)
    }
    func testDetectsCoordinateCorruptionEvenWhenCountsMatch() {
        let result = RouteFidelity(expected: [point(), point(30.001)], actual: [point(), point(30.1)])
        XCTAssertEqual(result.differentCoordinates, 1)
        XCTAssertFalse(result.matches)
    }
    func testDetectsMissingPointsAndWrongTimeShift() {
        let result = RouteFidelity(expected: [point(), point(30, 120, 101)], actual: [point(30, 120, 110)])
        XCTAssertEqual(result.missingPoints, 1)
        XCTAssertEqual(result.differentTimes, 1)
        XCTAssertFalse(result.matches)
    }
    func testAllowsStoragePrecisionWithoutChangingRoute() {
        XCTAssertTrue(RouteFidelity(expected: [point()], actual: [point(30.00000001, 120, 100.001)]).matches)
    }
    func testDetectsLongInternalEdge() {
        XCTAssertGreaterThan(RouteFidelity.longestEdge([point(), point(30.01)]), 1000)
        XCTAssertEqual(RouteFidelity.longestEdge([]), 0)
    }
}
