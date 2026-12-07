import XCTest
@testable import WorkoutMergeCore

final class SegmentCyclingDistanceSummaryTests: XCTestCase {
    private func part(_ start: Double, _ end: Double, active: Double, distance: Double?, sport: String = "cycling") -> WorkoutPart {
        WorkoutPart(id: UUID(), sport: sport, indoor: false,
            start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
            activeDuration: active, distanceMeters: distance, energyKcal: 10)
    }

    func testExactTotalsSurviveGapRemovalAndInternalPause() throws {
        let plan = try MergePlan([part(1000, 1100, active: 80, distance: 1234.5),
                                  part(2000, 2040, active: 40, distance: 800.25),
                                  part(3000, 3030, active: 30, distance: 500)])
        let summaries = try SegmentCyclingDistanceSummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts)
        XCTAssertEqual(summaries.map(\.meters), [1234.5, 800.25, 500])
        XCTAssertEqual(summaries.reduce(0) { $0 + $1.meters }, plan.distanceMeters)
        XCTAssertEqual(summaries.map { $0.interval.start.timeIntervalSince1970 }, [1000, 1100, 1140])
        XCTAssertEqual(summaries.map { $0.interval.duration }, [100, 40, 30])
        XCTAssertEqual(summaries.map(\.originalID), plan.parts.map(\.id))
    }

    func testMissingSegmentTotalCannotBecomeZeroOrPartialDistance() throws {
        let plan = try MergePlan([part(0, 20, active: 20, distance: 10),
                                  part(100, 120, active: 20, distance: nil)])
        XCTAssertThrowsError(try SegmentCyclingDistanceSummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts)) {
            XCTAssertEqual($0 as? SegmentCyclingDistanceError, .missingTotal(segment: 2))
        }
    }

    func testKnownZeroTotalRemainsValid() throws {
        let plan = try MergePlan([part(0, 20, active: 20, distance: 0),
                                  part(100, 120, active: 20, distance: 5)])
        XCTAssertEqual(try SegmentCyclingDistanceSummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts).map(\.meters), [0, 5])
    }

    func testWalkingDistanceDoesNotUseCyclingPolicy() throws {
        let plan = try MergePlan([part(0, 20, active: 20, distance: nil, sport: "walking"),
                                  part(100, 120, active: 20, distance: nil, sport: "walking")])
        XCTAssertTrue(try SegmentCyclingDistanceSummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts).isEmpty)
    }
}
