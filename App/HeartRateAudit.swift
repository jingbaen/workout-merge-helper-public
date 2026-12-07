import Foundation
import HealthKit

// Read-only comparison. Series quantities keep their original time intervals.
struct HeartRateAudit {
    let store: HKHealthStore
    private let type = HKQuantityType(.heartRate)
    private let unit = HKUnit.count().unitDivided(by: .minute())

    private struct Point: Hashable {
        let sourceID: UUID
        let start: Date
        let end: Date
        let bpm: Double
    }
    private struct Snapshot {
        let samples: [HKQuantitySample]
        let points: Set<Point>
        let statistics: HKStatistics?
    }

    func report(preview: MergePreview, merged: HKWorkout) async throws -> String {
        let originals = preview.parts.map(\.workout)
        let predicates = originals.map { HKQuery.predicateForObjects(from: $0) }
        let expected = try await snapshot(NSCompoundPredicate(orPredicateWithSubpredicates: predicates))
        let actual = try await snapshot(HKQuery.predicateForObjects(from: merged))
        var projected = expected.points
        if preview.mode.isContinuous {
            projected = []
            for point in expected.points {
                for part in preview.timeline.parts {
                    if let interval = try part.shifted(DateInterval(start: point.start, end: point.end), cumulative: false) {
                        projected.insert(Point(sourceID: point.sourceID, start: interval.start, end: interval.end, bpm: point.bpm))
                    }
                }
            }
        }
        let version = merged.metadata?["WorkoutMergeProcessingVersion"] as? String
        let usesPreparedHeart = preview.mode.isContinuous &&
            (version == HeartCoordination.version || MergePreview.usesActiveTotals(version))
        if usesPreparedHeart {
            projected = Set(preview.combined.samples.filter { $0.quantityType == type }.map { sample in
                let source = (sample.metadata?[RetimedSampleKeys.originalID] as? String).flatMap(UUID.init(uuidString:)) ?? sample.uuid
                return Point(sourceID: source, start: sample.startDate, end: sample.endDate, bpm: sample.quantity.doubleValue(for: unit))
            })
        }
        let expectedIDs = Set(projected.map(\.sourceID))
        let actualIDs = Set(actual.points.map(\.sourceID))
        let smoothed = actual.samples.contains { $0.metadata?[RetimedSampleKeys.smoothing] != nil }
        var lines = ["心率检查为只读，不创建或删除健康数据。",
                     "原记录去重后：\(expected.samples.count) 个样本，展开并按所选模式映射后 \(projected.count) 个值。"]
        if usesPreparedHeart { lines.append("按保存记录的心率处理版本复核。") }
        else if smoothed { lines.append("此记录使用旧版平滑规则。") }
        lines.append(contentsOf: [
            "合并记录：\(actual.samples.count) 个样本，展开后 \(actual.points.count) 个值。",
            "其中序列样本：原记录 \(expected.samples.filter { $0.count > 1 }.count) 个，合并记录 \(actual.samples.filter { $0.count > 1 }.count) 个。",
            "缺少样本 \(expectedIDs.subtracting(actualIDs).count) 个；额外样本 \(actualIDs.subtracting(expectedIDs).count) 个。",
            "缺少心率值 \(projected.subtracting(actual.points).count) 个；额外或不同值 \(actual.points.subtracting(projected).count) 个。",
            "合并记录查询统计：\(summary(actual.statistics))",
            "合并记录自带统计：\(summary(merged.statistics(for: type)))"])
        let grouped = Dictionary(grouping: actual.points) {
            "\($0.start.timeIntervalSinceReferenceDate.bitPattern)|\($0.end.timeIntervalSinceReferenceDate.bitPattern)"
        }
        let conflicting = grouped.values.filter { Set($0.map(\.bpm)).count > 1 }.count
        lines.append("合并关联明细中，相同起止时间出现不同心率值的区间：\(conflicting) 个。")
        if let low = projected.map(\.bpm).min(), let high = projected.map(\.bpm).max() {
            lines.append("预期心率范围：\(String(format: "%.1f", low))–\(String(format: "%.1f", high)) 次/分。")
        }
        lines.append("合并关联明细中跨度超过 10 秒的值：\(actual.points.filter { $0.end.timeIntervalSince($0.start) > 10 }.count) 个。")
        // Diagnostics aimed at the native chart: expanded series entries keep
        // their original intervals, so overlaps and boundary jumps can show up
        // as tall vertical strokes even when sliding windows look small.
        let ordered = actual.points.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        var overlaps = 0
        var maxOverlap = 0.0
        var maxStartGap = 0.0
        var maxJump = 0.0
        if ordered.count > 1 {
            for index in 1..<ordered.count {
                let previous = ordered[index - 1]
                let current = ordered[index]
                if current.start < previous.end {
                    overlaps += 1
                    maxOverlap = max(maxOverlap, previous.end.timeIntervalSince(current.start))
                }
                maxStartGap = max(maxStartGap, current.start.timeIntervalSince(previous.start))
                maxJump = max(maxJump, abs(current.bpm - previous.bpm))
            }
        }
        lines.append("合并记录中相邻样本时间区间重叠：\(overlaps) 对，最大重叠 \(String(format: "%.3f", maxOverlap)) 秒。")
        lines.append("相邻样本最大开始间隔 \(String(format: "%.1f", maxStartGap)) 秒；相邻最大心率跳变 \(String(format: "%.1f", maxJump)) 次/分。")
        if let firstStart = ordered.first?.start {
            let buckets = Dictionary(grouping: ordered) { Int($0.start.timeIntervalSince(firstStart) / 10) }
            var maxBucketValues = 0
            var maxBucketSpread = 0.0
            for values in buckets.values {
                maxBucketValues = max(maxBucketValues, values.count)
                if let low = values.map(\.bpm).min(), let high = values.map(\.bpm).max() {
                    maxBucketSpread = max(maxBucketSpread, high - low)
                }
            }
            lines.append("按合并起点每 10 秒分桶：\(buckets.count) 个有样本的桶；单桶最多 \(maxBucketValues) 个样本，单桶最大高低差 \(String(format: "%.1f", maxBucketSpread)) 次/分。")
        }
        if preview.timeline.parts.count > 1 {
            for index in 1..<preview.timeline.parts.count {
                let previousEnd = preview.timeline.parts[index - 1].end
                let nextStart = preview.timeline.parts[index].start
                let before = ordered.last { $0.start >= preview.timeline.parts[index - 1].start && $0.end <= previousEnd }
                let after = ordered.first { $0.start >= nextStart }
                if let before, let after {
                    lines.append("第 \(index)/\(index + 1) 段边界：前段最后样本 \(String(format: "%.1f", before.bpm)) 次/分，后段首个样本 \(String(format: "%.1f", after.bpm)) 次/分，间隔 \(String(format: "%.1f", after.start.timeIntervalSince(before.end))) 秒。")
                }
            }
        }
        lines.append("此处只查询与本条及确切原段关联的心率，不扫描时间窗内其他静息或运动记录。图上的竖线不能直接当作无效原数据删除。")
        for (index, workout) in originals.sorted(by: { $0.startDate < $1.startDate }).enumerated() {
            let subset = expected.points.filter { $0.start >= workout.startDate && $0.end <= workout.endDate }
            lines.append("第 \(index + 1) 段时间内可读取 \(subset.count) 个心率值。")
        }
        let outside = actual.points.filter { point in
            !preview.timeline.parts.contains { point.start >= $0.start && point.end <= $0.end }
        }.count
        let timed = actual.points.map { TimedHeartValue(time: $0.start, bpm: $0.bpm) }
        func spread(_ values: [TimedHeartValue], _ seconds: Double) -> String {
            guard let difference = HeartWindowRange.maximum(values, seconds: seconds) else { return "没有成对读数" }
            return String(format: "%.1f 次/分", difference)
        }
        lines.append("仅本条合并记录，按读数开始时间计算任意滑动窗口内的最大心率差（至少两次读数）。")
        for seconds in [5, 10, 20] {
            lines.append("任意 \(seconds) 秒：\(spread(timed, Double(seconds)))。")
        }
        for (index, part) in preview.timeline.parts.enumerated() {
            let local = actual.points.filter { $0.start >= part.start && $0.end <= part.end }
                .map { TimedHeartValue(time: $0.start, bpm: $0.bpm) }
            lines.append("第 \(index + 1) 段任意 10 秒：\(spread(local, 10))。")
        }
        lines.append("以上窗口仅用于对照原生图形；健身每列使用的时间宽度及选值方式未知。")
        lines.append("未完整落在任一原段时间内的值：\(outside) 个（需核对跨边界区间，不代表已补造数据）。")
        if projected.isEmpty {
            lines.append("原记录合集没有读到心率明细，不能据此判定原记录没有心率，请检查读取权限和原记录。")
        } else if usesPreparedHeart {
            lines.append(projected == actual.points ? "处理后的心率与已保存副本逐值一致。" : "处理后的心率与保存值存在差异，未通过复核。")
        } else if smoothed {
            lines.append("此记录采用旧版平滑规则，按其原有版本核对。")
        } else if projected == actual.points && expectedIDs == actualIDs {
            lines.append("本次可读取的心率值与所选模式的预期时间区间一致；健身显示或心率区间仍需单独核对。")
        } else {
            lines.append("关联或明细存在差异，先保留此结果排查，不重复保存。")
        }
        return lines.joined(separator: "\n")
    }

