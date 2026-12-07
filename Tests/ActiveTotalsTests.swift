import Foundation
import XCTest
@testable import WorkoutMergeCore

final class ActiveTotalsTests: XCTestCase {
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
    private func span(_ start: Double, _ end: Double) -> DateInterval {
        DateInterval(start: date(start), end: date(end))
    }

    func testSummariesAcrossAPauseWouldLoseSevenPercent() throws {
        let intervals = try ActiveTotals.intervals(start: date(0), end: date(1000), events: [
            PauseBoundary(date: date(100), paused: true),
            PauseBoundary(date: date(170), paused: false)
        ])
        XCTAssertEqual(intervals, [span(0, 100), span(170, 1000)])
        for total in [1500.0, 62000.0] {
            let whole = ActiveTotals.contribution(total, sample: span(0, 1000), during: intervals)
            XCTAssertEqual(whole, total * 0.93, accuracy: 1e-8)
            let allocated = try ActiveTotals.distribute(total, intervals: intervals)
            XCTAssertEqual(allocated.reduce(0, +), total, accuracy: 1e-8)
            let credited = zip(intervals, allocated).reduce(0.0) { sum, pair in
                sum + ActiveTotals.contribution(pair.1, sample: pair.0, during: intervals)
            }
            XCTAssertEqual(credited, total, accuracy: 1e-8)
        }
    }

    func testRepeatedPauseAndResumeAndUnfinishedPause() throws {
        let actual = try ActiveTotals.intervals(start: date(0), end: date(60), events: [
            PauseBoundary(date: date(40), paused: true),
            PauseBoundary(date: date(0), paused: false),
            PauseBoundary(date: date(10), paused: true),
            PauseBoundary(date: date(11), paused: true),
            PauseBoundary(date: date(20), paused: false),
            PauseBoundary(date: date(25), paused: false)
        ])
        XCTAssertEqual(actual, [span(0, 10), span(20, 40)])
        XCTAssertEqual(try ActiveTotals.distribute(30, intervals: actual), [10, 20])
        XCTAssertEqual(try ActiveTotals.distribute(0, intervals: actual), [0, 0])
        XCTAssertThrowsError(try ActiveTotals.distribute(1, intervals: []))
    }
}
