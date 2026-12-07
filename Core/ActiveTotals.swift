import Foundation

public struct PauseBoundary {
    public let date: Date
    public let paused: Bool

    public init(date: Date, paused: Bool) {
        self.date = date
        self.paused = paused
    }
}

public enum ActiveTotals {
    public enum Failure: Error { case invalidInterval, noActiveTime, invalidTotal }

    public static func intervals(start: Date, end: Date, events: [PauseBoundary]) throws -> [DateInterval] {
        guard start.timeIntervalSinceReferenceDate.isFinite, end.timeIntervalSinceReferenceDate.isFinite,
              start < end, events.allSatisfy({ $0.date >= start && $0.date <= end }) else {
            throw Failure.invalidInterval
        }
        let ordered = events.enumerated().sorted {
            $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date < $1.element.date
        }
        var activeStart: Date? = start
        var result: [DateInterval] = []
        for (_, event) in ordered {
            if event.paused {
                if let lower = activeStart, lower < event.date {
                    result.append(DateInterval(start: lower, end: event.date))
                }
                activeStart = nil
            } else if activeStart == nil {
                activeStart = event.date
            }
        }
        if let lower = activeStart, lower < end { result.append(DateInterval(start: lower, end: end)) }
        return result
    }

    /// Allocate a derived total, preserving its sum without spanning a pause.
    public static func distribute(_ total: Double, intervals: [DateInterval]) throws -> [Double] {
        guard total.isFinite && total >= 0 else { throw Failure.invalidTotal }
        guard !intervals.isEmpty,
              intervals.allSatisfy({ $0.duration > 0 && $0.duration.isFinite }),
              zip(intervals, intervals.dropFirst()).allSatisfy({ $0.0.end <= $0.1.start }) else {
            throw Failure.noActiveTime
        }
        let duration = intervals.reduce(0) { $0 + $1.duration }
        var remaining = total
        return intervals.enumerated().map { index, interval in
            let value = index == intervals.count - 1 ? remaining : min(remaining, total * (interval.duration / duration))
            remaining -= value
            return value
        }
    }

    public static func contribution(_ value: Double, sample: DateInterval, during active: [DateInterval]) -> Double {
        guard sample.duration > 0 else { return active.contains { $0.contains(sample.start) } ? value : 0 }
        let overlap = active.reduce(0.0) { $0 + ($1.intersection(with: sample)?.duration ?? 0) }
        return value * min(1, overlap / sample.duration)
    }
}
