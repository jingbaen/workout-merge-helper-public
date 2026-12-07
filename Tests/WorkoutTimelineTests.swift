import XCTest
@testable import WorkoutMergeCore

final class WorkoutTimelineTests: XCTestCase {
    func testRouteKeepsBoundaryLocationsAndTranslatesEveryPointTogether() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let target = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        let dates = [999.0, 1000, 1005, 1020, 1021].map(Date.init(timeIntervalSince1970:))
        let mapped = try target.shiftedRouteTimestamps(dates)
        XCTAssertEqual(mapped.map { $0.timeIntervalSince1970 }, [9, 10, 15, 30, 31])
        XCTAssertEqual(mapped.count, dates.count)
        let realTime = WorkoutTimeline(plan: plan, mode: .realTime).parts[1]
        XCTAssertEqual(try realTime.shiftedRouteTimestamps(dates), dates)
    }

    func testRouteRejectsUnorderedTimestampsRatherThanDroppingLocations() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let target = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        XCTAssertThrowsError(try target.shiftedRouteTimestamps([1002.0, 1001.0].map(Date.init(timeIntervalSince1970:))))
    }

    func part(_ start: Double, _ end: Double, active: Double? = nil) -> WorkoutPart {
        WorkoutPart(id: UUID(), sport: "cycling", indoor: false, start: Date(timeIntervalSince1970: start),
                    end: Date(timeIntervalSince1970: end), activeDuration: active ?? end - start, distanceMeters: 1000, energyKcal: 50)
    }
    func testThreeDistantSegmentsBecomeAdjacentWithoutRemovingInternalPause() throws {
        let plan = try MergePlan([part(10000, 10030, active: 20), part(0, 10), part(1000, 1020)])
        let timeline = WorkoutTimeline(plan: plan, mode: .continuous)
        XCTAssertEqual(timeline.parts.map { $0.start.timeIntervalSince1970 }, [0, 10, 30])
        XCTAssertEqual(timeline.end.timeIntervalSince1970, 60)
        XCTAssertEqual(timeline.elapsed - plan.active, 10)
        XCTAssertEqual(timeline.removedGap, 9970)
    }
    func testRealTimeModeKeepsOffsetsAndLongGaps() throws {
        let plan = try MergePlan([part(0, 10), part(10000, 10020)])
        let timeline = WorkoutTimeline(plan: plan, mode: .realTime)
        XCTAssertEqual(timeline.parts.map(\.offset), [0, 0])
        XCTAssertEqual(timeline.removedGap, 0)
        XCTAssertEqual(timeline.elapsed, 10020)
    }
    func testHeartRateAndRouteUseSameTranslation() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let p = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        let interval = DateInterval(start: Date(timeIntervalSince1970: 1005), end: Date(timeIntervalSince1970: 1007))
        let mapped = try XCTUnwrap(p.shifted(interval, cumulative: false))
        XCTAssertEqual(mapped.start.timeIntervalSince1970, 15)
        XCTAssertEqual(mapped.duration, 2)
        XCTAssertEqual(Date(timeIntervalSince1970: 1005).addingTimeInterval(p.offset), mapped.start)
    }
    func testCumulativeCrossBoundaryIsRejectedRatherThanInventingValues() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let p = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        let interval = DateInterval(start: Date(timeIntervalSince1970: 999), end: Date(timeIntervalSince1970: 1001))
        XCTAssertThrowsError(try p.shifted(interval, cumulative: true))
        let clipped = try XCTUnwrap(p.shifted(interval, cumulative: false))
        XCTAssertEqual(clipped.start.timeIntervalSince1970, 10)
        XCTAssertEqual(clipped.duration, 1)
    }
    func testOutOfWorkoutAndCrossDayHandling() throws {
        let plan = try MergePlan([part(86000, 86100), part(172800, 172900)])
        let timeline = WorkoutTimeline(plan: plan, mode: .continuous)
        XCTAssertEqual(timeline.end.timeIntervalSince1970, 86200)
        let outside = DateInterval(start: Date(timeIntervalSince1970: 172700), duration: 1)
        XCTAssertNil(try timeline.parts[1].shifted(outside, cumulative: false))
    }

    func testIntervalsOnlyTouchingEitherBoundaryAreOutside() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let p = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        for (start, end) in [(999.0, 1000.0), (1020.0, 1021.0)] {
            let interval = DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
            XCTAssertNil(try p.shifted(interval, cumulative: true))
            XCTAssertNil(try p.shifted(interval, cumulative: false))
        }
    }

    func testContinuousModeBreakGapPushesLaterSegmentsAndCountsAsPause() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020), part(2000, 2010)])
        let plain = WorkoutTimeline(plan: plan, mode: .continuous)
        XCTAssertEqual(plain.parts.map { $0.start.timeIntervalSince1970 }, [0, 10, 30])
        XCTAssertEqual(plain.segmentGap, 0)
        let gapped = WorkoutTimeline(plan: plan, mode: .continuous, segmentGap: 60)
        XCTAssertEqual(gapped.parts.map { $0.start.timeIntervalSince1970 }, [0, 70, 150])
        XCTAssertEqual(gapped.end.timeIntervalSince1970, 160)
        XCTAssertEqual(gapped.segmentGap, 60)
        XCTAssertEqual(gapped.elapsed - plan.active, 120)
        XCTAssertEqual(gapped.removedGap, plain.removedGap)
        let realTime = WorkoutTimeline(plan: plan, mode: .realTime, segmentGap: 60)
        XCTAssertEqual(realTime.parts.map(\.offset), [0, 0, 0])
        XCTAssertEqual(realTime.segmentGap, 0)
    }

    func testContinuousEndAnchorPreservesLastPartAndPauseSpacing() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let anchored = WorkoutTimeline(plan: plan, mode: .endAnchored, segmentGap: 15)
        XCTAssertEqual(anchored.start.timeIntervalSince1970, 975)
        XCTAssertEqual(anchored.end, plan.parts.last?.end)
        XCTAssertEqual(anchored.parts.map(\.offset), [975, 0])
        XCTAssertEqual(anchored.elapsed, 45)
    }

    func testActualBoundaryCrossingStillRejectsEvenBelowOneMillisecond() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let p = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        for (start, end) in [(999.9999, 1001.0), (1019.0, 1020.0001)] {
            let interval = DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
            XCTAssertThrowsError(try p.shifted(interval, cumulative: true)) { error in
                guard case TimelineError.cumulativeCrossesBoundary = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }

    func testContainedIntervalsAndPointSamplesAtBoundariesRemainIncluded() throws {
        let plan = try MergePlan([part(0, 10), part(1000, 1020)])
        let p = WorkoutTimeline(plan: plan, mode: .continuous).parts[1]
        let full = DateInterval(start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 1020))
        XCTAssertEqual(try p.shifted(full, cumulative: true)?.duration, 20)
        for time in [1000.0, 1020.0] {
            let point = DateInterval(start: Date(timeIntervalSince1970: time), duration: 0)
            let mapped = try XCTUnwrap(p.shifted(point, cumulative: true))
            XCTAssertEqual(mapped.start.timeIntervalSince1970, time - 990)
            XCTAssertEqual(mapped.duration, 0)
        }
    }
}
