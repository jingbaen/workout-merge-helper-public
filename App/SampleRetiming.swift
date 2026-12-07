import Foundation
import HealthKit

enum RetimedSampleKeys {
    static let group = "WorkoutMergeOwnedSampleGroup"
    static let originalID = "WorkoutMergeOriginalSampleID"
    static let offset = "WorkoutMergeTimeOffset"
    static let energyAggregation = "WorkoutMergeEnergyAggregation"
    static let distanceAggregation = "WorkoutMergeDistanceAggregation"
    static let originalWorkoutID = "WorkoutMergeOriginalWorkoutID"
    static let smoothing = "WorkoutMergeHeartSmoothing"
}

struct SampleRetiming {
    let store: HKHealthStore
    private struct Entry { let quantity: HKQuantity; let interval: DateInterval }

    func prepare(parts: [WorkoutDetails], timeline: WorkoutTimeline, group: String, heartSmoothing: Bool = false,
                 processingVersion: String? = nil) async throws -> [HKQuantitySample] {
        var cache: [UUID: [Entry]] = [:]
        var keys = Set<String>()
        var result: [HKQuantitySample] = []
        let energyType = HKQuantityType(.activeEnergyBurned)
        let cyclingDistanceType = HKQuantityType(.distanceCycling)
        let energySummaries: [SegmentEnergySummary]
        do { energySummaries = try SegmentEnergySummary.make(timeline.parts) }
        catch SegmentEnergyError.missingTotal(let index) {
            throw ProbeFailure.message("第 \(index) 段未读到活动热量总值，无法准确按段汇总；未保存，不以零或部分明细代替。")
        } catch SegmentEnergyError.invalidTotal(let index) {
            throw ProbeFailure.message("第 \(index) 段活动热量总值无效，未保存。")
        }
        let distanceSummaries: [SegmentCyclingDistanceSummary]
        do { distanceSummaries = try SegmentCyclingDistanceSummary.make(timeline.parts) }
        catch SegmentCyclingDistanceError.missingTotal(let index) {
            throw ProbeFailure.message("第 \(index) 段未读到骑行距离总值，无法准确按段汇总；未保存，不以零或部分明细代替。")
        } catch SegmentCyclingDistanceError.invalidTotal(let index) {
            throw ProbeFailure.message("第 \(index) 段骑行距离总值无效，未保存。")
        }
        for (partIndex, part) in parts.enumerated() {
            guard let target = timeline.parts.first(where: { $0.original.id == part.workout.uuid }) else {
                throw ProbeFailure.message("找不到对应的时间映射，未保存。")
            }
            guard let energy = energySummaries.first(where: { $0.originalID == part.workout.uuid }) else {
                throw ProbeFailure.message("找不到对应段的热量汇总，未保存。")
            }
            let active: [DateInterval]?
            if MergePreview.usesActiveTotals(processingVersion) {
                let originalActive = try part.workout.mergeActiveIntervals()
                let seconds = originalActive.reduce(0.0) { $0 + $1.duration }
                guard !originalActive.isEmpty, abs(seconds - part.workout.duration) < 1 else {
                    throw ProbeFailure.message("第 \(partIndex + 1) 段的暂停事件无法还原活动时长，不能安全准备汇总样本。")
                }
                active = originalActive.map { DateInterval(start: $0.start.addingTimeInterval(target.offset), duration: $0.duration) }
            } else {
                active = nil
            }
            result += try totalCopies(type: energyType, unit: .kilocalorie(), total: energy.kilocalories,
                fullInterval: energy.interval, active: active, group: group, target: target, key: RetimedSampleKeys.energyAggregation)
            if target.original.sport == "cycling" {
                guard let distance = distanceSummaries.first(where: { $0.originalID == part.workout.uuid }) else {
                    throw ProbeFailure.message("找不到对应段的骑行距离汇总，未保存。")
                }
                let measured: [HKQuantitySample]?
                if processingVersion == MergePreview.currentProcessingVersion, let active, !part.routes.isEmpty {
                    measured = try await measuredDistanceCopies(part: part, target: target, active: active,
                                                                 total: distance.meters, group: group)
                } else {
                    measured = nil
                }
                if let measured {
                    result += measured
                } else {
                    result += try totalCopies(type: cyclingDistanceType, unit: .meter(), total: distance.meters,
                        fullInterval: distance.interval, active: active, group: group, target: target, key: RetimedSampleKeys.distanceAggregation)
                }
            }
            // Use workout totals to derive energy and cycling distance. Other
            // cumulative sample types keep their original boundary validation.
            let firstMeasurement = result.count
            for sample in part.samples where sample.quantityType != energyType &&
                !(target.original.sport == "cycling" && sample.quantityType == cyclingDistanceType) {
                let entries: [Entry]
                if let cached = cache[sample.uuid] { entries = cached }
                else {
                    entries = sample.count > 1 ? try await series(sample) : [Entry(quantity: sample.quantity, interval: DateInterval(start: sample.startDate, end: sample.endDate))]
                    guard !entries.isEmpty else { throw ProbeFailure.message("某个测量序列没有读到明细，不能可靠重新计时；未保存。") }
                    cache[sample.uuid] = entries
                }
                for (index, entry) in entries.enumerated() {
                    let mapped: DateInterval?
                    do {
                        mapped = try target.shifted(entry.interval, cumulative: sample.quantityType.aggregationStyle == .cumulative)
                    } catch TimelineError.cumulativeCrossesBoundary {
                        let before = max(0, part.workout.startDate.timeIntervalSince(entry.interval.start))
                        let after = max(0, entry.interval.end.timeIntervalSince(part.workout.endDate))
                        let overlap = max(0, min(entry.interval.end, part.workout.endDate).timeIntervalSince(max(entry.interval.start, part.workout.startDate)))
                        throw ProbeFailure.message("第 \(partIndex + 1) 段的\(cumulativeName(sample.quantityType))明细跨越原锻炼边界：开始前 \(seconds(before)) 秒，结束后 \(seconds(after)) 秒，与原段重叠 \(seconds(overlap)) 秒。不能精确拆分这条累计值，连续预览已停止；未保存，也未跳过或按比例分摊该明细。保留真实时间模式可避免重新计时，但会保留段间空隙。")
                    }
                    guard let interval = mapped else { continue }
                    let key = "\(sample.uuid)|\(index)|\(interval.start.timeIntervalSinceReferenceDate.bitPattern)|\(interval.end.timeIntervalSinceReferenceDate.bitPattern)"
                    guard keys.insert(key).inserted else { continue }
                    var metadata: [String: Any] = [RetimedSampleKeys.group: group, RetimedSampleKeys.originalID: sample.uuid.uuidString,
                                                   RetimedSampleKeys.offset: target.offset]
                    if sample.quantityType == HKQuantityType(.heartRate) {
                        for key in [HKMetadataKeyHeartRateMotionContext, HKMetadataKeyHeartRateSensorLocation] {
                            if let value = sample.metadata?[key] { metadata[key] = value }
                        }
                    }
                    result.append(HKQuantitySample(type: sample.quantityType, quantity: entry.quantity,
                                                   start: interval.start, end: interval.end, device: sample.device, metadata: metadata))
                }
            }
            if heartSmoothing, let active {
                let indices = firstMeasurement..<result.count
                smoothLocalHeartRate(&result, indices: indices, active: active)
            }
        }
        guard heartSmoothing, !MergePreview.usesActiveTotals(processingVersion) else { return result }
        return processingVersion == HeartCoordination.version ? try coordinateHeartRate(result) : smoothHeartRate(result)
    }

