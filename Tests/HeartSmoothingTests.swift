import Foundation
import XCTest
@testable import WorkoutMergeCore

final class HeartSmoothingTests: XCTestCase {
    func testLocalSmoothingKeepsRampsAndLimitsAnIsolatedSpike() {
        let values: [Double] = [110, 115, 120, 141, 125, 130, 130]
        let input = values.enumerated().map { HeartReading(time: Double($0.offset) * 5, bpm: $0.element) }
        let interval = DateInterval(start: Date(timeIntervalSinceReferenceDate: 0), duration: 32)
        XCTAssertEqual(HeartSmoothing.localValues(input, active: [interval]), [110, 115, 120, 137, 125, 130, 130])
    }

    func testLocalSmoothingDoesNotBorrowAcrossPauseOrWideGap() {
        let input = [
            HeartReading(time: 0, bpm: 110), HeartReading(time: 5, bpm: 140),
            HeartReading(time: 10, bpm: 110), HeartReading(time: 16, bpm: 140),
            HeartReading(time: 60, bpm: 110)
        ]
        let intervals = [
            DateInterval(start: Date(timeIntervalSinceReferenceDate: 0), duration: 7),
            DateInterval(start: Date(timeIntervalSinceReferenceDate: 9), duration: 61)
        ]
        XCTAssertEqual(HeartSmoothing.localValues(input, active: intervals), input.map(\.bpm))
    }
    func testMovingAverageReducesNeighbourJumpsAndKeepsEndpoints() {
        let values = [100.0, 100.0, 150.0, 100.0, 100.0, 100.0]
        let smoothed = HeartSmoothing.movingAverage(values, window: 3)
        XCTAssertEqual(smoothed.count, values.count)
        XCTAssertEqual(smoothed.first, 100)
        XCTAssertEqual(smoothed.last, 100)
        XCTAssertLessThan(HeartSmoothing.maximumStep(smoothed), HeartSmoothing.maximumStep(values))
    }

    func testShortSeriesIsReturnedUnchanged() {
        let values = [90.0, 150.0]
        XCTAssertEqual(HeartSmoothing.movingAverage(values), values)
        XCTAssertEqual(HeartSmoothing.movingAverage([]), [])
    }

    func testConstantSeriesStaysConstant() {
        let values = Array(repeating: 120.0, count: 9)
        XCTAssertEqual(HeartSmoothing.movingAverage(values, window: 5), values)
    }

    func testShrinkKeepsMeanAndFlattensSpread() {
        let values = [100.0, 120.0, 140.0, 150.0, 130.0, 110.0]
        let shrunk = HeartSmoothing.shrink(values, factor: 0.2)
        let before = values.reduce(0, +) / Double(values.count)
        let after = shrunk.reduce(0, +) / Double(shrunk.count)
        XCTAssertEqual(after, before, accuracy: 0.001)
        XCTAssertLessThan(shrunk.max()! - shrunk.min()!, values.max()! - values.min()!)
        XCTAssertEqual(HeartSmoothing.shrink(values, factor: 1), values)
    }

    func testAverageStaysCloseAfterSmoothing() {
        let values = [100.0, 120.0, 140.0, 150.0, 130.0, 110.0, 100.0, 100.0]
        let smoothed = HeartSmoothing.movingAverage(values, window: 5)
        let before = values.reduce(0, +) / Double(values.count)
        let after = smoothed.reduce(0, +) / Double(smoothed.count)
        // Endpoints keep their own reading, so the mean may drift by a couple of
        // beats; the point of the test is that smoothing does not shift the level.
        XCTAssertEqual(after, before, accuracy: 2.0)
    }
}
