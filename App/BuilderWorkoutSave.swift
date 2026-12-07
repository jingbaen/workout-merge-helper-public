import Foundation
import HealthKit

struct BuilderWorkoutSave {
    let store: HKHealthStore
    func save(details: WorkoutDetails, metadata: [String: Any], intervals: [DateInterval]) async throws -> HKWorkout {
        let original = details.workout
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = original.workoutActivityType
        configuration.locationType = original.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true ? .indoor : .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: details.context.primaryDevice)
        try await builder.beginCollection(at: original.startDate)
        try await builder.addMetadata(metadata)
        for (index, interval) in intervals.enumerated() {
            let activity = HKWorkoutActivity(workoutConfiguration: configuration, start: interval.start, end: interval.end,
                metadata: ["WorkoutMergeSegmentIndex": index + 1])
            try await builder.addWorkoutActivity(activity)
        }
        if let events = original.workoutEvents, !events.isEmpty { try await builder.addWorkoutEvents(events) }
        for offset in stride(from: 0, to: details.samples.count, by: 1000) {
            try await builder.addSamples(Array(details.samples[offset..<min(offset + 1000, details.samples.count)]))
        }
        try await builder.endCollection(at: original.endDate)
        guard let result = try await builder.finishWorkout() else {
            throw ProbeFailure.message("构建器未返回锻炼对象，可能设备锁定；保留恢复标记，不要重复保存。")
        }
        return result
    }
}
