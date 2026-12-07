import Foundation

public enum MergeTimeMode: String, CaseIterable, Identifiable {
    case continuous, realTime, endAnchored
    public var id: String { rawValue }
    public var isContinuous: Bool { self != .realTime }
    public var title: String {
        switch self {
        case .continuous: return "连续拼接（保留首段开始）"
        case .realTime: return "保留真实时间（间隔算暂停）"
        case .endAnchored: return "连续拼接（保留末段结束）"
        }
    }
}

public enum TimelineError: Error { case cumulativeCrossesBoundary, invalidInterval }

public struct TimelinePart {
    public let original: WorkoutPart
    public let start: Date
    public let end: Date
    public var offset: TimeInterval { start.timeIntervalSince(original.start) }

    public func shiftedRouteTimestamps(_ dates: [Date]) throws -> [Date] {
        guard dates.allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }),
              zip(dates, dates.dropFirst()).allSatisfy({ $0.0 <= $0.1 }) else {
            throw TimelineError.invalidInterval
        }
        // Routes may include a location just before/after the workout boundary.
        // Keep those original points, as real-time mode and older versions do.
        return dates.map { $0.addingTimeInterval(offset) }
    }

    public func shifted(_ interval: DateInterval, cumulative: Bool) throws -> DateInterval? {
        guard interval.start.timeIntervalSinceReferenceDate.isFinite,
              interval.end.timeIntervalSinceReferenceDate.isFinite else { throw TimelineError.invalidInterval }
        // A nonzero interval that only touches the workout has no in-workout data.
        if interval.duration > 0 && (interval.end <= original.start || interval.start >= original.end) { return nil }
        guard interval.end >= original.start && interval.start <= original.end else { return nil }
        if cumulative && (interval.start < original.start || interval.end > original.end) {
            throw TimelineError.cumulativeCrossesBoundary
        }
        let lower = max(interval.start, original.start)
        let upper = min(interval.end, original.end)
        return DateInterval(start: lower.addingTimeInterval(offset), end: upper.addingTimeInterval(offset))
    }
}

public struct WorkoutTimeline {
    public let parts: [TimelinePart]
    public let removedGap: TimeInterval
    /// Continuous mode only: pause inserted between two segments so the native
    /// Fitness route renderer sees a real time gap and stops drawing a straight
    /// line across separated tracks. It counts as pause, not active time.
    public let segmentGap: TimeInterval
    public let boundaryGaps: [TimeInterval]
    public var start: Date { parts[0].start }
    public var end: Date { parts.last!.end }
    public var elapsed: TimeInterval { end.timeIntervalSince(start) }

    public init(plan: MergePlan, mode: MergeTimeMode, segmentGap: TimeInterval = 0, boundaryGaps: [TimeInterval]? = nil) {
        var result: [TimelinePart] = []
        let gap = max(0, segmentGap)
        let gaps = (0..<max(0, plan.parts.count - 1)).map { index in
            mode.isContinuous ? max(0, boundaryGaps.flatMap { index < $0.count ? $0[index] : nil } ?? gap) : 0
        }
        for (index, original) in plan.parts.enumerated() {
            let start: Date
            if mode.isContinuous {
                start = result.last.map { $0.end.addingTimeInterval(gaps[index - 1]) } ?? original.start
            } else {
                start = original.start
            }
            result.append(TimelinePart(original: original, start: start, end: start.addingTimeInterval(original.end.timeIntervalSince(original.start))))
        }
        if mode == .endAnchored, let last = result.last {
            let shift = last.original.end.timeIntervalSince(last.end)
            result = result.map { part in
                TimelinePart(original: part.original, start: part.start.addingTimeInterval(shift),
                             end: part.end.addingTimeInterval(shift))
            }
            result[result.count - 1] = TimelinePart(original: last.original, start: last.original.start, end: last.original.end)
        }
        parts = result
        removedGap = mode.isContinuous ? plan.gaps.reduce(0) { $0 + $1.duration } : 0
        self.segmentGap = mode.isContinuous ? gap : 0
        self.boundaryGaps = gaps
    }
}
