import Foundation
import HealthKit

// Read-only comparison for the approved "other sources inside the merged
// window" check. Every query stays at sample level (`HKSampleQuery`), so the
// internal entries of a series sample are never read: a sample whose stored
// time range is not fully inside the requested window cannot be returned.
struct ClockHeartAudit {
    let store: HKHealthStore
    private let type = HKQuantityType(.heartRate)
    private let unit = HKUnit.count().unitDivided(by: .minute())

    private struct Row {
        let source: String
        let start: Date
        let end: Date
        let bpm: Double
        let isSeries: Bool
        var own: Bool { source == Bundle.main.bundleIdentifier }
    }

    func report(preview: MergePreview, merged: HKWorkout) async throws -> String {
        // 1) Prove the strict sample predicate on a real original series sample:
        // a window inside that sample must not return it, the full range must.
        let originalPredicate = NSCompoundPredicate(orPredicateWithSubpredicates:
            preview.parts.map { HKQuery.predicateForObjects(from: $0.workout) })
        let originals = try await samples(originalPredicate)
        guard let series = originals.first(where: { $0.count > 1 }) else {
            throw ProbeFailure.message("缺少可验证限时过滤的原段序列样本；未读取时间窗内其他心率。")
        }
        let length = series.endDate.timeIntervalSince(series.startDate)
        let inset = max(1, length / 3)
        let innerStart = series.startDate.addingTimeInterval(inset)
        let innerEnd = series.endDate.addingTimeInterval(-inset)
        guard innerEnd > innerStart else {
            throw ProbeFailure.message("原段序列样本太短，无法验证限时过滤；未读取其他心率。")
        }
        let inner = try await samples(NSCompoundPredicate(andPredicateWithSubpredicates: [
            originalPredicate,
            HKQuery.predicateForSamples(withStart: innerStart, end: innerEnd, options: [.strictStartDate, .strictEndDate])]))
        guard !inner.contains(where: { $0.uuid == series.uuid }) else {
            throw ProbeFailure.message("限时过滤实测未通过：样本级谓词返回了只部分相交的序列样本；为避免越界，未读取其他来源心率。")
        }
        let whole = try await samples(NSCompoundPredicate(andPredicateWithSubpredicates: [
            originalPredicate,
            HKQuery.predicateForSamples(withStart: series.startDate, end: series.endDate, options: [.strictStartDate, .strictEndDate])]))
        guard whole.contains(where: { $0.uuid == series.uuid }) else {
            throw ProbeFailure.message("限时过滤实测未通过：完整范围没有返回该序列样本，停止核对。")
        }

        // 2) Sample-level read of the real merged window.
        let window = DateInterval(start: merged.startDate, end: merged.endDate)
        let inside = try await samples(HKQuery.predicateForSamples(withStart: window.start, end: window.end,
            options: [.strictStartDate, .strictEndDate]))
        let rows = inside.map { sample in
            Row(source: sample.sourceRevision.source.bundleIdentifier,
                start: sample.startDate, end: sample.endDate,
                bpm: sample.quantity.doubleValue(for: unit),
                isSeries: sample.count > 1)
        }
        let own = rows.filter(\.own)
        let other = rows.filter { !$0.own }
        var lines = ["已先在确切原段序列样本上验证：严格样本级时间谓词不会返回只部分相交的样本；本次不展开序列内部条目。",
                     "本次只读窗口：\(window.start.formatted()) — \(window.end.formatted())，\(Int(window.duration)) 秒。",
                     "窗口内本助手 \(own.count) 个心率样本，其他来源 \(other.count) 个；不列出其他来源名称、样本身份或其他时段数据。",
                     "本助手范围：\(summary(own))；其他来源范围：\(summary(other))。"]
        for (index, part) in preview.timeline.parts.enumerated() {
            let local = rows.filter { $0.start >= part.start && $0.end <= part.end }
            lines.append("第 \(index + 1) 段对应真实时间：本助手 \(summary(local.filter(\.own)))；其他来源 \(summary(local.filter { !$0.own }))。")
        }
        // 3) Explain what a large same-window overlap would mean for the chart.
        if !other.isEmpty {
            let ownTimes = own.sorted { $0.start < $1.start }
            var paired = 0
            var biggest = 0.0
            for row in other where row.start >= window.start && row.end <= window.end {
                for candidate in ownTimes where candidate.start >= row.start && candidate.end <= row.end {
                    paired += 1
                    biggest = max(biggest, abs(candidate.bpm - row.bpm))
                }
            }
            lines.append("同一窗口内本助手样本被其他来源时间段完全覆盖的配对：\(paired) 对，其中最大心率差 \(String(format: "%.1f", biggest)) 次/分。")
        }
        lines.append("同一窗口存在其他来源样本，只说明具备显示冲突的条件，不能由此确定健身内部的选取或聚合算法；本次未修改任何数据。")
        return lines.joined(separator: "\n")
    }

    private func summary(_ rows: [Row]) -> String {
        guard let low = rows.map(\.bpm).min(), let high = rows.map(\.bpm).max() else { return "未读到值" }
        let series = rows.filter(\.isSeries).count
        return "\(rows.count) 个样本（序列 \(series) 个），\(String(format: "%.1f", low))–\(String(format: "%.1f", high)) 次/分"
    }

    private func samples(_ predicate: NSPredicate) async throws -> [HKQuantitySample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: (result ?? []).compactMap { $0 as? HKQuantitySample }) }
            }
            store.execute(query)
        }
    }
}
