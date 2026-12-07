import Foundation

/// Smoothing rules for copied heart-rate samples.
public enum HeartSmoothing {
    public static let localVersion = "local-spike-limit-v1"
    public static let defaultWindow = 5
    /// How much of the deviation from the mean survives smoothing. Small values
    /// flatten the stored curve so every chart column looks similar.
    public static let shrinkFactor = 0.2

    /// Adjust one-sample spikes by at most four beats using immediate neighbours
    /// within the same active interval. Keep endpoints, ramps and plateaus.
    public static func localValues(_ readings: [HeartReading], active: [DateInterval]) -> [Double] {
        guard readings.count >= 3 else { return readings.map(\.bpm) }
        var values = readings.map(\.bpm)
        var intervalIndex = 0
        for index in 1..<(readings.count - 1) {
            let previous = readings[index - 1]
            let current = readings[index]
            let next = readings[index + 1]
            guard current.time > previous.time, next.time > current.time,
                  current.time - previous.time <= 12, next.time - current.time <= 12,
                  [previous.bpm, current.bpm, next.bpm].allSatisfy({ $0.isFinite && $0 > 0 }),
                  abs(next.bpm - previous.bpm) <= 6 else { continue }
            let first = Date(timeIntervalSinceReferenceDate: previous.time)
            let last = Date(timeIntervalSinceReferenceDate: next.time)
            while intervalIndex < active.count && active[intervalIndex].end <= first { intervalIndex += 1 }
            guard intervalIndex < active.count, active[intervalIndex].start <= first,
                  last < active[intervalIndex].end else { continue }
            let median = [previous.bpm, current.bpm, next.bpm].sorted()[1]
            values[index] = current.bpm + min(4, max(-4, median - current.bpm))
        }
        return values
    }

    /// Centred moving average. Both ends keep their own reading when the window
    /// would run past the series, so no value is invented outside the data.
    public static func movingAverage(_ values: [Double], window: Int = 5) -> [Double] {
        guard window > 1, values.count > 2 else { return values }
        let radius = window / 2
        return values.enumerated().map { index, _ in
            let lower = max(0, index - radius)
            let upper = min(values.count - 1, index + radius)
            let slice = values[lower...upper]
            return slice.reduce(0, +) / Double(slice.count)
        }
    }

    /// Pulls every reading toward the series mean while keeping the mean itself.
    /// A small factor flattens the curve (readable chart) at the cost of hiding
    /// real intensity changes; 1 keeps the values untouched.
    public static func shrink(_ values: [Double], factor: Double) -> [Double] {
        guard !values.isEmpty, factor >= 0, factor < 1 else { return values }
        let mean = values.reduce(0, +) / Double(values.count)
        return values.map { mean + ($0 - mean) * factor }
    }

    /// Largest absolute change between two neighbouring readings.
    public static func maximumStep(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        var result = 0.0
        for index in 1..<values.count {
            result = max(result, abs(values[index] - values[index - 1]))
        }
        return result
    }
}
