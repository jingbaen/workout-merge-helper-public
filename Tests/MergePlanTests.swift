import XCTest
@testable import WorkoutMergeCore

final class MergePlanTests: XCTestCase {
    func part(_ start: Double, _ end: Double, active: Double? = nil,
              sport: String = "cycling", indoor: Bool? = false,
              distance: Double? = 1000, energy: Double? = 50, id: UUID = UUID(),
              ascent: Double? = nil, descent: Double? = nil) -> WorkoutPart {
        WorkoutPart(id: id, sport: sport, indoor: indoor,
                    start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                    activeDuration: active ?? end - start, distanceMeters: distance, energyKcal: energy,
                    ascentMeters: ascent, descentMeters: descent)
    }

    func testLongWorkoutDoesNotHaveOneHourLimit() throws {
        let plan = try MergePlan([part(0, 18000), part(18600, 36600)])
        XCTAssertEqual(plan.active, 36000)
        XCTAssertEqual(plan.elapsed, 36600)
        XCTAssertEqual(plan.paused, 600)
    }
    func testSortAndInternalPauses() throws {
        let plan = try MergePlan([part(4200, 7800, active: 3000), part(0, 3600, active: 3300)])
        XCTAssertEqual(plan.parts[0].start, Date(timeIntervalSince1970: 0))
        XCTAssertEqual(plan.active, 6300)
        XCTAssertEqual(plan.paused, 1500)
        XCTAssertEqual(plan.distanceMeters, 2000)
    }
    func testCrossMidnightAndMultipleParts() throws {
        let plan = try MergePlan([part(86000, 87000), part(88000, 90000), part(90000, 91000)])
        XCTAssertEqual(plan.active, 4000)
        XCTAssertEqual(plan.paused, 1000)
    }
    func testMissingQuantitiesStayUnknown() throws {
        let plan = try MergePlan([part(0, 10, distance: nil), part(20, 30, energy: nil)])
        XCTAssertNil(plan.distanceMeters)
        XCTAssertNil(plan.energyKcal)
    }
    func testOverlappingRejected() {
        XCTAssertThrowsError(try MergePlan([part(0, 100), part(99, 200)])) { XCTAssertEqual($0 as? MergeError, .overlapping) }
    }
    func testDuplicatesRejected() {
        let p = part(0, 100)
        XCTAssertThrowsError(try MergePlan([p, p])) { XCTAssertEqual($0 as? MergeError, .duplicate) }
    }
    func testIncompatibleSportsAndEnvironments() {
        XCTAssertThrowsError(try MergePlan([part(0, 10), part(20, 30, sport: "walking")]))
        XCTAssertThrowsError(try MergePlan([part(0, 10), part(20, 30, indoor: true)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10), part(20, 30, indoor: nil)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, sport: "running"), part(20, 30, sport: "running")]))
    }
    func testInvalidTimesAndValues() {
        XCTAssertThrowsError(try MergePlan([part(10, 0), part(20, 30)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, active: 11), part(20, 30)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, distance: -.infinity), part(20, 30)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, active: .nan), part(20, 30)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10)]))
    }
    func testFourSegmentsWithThreeGapsAndInternalPauses() throws {
        let plan = try MergePlan([part(100, 140, active: 30), part(0, 10), part(60, 90), part(20, 50, active: 25)])
        XCTAssertEqual(plan.parts.count, 4)
        XCTAssertEqual(plan.gaps.map(\.duration), [10, 10, 10])
        XCTAssertEqual(plan.active, 95)
        XCTAssertEqual(plan.paused, 45)
        XCTAssertEqual(plan.distanceMeters, 4000)
        XCTAssertEqual(plan.energyKcal, 200)
    }
    func testAdjacentWalkingSegmentsHaveNoInventedGap() throws {
        let plan = try MergePlan([part(10, 30, sport: "walking"), part(0, 10, sport: "walking")])
        XCTAssertTrue(plan.gaps.isEmpty)
        XCTAssertEqual(plan.paused, 0)
    }
    func testTotalOverflowRejected() {
        XCTAssertThrowsError(try MergePlan([part(0, 10, distance: .greatestFiniteMagnitude), part(20, 30, distance: .greatestFiniteMagnitude)]))
    }
    func testElevationTotalsUseAllParts() throws {
        let plan = try MergePlan([part(30, 50, ascent: 40, descent: 12), part(0, 20, ascent: 120, descent: 80), part(60, 80, ascent: 0, descent: 10)])
        XCTAssertEqual(plan.ascentMeters, 160)
        XCTAssertEqual(plan.descentMeters, 102)
    }
    func testMissingElevationIsUnknownRatherThanZero() throws {
        let plan = try MergePlan([part(0, 10, ascent: 30, descent: 8), part(20, 30, ascent: nil, descent: 2)])
        XCTAssertNil(plan.ascentMeters)
        XCTAssertEqual(plan.descentMeters, 10)
    }
    func testInvalidAndOverflowingElevationRejected() {
        XCTAssertThrowsError(try MergePlan([part(0, 10, ascent: -1), part(20, 30, ascent: 5)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, ascent: .nan), part(20, 30, ascent: 5)]))
        XCTAssertThrowsError(try MergePlan([part(0, 10, ascent: .greatestFiniteMagnitude), part(20, 30, ascent: .greatestFiniteMagnitude)]))
    }
}
