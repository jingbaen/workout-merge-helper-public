import XCTest
import CoreLocation
@testable import WorkoutMergeCore

final class RouteDistanceTests: XCTestCase {
    private func location(_ latitude: Double, _ longitude: Double, accuracy: Double = 5) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                   altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: Date())
    }

    func testStraightLineDistance() {
        // Roughly 111 m per 0.001 degree of latitude.
        let route = [location(31.0, 121.0), location(31.001, 121.0), location(31.002, 121.0)]
        let meters = RouteDistance.meters(route)
        XCTAssertNotNil(meters)
        XCTAssertEqual(meters!, 222, accuracy: 5)
    }

    func testGlitchJumpIsSkipped() {
        let route = [location(31.0, 121.0), location(31.001, 121.0), location(32.0, 121.0)]
        let meters = RouteDistance.meters(route)
        XCTAssertNotNil(meters)
        XCTAssertEqual(meters!, 111, accuracy: 5)
    }

    func testSeparateRoutesNeverCountTheirJoiningEdge() {
        let a = [location(31.0, 121.0), location(31.001, 121.0)]
        let b = [location(31.003, 121.0), location(31.004, 121.0)]
        let total = RouteDistance.meters(routes: [a, b])!
        XCTAssertEqual(total, 222, accuracy: 5)
        XCTAssertGreaterThan(RouteDistance.meters(a + b)!, total + 100)
    }

    func testShortInputReturnsNil() {
        XCTAssertNil(RouteDistance.meters([]))
        XCTAssertNil(RouteDistance.meters([location(31.0, 121.0)]))
    }
}