    private func snapshot(_ predicate: NSPredicate) async throws -> Snapshot {
        let samples: [HKQuantitySample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: (result ?? []).compactMap { $0 as? HKQuantitySample }) }
            }
            store.execute(query)
        }
        var points = Set<Point>()
        for sample in samples {
            if sample.count > 1 {
                points.formUnion(try await series(sample))
            } else {
                let value = sample.quantity.doubleValue(for: unit)
                guard value.isFinite else { throw ProbeFailure.message("读到非有限心率值，停止核对。") }
                let id = (sample.metadata?[RetimedSampleKeys.originalID] as? String).flatMap(UUID.init(uuidString:)) ?? sample.uuid
                points.insert(Point(sourceID: id, start: sample.startDate, end: sample.endDate, bpm: value))
            }
        }
        let statistics: HKStatistics? = try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                                          options: [.discreteAverage, .discreteMin, .discreteMax]) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result) }
            }
            store.execute(query)
        }
        return Snapshot(samples: samples, points: points, statistics: statistics)
    }

    private func series(_ sample: HKQuantitySample) async throws -> [Point] {
        try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var points: [Point] = []
            var finished = false
            let query = HKQuantitySeriesSampleQuery(quantityType: type, predicate: HKQuery.predicateForObject(with: sample.uuid)) { _, quantity, interval, _, done, error in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                if let error { finished = true; continuation.resume(throwing: error); return }
                if let quantity, let interval {
                    let value = quantity.doubleValue(for: unit)
                    guard value.isFinite else {
                        finished = true; continuation.resume(throwing: ProbeFailure.message("心率序列含非有限值，停止核对。")); return
                    }
                    points.append(Point(sourceID: sample.uuid, start: interval.start, end: interval.end, bpm: value))
                }
                if done { finished = true; continuation.resume(returning: points) }
            }
            store.execute(query)
        }
    }

    private func summary(_ statistics: HKStatistics?) -> String {
        func value(_ quantity: HKQuantity?) -> String { quantity.map { String(format: "%.1f", $0.doubleValue(for: unit)) } ?? "未知" }
        return "平均 \(value(statistics?.averageQuantity()))，最低 \(value(statistics?.minimumQuantity()))，最高 \(value(statistics?.maximumQuantity())) 次/分"
    }
}
