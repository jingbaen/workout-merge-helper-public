import Foundation
import XCTest
@testable import WorkoutMergeCore

final class CyclingLapPlanTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 10_000)

    func testLapsInterpolateDistanceAcrossARecordingGap() {
        let first = slice(from: 0, to: 60, meters: 1_500)
        let second = slice(from: 90, to: 240, meters: 5_000)
        let laps = CyclingLapPlan.laps(start: start, slices: [first, second])
        XCTAssertEqual(laps.map(\.duration), [135, 90])
        XCTAssertEqual(laps.last?.end, start.addingTimeInterval(225))
    }

    func testFallbackForLowCoverageAndRejectOverlappingTracks() {
        XCTAssertNil(CyclingLapPlan.normalized([slice(from: 0, to: 10, meters: 10)], total: 3_000))
        let first = slice(from: 0, to: 100, meters: 2_500)
        let overlap = slice(from: 80, to: 160, meters: 2_500)
        XCTAssertTrue(CyclingLapPlan.laps(start: start, slices: [first, overlap]).isEmpty)
    }

    func testNormalizesRouteToExistingDistanceWithoutAddingRemainderLap() throws {
        let normalized = try XCTUnwrap(CyclingLapPlan.normalized([slice(from: 0, to: 200, meters: 3_250)], total: 3_400))
        XCTAssertEqual(normalized[0].meters, 3_400, accuracy: 0.0001)
        let laps = CyclingLapPlan.laps(start: start, slices: normalized)
        XCTAssertEqual(laps.count, 1)
        XCTAssertEqual(laps[0].duration, 200.0 * 3_000 / 3_400, accuracy: 0.0001)
    }

    private func slice(from: TimeInterval, to: TimeInterval, meters: Double) -> CyclingDistanceSlice {
        CyclingDistanceSlice(interval: DateInterval(start: start.addingTimeInterval(from), duration: to - from), meters: meters)
    }
}