    private func measuredDistanceCopies(part: WorkoutDetails, target: TimelinePart, active: [DateInterval],
                                        total: Double, group: String) async throws -> [HKQuantitySample]? {
        let type = HKQuantityType(.distanceCycling)
        var slices: [CyclingDistanceSlice] = []
        var seen = Set<UUID>()
        for source in part.samples where source.quantityType == type && seen.insert(source.uuid).inserted {
            let entries: [Entry]
            if source.count > 1 {
                // The workout total is still usable when an optional distance profile cannot be read.
                guard let detail = try? await series(source) else { return nil }
                entries = detail
            } else {
                entries = [Entry(quantity: source.quantity, interval: DateInterval(start: source.startDate, end: source.endDate))]
            }
            for entry in entries where entry.interval.duration > 0 {
                let meters = entry.quantity.doubleValue(for: .meter())
                guard meters.isFinite, meters > 0 else { continue }
                let shifted = DateInterval(start: entry.interval.start.addingTimeInterval(target.offset),
                                           duration: entry.interval.duration)
                for interval in active {
                    if let covered = interval.intersection(with: shifted), covered.duration > 0 {
                        slices.append(CyclingDistanceSlice(interval: covered, meters: meters * covered.duration / shifted.duration))
                    }
                }
            }
        }
        slices.sort { $0.interval.start < $1.interval.start }
        guard slices.count > 1,
              zip(slices, slices.dropFirst()).allSatisfy({ $0.0.interval.end <= $0.1.interval.start }),
              let normalized = CyclingLapPlan.normalized(slices, total: total) else { return nil }
        let metadata: [String: Any] = [
            RetimedSampleKeys.group: group, RetimedSampleKeys.offset: target.offset,
            RetimedSampleKeys.originalWorkoutID: target.original.id.uuidString,
            RetimedSampleKeys.distanceAggregation: "source-distance-profile-v1"
        ]
        return normalized.map { item in
            HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: item.meters),
                             start: item.interval.start, end: item.interval.end, metadata: metadata)
        }
    }

    private func totalCopies(type: HKQuantityType, unit: HKUnit, total: Double,
                             fullInterval: DateInterval, active: [DateInterval]?, group: String, target: TimelinePart,
                             key: String) throws -> [HKQuantitySample] {
        let intervals = active ?? [fullInterval]
        let values = try active.map { try ActiveTotals.distribute(total, intervals: $0) } ?? [total]
        let metadata: [String: Any] = [
            RetimedSampleKeys.group: group, RetimedSampleKeys.offset: target.offset,
            RetimedSampleKeys.originalWorkoutID: target.original.id.uuidString,
            key: active == nil ? "segment-total-v1" : "active-interval-total-v2"
        ]
        return zip(intervals, values).map { interval, value in
            HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value),
                             start: interval.start, end: interval.end, metadata: metadata)
        }
    }

    private func smoothLocalHeartRate(_ samples: inout [HKQuantitySample], indices: Range<Int>, active: [DateInterval]) {
        let type = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let ordered = indices.filter { samples[$0].quantityType == type }.sorted { samples[$0].startDate < samples[$1].startDate }
        let readings = ordered.map { index in
            let sample = samples[index]
            return HeartReading(time: sample.startDate.timeIntervalSinceReferenceDate, bpm: sample.quantity.doubleValue(for: unit))
        }
        let smoothed = HeartSmoothing.localValues(readings, active: active)
        for (position, index) in ordered.enumerated() where smoothed[position] != readings[position].bpm {
            let sample = samples[index]
            var metadata = sample.metadata ?? [:]
            metadata[RetimedSampleKeys.smoothing] = HeartSmoothing.localVersion
            samples[index] = HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: smoothed[position]),
                start: sample.startDate, end: sample.endDate, device: sample.device, metadata: metadata)
        }
    }

    private func coordinateHeartRate(_ samples: [HKQuantitySample]) throws -> [HKQuantitySample] {
        let type = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let ordered = samples.indices.filter { samples[$0].quantityType == type }.sorted { samples[$0].startDate < samples[$1].startDate }
        let readings = ordered.enumerated().map { position, index -> HeartReading in
            let sample = samples[index]
            let next = position + 1 < ordered.count ? samples[ordered[position + 1]].startDate.timeIntervalSince(sample.startDate) : 1
            let weight = sample.endDate.timeIntervalSince(sample.startDate)
            return HeartReading(time: sample.startDate.timeIntervalSinceReferenceDate, bpm: sample.quantity.doubleValue(for: unit), weight: max(0.001, weight > 0 ? weight : min(10, max(1, next))))
        }
        let values = try HeartCoordination.values(readings)
        var result = samples
        for (position, index) in ordered.enumerated() {
            let sample = samples[index]
            var metadata = sample.metadata ?? [:]
            metadata[RetimedSampleKeys.smoothing] = HeartCoordination.version
            result[index] = HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: values[position]),
                start: sample.startDate, end: sample.endDate, device: sample.device, metadata: metadata)
        }
        return result
    }

    /// Replaces only the copied heart-rate values with a centred moving average
    /// over neighbouring readings. Timestamps and ownership metadata stay, and
    /// every touched sample is marked so later audits can tell it is smoothed.
    private func smoothHeartRate(_ samples: [HKQuantitySample]) -> [HKQuantitySample] {
        let heartType = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let indices = samples.indices.filter { samples[$0].quantityType == heartType }
        guard indices.count > 2 else { return samples }
        let ordered = indices.sorted { samples[$0].startDate < samples[$1].startDate }
        let values = ordered.map { samples[$0].quantity.doubleValue(for: unit) }
        // First take out local jitter, then pull the whole curve toward its mean
        // so no single stretch of the chart stays noticeably taller than the rest.
        let smoothed = HeartSmoothing.shrink(
            HeartSmoothing.movingAverage(values, window: HeartSmoothing.defaultWindow),
            factor: HeartSmoothing.shrinkFactor)
        var result = samples
        for (offset, index) in ordered.enumerated() {
            let original = samples[index]
            var metadata = original.metadata ?? [:]
            metadata[RetimedSampleKeys.smoothing] = "moving-\(HeartSmoothing.defaultWindow)-shrink-\(Int(HeartSmoothing.shrinkFactor * 100))-v1"
            result[index] = HKQuantitySample(type: original.quantityType,
                                             quantity: HKQuantity(unit: unit, doubleValue: smoothed[offset]),
                                             start: original.startDate, end: original.endDate,
                                             metadata: metadata)
        }
        return result
    }

    private func cumulativeName(_ type: HKQuantityType) -> String {
        switch type {
        case HKQuantityType(.activeEnergyBurned): return "活动热量"
        case HKQuantityType(.distanceCycling): return "骑行距离"
        case HKQuantityType(.distanceWalkingRunning): return "步行/跑步距离"
        case HKQuantityType(.stepCount): return "步数"
        default: return type.identifier
        }
    }

    private func seconds(_ value: TimeInterval) -> String {
        String(format: "%.6f", value)
    }

    private func series(_ sample: HKQuantitySample) async throws -> [Entry] {
        try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var result: [Entry] = []
            var finished = false
            let query = HKQuantitySeriesSampleQuery(quantityType: sample.quantityType, predicate: HKQuery.predicateForObject(with: sample.uuid)) { _, quantity, interval, _, done, error in
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                if let error { finished = true; continuation.resume(throwing: error); return }
                if let quantity, let interval { result.append(Entry(quantity: quantity, interval: interval)) }
                if done { finished = true; continuation.resume(returning: result) }
            }
            store.execute(query)
        }
    }
}
