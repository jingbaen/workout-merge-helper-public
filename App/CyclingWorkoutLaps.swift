import CoreLocation
import Foundation
import HealthKit

enum CyclingWorkoutLaps {
    static let policy = "route-laps-3km-v1"

    static func make(parts: [WorkoutDetails], timeline: WorkoutTimeline) -> [HKWorkoutEvent] {
        guard parts.allSatisfy({ !($0.workout.workoutEvents ?? []).contains(where: { $0.type == .lap }) }) else {
            return []
        }
        var slices: [CyclingDistanceSlice] = []
        for (part, target) in zip(parts, timeline.parts) {
            guard let distance = part.distance,
                  let active = try? part.workout.mergeActiveIntervals(),
                  let normalized = CyclingLapPlan.normalized(measured(part.routes, active: active, offset: target.offset), total: distance) else {
                return []
            }
            slices.append(contentsOf: normalized)
        }
        return CyclingLapPlan.laps(start: timeline.start, slices: slices).map {
            HKWorkoutEvent(type: .lap, dateInterval: $0, metadata: ["WorkoutMergeLapPolicy": policy])
        }
    }

    private static func measured(_ routes: [[CLLocation]], active: [DateInterval], offset: TimeInterval) -> [CyclingDistanceSlice] {
        var slices: [CyclingDistanceSlice] = []
        for route in routes where route.count > 1 {
            var activeIndex = 0
            for (previous, current) in zip(route, route.dropFirst()) {
                let duration = current.timestamp.timeIntervalSince(previous.timestamp)
                guard duration > 0, duration <= 30,
                      previous.horizontalAccuracy >= 0, current.horizontalAccuracy >= 0 else { continue }
                let distance = previous.distance(from: current)
                guard distance > 0, distance < 1_000 else { continue }
                while activeIndex < active.count && active[activeIndex].end <= previous.timestamp {
                    activeIndex += 1
                }
                var index = activeIndex
                let edge = DateInterval(start: previous.timestamp, end: current.timestamp)
                while index < active.count && active[index].start < current.timestamp {
                    if let covered = active[index].intersection(with: edge), covered.duration > 0 {
                        let shifted = DateInterval(start: covered.start.addingTimeInterval(offset), duration: covered.duration)
                        slices.append(CyclingDistanceSlice(interval: shifted, meters: distance * covered.duration / duration))
                    }
                    index += 1
                }
            }
        }
        return slices.sorted { $0.interval.start < $1.interval.start }
    }
}
