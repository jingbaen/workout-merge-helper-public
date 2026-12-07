import Foundation
import HealthKit

extension HKWorkout {
    func mergeActiveIntervals() throws -> [DateInterval] {
        let pauses = (workoutEvents ?? []).compactMap { event -> PauseBoundary? in
            switch event.type {
            case .pause: return PauseBoundary(date: event.dateInterval.start, paused: true)
            case .resume: return PauseBoundary(date: event.dateInterval.start, paused: false)
            default: return nil
            }
        }
        return try ActiveTotals.intervals(start: startDate, end: endDate, events: pauses)
    }
}

struct WorkoutStatistics {
    let legacyDistance: Double?
    let legacyEnergy: Double?
    let statisticalDistance: Double?
    let statisticalEnergy: Double?

    var distance: Double? { legacyDistance ?? statisticalDistance }
    var energy: Double? { legacyEnergy ?? statisticalEnergy }

    static func distanceType(_ workout: HKWorkout) -> HKQuantityType {
        HKQuantityType(workout.workoutActivityType == .cycling ? .distanceCycling : .distanceWalkingRunning)
    }

    init(_ workout: HKWorkout) {
        legacyDistance = workout.totalDistance?.doubleValue(for: .meter())
        legacyEnergy = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie())
        statisticalDistance = workout.statistics(for: Self.distanceType(workout))?.sumQuantity()?.doubleValue(for: .meter())
        statisticalEnergy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
    }

    var valuesText: String {
        "距离字段 / 距离统计 \(Self.number(legacyDistance)) / \(Self.number(statisticalDistance)) 米\n" +
        "活动热量字段 / 活动热量统计 \(Self.number(legacyEnergy)) / \(Self.number(statisticalEnergy)) 千卡"
    }

    static func report(merged: WorkoutDetails, originals: [WorkoutDetails], group: String) -> String {
        let workout = merged.workout
        let energyType = HKQuantityType(.activeEnergyBurned)
        let distanceType = Self.distanceType(workout)
        let activities = try? workout.mergeActiveIntervals()
        let owned = merged.samples.filter {
            $0.sourceRevision.source.bundleIdentifier == workout.sourceRevision.source.bundleIdentifier &&
            $0.metadata?[RetimedSampleKeys.group] as? String == group
        }
        var lines = ["合并统计", WorkoutStatistics(workout).valuesText]
        for (index, original) in originals.enumerated() {
            let source = original.workout
            let paused = source.endDate.timeIntervalSince(source.startDate) - source.duration
            lines.append("原段 \(index + 1) 暂停 \(number(paused)) 秒，距离 \(number(original.distance)) 米（\(original.resolvedDistance?.source ?? "缺失")），活动热量 \(number(original.energy)) 千卡（\(original.resolvedEnergy?.source ?? "缺失")）。")
            lines.append("  \(segments(source))。\(environment(original.context))")
            let distanceSamples = original.samples.filter { $0.quantityType == distanceType }
            let distanceSeriesCount = distanceSamples.filter { $0.count > 1 }.count
            lines.append("  距离原始关联样本 \(distanceSamples.count) 条，其中压缩序列 \(distanceSeriesCount) 条。")
            let copies = owned.filter { $0.metadata?[RetimedSampleKeys.originalWorkoutID] as? String == source.uuid.uuidString }
            for (name, type, unit) in [("距离", distanceType, HKUnit.meter()), ("活动热量", energyType, HKUnit.kilocalorie())] {
                let selected = copies.filter { $0.quantityType == type }
                guard !selected.isEmpty else { continue }
                let sum = selected.reduce(0.0) { $0 + $1.quantity.doubleValue(for: unit) }
                let predicted = activities.map { intervals in
                    selected.reduce(0.0) { running, sample in
                        let dates = DateInterval(start: sample.startDate, end: sample.endDate)
                        return running + ActiveTotals.contribution(sample.quantity.doubleValue(for: unit), sample: dates, during: intervals)
                    }
                }
                let profile = selected.filter { $0.metadata?[RetimedSampleKeys.distanceAggregation] as? String == "source-distance-profile-v1" }.count
                lines.append("  \(name) \(selected.count) 条副本合计 \(number(sum))，按活动重叠比例推算 \(number(predicted))。")
                if name == "距离" { lines.append("  保留原始距离时间分布的副本 \(profile) 条。") }
            }
        }
        let writer = workout.metadata?["WorkoutMergeWriter"] as? String
        let layout = writer?.hasPrefix("builder-single-ride-") == true ? "单一骑行活动" : "活动结构"
        lines.append("合并明细（\(layout)） \(segments(workout))。\(environment(merged.context))")
        let lapPolicy = workout.metadata?["WorkoutMergeLapPolicy"] as? String ?? "无"
        lines.append("已保存 UUID \(workout.uuid.uuidString)。来源修订 \(workout.sourceRevision.version ?? "未知")，构筑 \(writer ?? "未知")，圈段策略 \(lapPolicy)。")
        return lines.joined(separator: "\n")
    }

    static func number(_ value: Double?) -> String {
        value.map { String(format: "%.6f", $0) } ?? "缺失"
    }

    private static func segments(_ workout: HKWorkout) -> String {
        let events = workout.workoutEvents ?? []
        let laps = events.filter { $0.type == .lap }.count
        let segments = events.filter { $0.type == .segment }.count
        return "活动 \(workout.workoutActivities.count)，圈段事件 \(laps)，分段事件 \(segments)"
    }

    private static func environment(_ context: WorkoutContext) -> String {
        "\(context.weatherText ?? "天气状况缺失")，温度 \(number(context.temperatureCelsius)) °C，湿度 \(number(context.humidityFraction.map { $0 * 100 })) %，空气质量 \(number(context.airQuality))"
    }
}
