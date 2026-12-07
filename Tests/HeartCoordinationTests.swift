import XCTest
@testable import WorkoutMergeCore

final class HeartCoordinationTests: XCTestCase {
    func testLongFlatAndNoisySegmentsShareOneEnvelope() throws {
        let input: [HeartReading] = (0..<2400).map { index -> HeartReading in
            let bpm: Double
            if index < 800 { bpm = 110 }
            else if index < 1600 { bpm = index % 2 == 0 ? 80 : 190 }
            else { bpm = 155 }
            return HeartReading(time: Double(index) * 5, bpm: bpm, weight: 5)
        }
        let result = try HeartCoordination.values(input)
        XCTAssertEqual(result.count, input.count)
        XCTAssertLessThanOrEqual(result.max()! - result.min()!, 4.000001)
        for index in 2..<result.count { XCTAssertLessThanOrEqual(abs(result[index] - result[index - 2]), 1.000001) }
    }
    func testConstantDataNeedsNoNoiseAndCoincidentTimesDoNotConflict() throws {
        XCTAssertEqual(try HeartCoordination.values([HeartReading(time: 0, bpm: 120), HeartReading(time: 5, bpm: 120)]), [120, 120])
        let result = try HeartCoordination.values([HeartReading(time: 0, bpm: 100), HeartReading(time: 0, bpm: 170), HeartReading(time: 1, bpm: 120)])
        XCTAssertEqual(result[0], result[1], accuracy: 0.00001)
        XCTAssertThrowsError(try HeartCoordination.values([HeartReading(time: 0, bpm: .nan)]))
    }
    func testDurationWeightingAndUnsortedInput() throws {
        let input = [HeartReading(time: 10, bpm: 160, weight: 1), HeartReading(time: 0, bpm: 100, weight: 9)]
        let result = try HeartCoordination.values(input)
        XCTAssertEqual((result[0] + result[1] * 9) / 10, 106, accuracy: 1)
    }
}
