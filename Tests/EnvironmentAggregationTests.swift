import XCTest
@testable import WorkoutMergeCore

final class EnvironmentAggregationTests: XCTestCase {
    func testTemperatureZeroIsValidAndMissingDoesNotBecomeZero() {
        XCTAssertEqual(EnvironmentAggregation.mean([0, 10])!, 5)
        XCTAssertEqual(EnvironmentAggregation.mean([.nan, 10])!, 10)
        XCTAssertNil(EnvironmentAggregation.mean([]))
    }
    func testHumidityReadsNativePointsAndLegacyFractions() {
        XCTAssertEqual(EnvironmentAggregation.humidityFraction(34), 0.34)
        XCTAssertEqual(EnvironmentAggregation.humidityFraction(0.83), 0.83)
        XCTAssertEqual(EnvironmentAggregation.humidityFraction(0.5, usesPercentagePoints: true), 0.005)
        XCTAssertEqual(EnvironmentAggregation.humidityFraction(100), 1)
        XCTAssertEqual(EnvironmentAggregation.humidityFraction(0), 0)
        XCTAssertNil(EnvironmentAggregation.humidityFraction(101))
        XCTAssertNil(EnvironmentAggregation.humidityFraction(-1))
        XCTAssertNil(EnvironmentAggregation.humidityFraction(.nan))
    }

    func testHumidityWritesPointsAndPreservesLowValuesOnReadBack() {
        for fraction in [0.0, 0.005, 0.34, 0.83, 1.0] {
            let points = EnvironmentAggregation.humidityPercentagePoints(fraction)!
            XCTAssertEqual(points, fraction * 100)
            XCTAssertEqual(EnvironmentAggregation.humidityFraction(points, usesPercentagePoints: true)!, fraction, accuracy: 1e-12)
        }
        XCTAssertNil(EnvironmentAggregation.humidityPercentagePoints(1.01))
    }

    func testDifferentOrUnknownAQIStandardsDoNotGetAveraged() {
        func entry(_ value: Double, _ scale: String?, _ duration: Double, _ date: Double) -> EnvironmentIndex {
            EnvironmentIndex(value: value, scale: scale, duration: duration, date: Date(timeIntervalSince1970: date))
        }
        XCTAssertEqual(EnvironmentAggregation.airQuality([entry(20, "CN", 10, 0), entry(80, "CN", 20, 0)])!.value, 50)
        XCTAssertEqual(EnvironmentAggregation.airQuality([entry(20, "CN", 10, 0), entry(80, "US", 20, 0)])!.value, 80)
        XCTAssertEqual(EnvironmentAggregation.airQuality([entry(20, nil, 10, 0), entry(80, nil, 10, 1)])!.value, 80)
        XCTAssertEqual(EnvironmentAggregation.airQuality([entry(0, "CN", 10, 0)])!.value, 0)
    }
}
