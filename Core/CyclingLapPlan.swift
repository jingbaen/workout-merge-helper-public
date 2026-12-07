import Foundation

public struct CyclingDistanceSlice {
    public let interval: DateInterval
    public let meters: Double

    public init(interval: DateInterval, meters: Double) {
        self.interval = interval
        self.meters = meters
    }
}

public enum CyclingLapPlan {
    public static let lapMeters = 3_000.0

    /// Normalize GPS distance to the workout total only when coverage is close.
    public static func normalized(_ slices: [CyclingDistanceSlice], total: Double) -> [CyclingDistanceSlice]? {
        let measured = slices.reduce(0) { $0 + $1.meters }
        guard total.isFinite, total > 0, measured.isFinite,
              (0.85...1.15).contains(measured / total) else { return nil }
        return slices.map { CyclingDistanceSlice(interval: $0.interval, meters: $0.meters * (total / measured)) }
    }

    /// Interpolate boundaries inside measured edges. The remainder stays in the workout.
    public static func laps(start: Date, slices: [CyclingDistanceSlice]) -> [DateInterval] {
        guard !slices.isEmpty,
              slices.allSatisfy({ $0.interval.duration > 0 && $0.meters.isFinite && $0.meters > 0 }),
              slices[0].interval.start >= start,
              zip(slices, slices.dropFirst()).allSatisfy({ $0.interval.end <= $1.interval.start }) else { return [] }
        var completed: [DateInterval] = []
        var lapStart = start
        var distance = 0.0
        for slice in slices {
            let endDistance = distance + slice.meters
            var boundary = Double(completed.count + 1) * lapMeters
            while endDistance >= boundary {
                let fraction = (boundary - distance) / slice.meters
                let finish = slice.interval.start.addingTimeInterval(slice.interval.duration * fraction)
                guard finish > lapStart else { return [] }
                completed.append(DateInterval(start: lapStart, end: finish))
                lapStart = finish
                boundary += lapMeters
            }
            distance = endDistance
        }
        return completed
    }
}
