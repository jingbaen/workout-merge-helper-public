import XCTest
@testable import WorkoutMergeCore

final class SegmentEnergySummaryTests: XCTestCase {
    private func part(_ start: Double, _ end: Double, active: Double, energy: Double?) -> WorkoutPart {
        WorkoutPart(id: UUID(), sport: "cycling", indoor: false,
            start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
            activeDuration: active, distanceMeters: 100, energyKcal: energy)
    }

    func testExactTotalsSurviveGapRemovalAndInternalPauseWithoutApportionment() throws {
        let plan = try MergePlan([part(1000, 1100, active: 80, energy: 12.5),
                                  part(2000, 2040, active: 40, energy: 8)])
        let timeline = WorkoutTimeline(plan: plan, mode: .continuous)
        let summaries = try SegmentEnergySummary.make(timeline.parts)
        XCTAssertEqual(summaries.map(\.kilocalories), [12.5, 8])
        XCTAssertEqual(summaries.reduce(0) { $0 + $1.kilocalories }, plan.energyKcal)
        XCTAssertEqual(summaries.map { $0.interval.start.timeIntervalSince1970 }, [1000, 1100])
        XCTAssertEqual(summaries.map { $0.interval.duration }, [100, 40])
        XCTAssertEqual(summaries.map(\.originalID), plan.parts.map(\.id))
    }

    func testMissingSegmentTotalCannotBecomeZeroOrPartialEnergy() throws {
        let plan = try MergePlan([part(0, 20, active: 20, energy: 10),
                                  part(100, 120, active: 20, energy: nil)])
        XCTAssertThrowsError(try SegmentEnergySummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts)) {
            XCTAssertEqual($0 as? SegmentEnergyError, .missingTotal(segment: 2))
        }
    }

    func testKnownZeroTotalRemainsValid() throws {
        let plan = try MergePlan([part(0, 20, active: 20, energy: 0),
                                  part(100, 120, active: 20, energy: 5)])
        XCTAssertEqual(try SegmentEnergySummary.make(WorkoutTimeline(plan: plan, mode: .continuous).parts).map(\.kilocalories), [0, 5])
    }
}
