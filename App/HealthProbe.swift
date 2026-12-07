import Foundation
import HealthKit
import CoreLocation

enum ProbeFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

struct WriteAccessItem: Identifiable {
    let id: String
    let name: String
    let status: String
    let allowed: Bool
}

struct WorkoutDetails {
    let workout: HKWorkout
    let samples: [HKQuantitySample]
    let routes: [[CLLocation]]
    let routeMetadata: [[String: Any]]
    let notes: [String]
    let ownedSampleGroup: String?
    let effortScore: Double?
    let elevationAscent: Double?
    let elevationDescent: Double?
    let resolvedDistanceOverride: Double?
    let resolvedEnergyOverride: Double?
    let contextOverride: WorkoutContext?
    init(workout: HKWorkout, samples: [HKQuantitySample], routes: [[CLLocation]], notes: [String],
         ownedSampleGroup: String? = nil, effortScore: Double? = nil,
         elevationAscent: Double? = nil, elevationDescent: Double? = nil,
         resolvedDistance: Double? = nil,
         resolvedEnergy: Double? = nil, context: WorkoutContext? = nil,
         routeMetadata: [[String: Any]] = []) {
        self.workout = workout; self.samples = samples; self.routes = routes; self.notes = notes; self.ownedSampleGroup = ownedSampleGroup
        self.routeMetadata = routeMetadata
        self.effortScore = effortScore
        self.elevationAscent = elevationAscent
        self.elevationDescent = elevationDescent
        self.resolvedDistanceOverride = resolvedDistance
        self.resolvedEnergyOverride = resolvedEnergy
        self.contextOverride = context
    }
    // Prefer the workout total, then the GPS route length, then the sample sum.
    // Long rides can have distance samples that do not cover the whole workout
    // (and totalDistance is deprecated on iOS 17), which made saved totals
    // disagree with the source totals.
    var resolvedDistance: ResolvedTotal? {
        let type = HKQuantityType(workout.workoutActivityType == .cycling ? .distanceCycling : .distanceWalkingRunning)
        let copies = samples.filter { $0.quantityType == type && $0.metadata?[RetimedSampleKeys.distanceAggregation] != nil }
        return ResolvedTotal.firstValid([
            (resolvedDistanceOverride, "plan"),
            (workout.totalDistance?.doubleValue(for: .meter()), "workout"),
            (workout.metadata?["WorkoutMergeProbeID"] == nil ? RouteDistance.meters(routes: routes) : nil, "gps"),
            (workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .meter()), "statistics"),
            (copies.isEmpty ? nil : copies.reduce(0) { $0 + $1.quantity.doubleValue(for: .meter()) }, "owned-summaries")])
    }
    var distance: Double? { resolvedDistance?.value }
    var resolvedEnergy: ResolvedTotal? {
        let type = HKQuantityType(.activeEnergyBurned)
        let copies = samples.filter { $0.quantityType == type && $0.metadata?[RetimedSampleKeys.energyAggregation] != nil }
        return ResolvedTotal.firstValid([
            (resolvedEnergyOverride, "plan"),
            (workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()), "workout"),
            (workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .kilocalorie()), "statistics"),
            (copies.isEmpty ? nil : copies.reduce(0) { $0 + $1.quantity.doubleValue(for: .kilocalorie()) }, "owned-summaries")])
    }
    var energy: Double? { resolvedEnergy?.value }
    var context: WorkoutContext {
        contextOverride ?? WorkoutContext([workout], routeMetadata: [workout.uuid: routeMetadata],
                                          measurementMetadata: [workout.uuid: samples.compactMap(\.metadata)])
    }
    var ascent: Double? { elevation(HKMetadataKeyElevationAscended) ?? elevationAscent }
    var descent: Double? { elevation(HKMetadataKeyElevationDescended) ?? elevationDescent }

    private func elevation(_ key: String) -> Double? {
        func meters(_ value: Any?) -> Double? {
            guard let quantity = value as? HKQuantity, quantity.is(compatibleWith: .meter()) else { return nil }
            let result = quantity.doubleValue(for: .meter())
            return result.isFinite && result >= 0 ? result : nil
        }
        if workout.metadata?[key] != nil { return meters(workout.metadata?[key]) }
        let type = HKQuantityType(workout.workoutActivityType == .cycling ? .distanceCycling : .distanceWalkingRunning)
        var ids = Set<UUID>()
        let distances = samples.filter { $0.quantityType == type && ids.insert($0.uuid).inserted }
        guard !distances.isEmpty else { return nil }
        let values = distances.map { meters($0.metadata?[key]) }
        guard values.allSatisfy({ $0 != nil }) else { return nil }
        let total = values.compactMap { $0 }.reduce(0, +)
        return total.isFinite ? total : nil
    }
}

final class HealthProbe {
    let store = HKHealthStore()
    private let journalKey = "WorkoutMerge.probe.pending.v1"
    private let stageKey = "WorkoutMerge.probe.stage.v1"
    private let completeKey = "WorkoutMerge.probe.complete.v1"
    private let markerKey = "WorkoutMergeProbeID"
    private let fingerprintKey = "WorkoutMergeCombinationV1"
    private let ownedRegistryKey = "WorkoutMerge.ownedGroups.v1"
    private let builderTokenKey = "WorkoutMerge.builderToken.v1"
    private var lastInspectedPreview: MergePreview?
    private(set) var lastInspectedSaved: WorkoutDetails?
    private let quantityTypes: [HKQuantityType] = [
        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.distanceCycling), HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.cyclingSpeed), HKQuantityType(.cyclingCadence), HKQuantityType(.cyclingPower),
        HKQuantityType(.walkingSpeed), HKQuantityType(.stepCount)
    ]
    var pendingID: UUID? { UserDefaults.standard.string(forKey: journalKey).flatMap(UUID.init(uuidString:)) }
    var hasIncompleteSave: Bool { pendingID != nil && !UserDefaults.standard.bool(forKey: completeKey) }

    private var ownedQuantityTypes: [HKQuantityType] {
        if #available(iOS 18.0, *) { return quantityTypes + [HKQuantityType(.workoutEffortScore)] }
        return quantityTypes
    }

    private var allReadTypes: Set<HKObjectType> {
        var types = Set(ownedQuantityTypes.map { $0 as HKObjectType })
            .union([HKObjectType.workoutType(), HKSeriesType.workoutRoute()])
        if #available(iOS 18.0, *) { types.insert(HKQuantityType(.estimatedWorkoutEffortScore)) }
        return types
    }

    private func authorizeHealthData() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw ProbeFailure.message("此设备不支持健康数据。") }
        // Both entry points use the same request and the same persistent store.
        // A completed request is not evidence that read or write was granted.
        try await store.requestAuthorization(toShare: allWriteTypes, read: allReadTypes)
    }

    func authorizeRead() async throws {
        try await authorizeHealthData()
    }

    private var allWriteTypes: Set<HKSampleType> {
        Set(ownedQuantityTypes.map { $0 as HKSampleType }).union([HKObjectType.workoutType(), HKSeriesType.workoutRoute()])
    }

    func writeAccessItems() -> [WriteAccessItem] {
        let ordered: [HKObjectType] = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()] + ownedQuantityTypes.map { $0 as HKObjectType }
        return ordered.map { type in
            let authorization = store.authorizationStatus(for: type)
            let status: String
            switch authorization {
            case .sharingAuthorized: status = "允许写入"
            case .sharingDenied: status = "未允许写入"
            case .notDetermined: status = "尚未请求"
            @unknown default: status = "状态未知"
            }
            return WriteAccessItem(id: type.identifier, name: typeName(type), status: status, allowed: authorization == .sharingAuthorized)
        }
    }

    func requestGeneralWrite() async throws -> String {
        guard HKHealthStore.isHealthDataAvailable() else { throw ProbeFailure.message("此设备不支持健康数据。") }
        try await step("请求写入授权；不创建记录") {
            try await self.authorizeHealthData()
        }
        let items = writeAccessItems()
        let count = items.filter(\.allowed).count
        return "写入授权请求已处理：目前允许 \(count)/\(items.count) 项。未创建健康记录。\n若系统没有弹出新授权页，或所需项目仍未允许，请在健康 → 摘要 → 头像 → 隐私下的 App 中选择本应用，检查写入开关。保存时只检查所选记录实际需要的项目。"
    }

    func workouts(from start: Date, to end: Date) async throws -> [HKWorkout] {
        guard start < end else { throw ProbeFailure.message("结束日期必须晚于开始日期。") }
        let range = HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate, .strictEndDate])
        let sports = NSCompoundPredicate(orPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .cycling), HKQuery.predicateForWorkouts(with: .walking)
        ])
        let result = try await samples(type: .workoutType(), predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [range, sports]), limit: 201)
        guard result.count <= 200 else { throw ProbeFailure.message("超过 200 条，请缩小日期范围后重新读取。") }
        return (result as? [HKWorkout] ?? []).filter { $0.metadata?[markerKey] == nil }
    }

    func details(_ workout: HKWorkout) async throws -> WorkoutDetails {
        let predicate = HKQuery.predicateForObjects(from: workout)
        var values: [HKQuantitySample] = []
        var notes: [String] = []
        for type in quantityTypes {
            let found = try await samples(type: type, predicate: predicate)
            values += found.compactMap { $0 as? HKQuantitySample }
            notes.append("\(type.identifier): \(found.count) 条可读取关联样本")
        }
        let routeSamples = try await samples(type: HKSeriesType.workoutRoute(), predicate: predicate).compactMap { $0 as? HKWorkoutRoute }
        var routes: [[CLLocation]] = []
        for route in routeSamples {
            routes.append(try await locations(route))
        }
        notes.append("路线 \(routes.count) 段，\(routes.reduce(0) { $0 + $1.count }) 个位置点")
        notes.append("可读取的骑行速度、踏频、功率、步行速度与步数一并尝试关联；心率按已有样本关联，只读核对可展开压缩序列，海拔保留于路线点。")
        notes.append("没有读到数据不代表没有记录，也可能未授予读取权限。")
        var effort = try await readEffort(workout)
        if effort == nil {
            effort = estimatedEffort(from: values)
            if let effort { notes.append("未读到官方耗力评分，已按心率估算约 \(effort) 分（可在健身中手动改）。") }
        }
        if effort == nil { notes.append("未读到这段的耗力评分；不会以零代替，也不会从热量推算。") }
        if workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false && routes.allSatisfy({ $0.isEmpty }) {
            notes.append("这段室外锻炼未读到路线。可能没有路线或读取受限，新记录无法凭空恢复地图。")
        }
        var ascentFromRoute: Double?
        var descentFromRoute: Double?
        if workout.metadata?[HKMetadataKeyElevationAscended] == nil || workout.metadata?[HKMetadataKeyElevationDescended] == nil {
            let summaries = routes.compactMap { RouteElevation.summary(altitudes: $0.filter { $0.verticalAccuracy >= 0 }.map(\.altitude)) }
            if !summaries.isEmpty, summaries.count == routes.count {
                let summary = (ascent: summaries.reduce(0) { $0 + $1.ascent }, descent: summaries.reduce(0) { $0 + $1.descent })
                ascentFromRoute = summary.ascent
                descentFromRoute = summary.descent
                notes.append("未读到官方爬升元数据，已用路线海拔（中值滤波 + 3 米滞回）估算：上升 \(Int(summary.ascent.rounded())) 米、下降 \(Int(summary.descent.rounded())) 米。")
            }
        }
        return WorkoutDetails(workout: workout, samples: values, routes: routes, notes: notes, effortScore: effort,
                              elevationAscent: ascentFromRoute, elevationDescent: descentFromRoute,
                              routeMetadata: routeSamples.compactMap(\.metadata))
    }

    private func estimatedEffort(from samples: [HKQuantitySample]) -> Double? {
        let heartType = HKQuantityType(.heartRate)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let values = samples.filter { $0.quantityType == heartType }
            .map { $0.quantity.doubleValue(for: unit) }
            .filter { $0.isFinite && $0 > 0 }
        guard !values.isEmpty else { return nil }
        let average = values.reduce(0, +) / Double(values.count)
        return HeartRateEffort.estimate(averageBPM: average, maximumBPM: values.max())
    }

    private func readEffort(_ workout: HKWorkout) async throws -> Double? {
        guard #available(iOS 18.0, *) else { return nil }
        let predicate = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        // Prefer the person's rating; only use the system estimate when absent.
        let identifiers: [HKQuantityTypeIdentifier] = [.workoutEffortScore, .estimatedWorkoutEffortScore]
        for identifier in identifiers {
            let found = try await samples(type: HKQuantityType(identifier), predicate: predicate, limit: 1)
            if let sample = found.first as? HKQuantitySample {
                let score = sample.quantity.doubleValue(for: .appleEffortScore())
                guard score.isFinite && (1...10).contains(score) else {
                    throw ProbeFailure.message("原段耗力评分不在 1–10 范围内，不能可靠求平均；未保存。")
                }
                return score
            }
        }
        return nil
    }

    private func requiredWriteTypes(for details: WorkoutDetails) -> Set<HKSampleType> {
        var types: Set<HKSampleType> = [HKObjectType.workoutType()]
        if !details.routes.isEmpty { types.insert(HKSeriesType.workoutRoute()) }
        for sample in details.samples { types.insert(sample.quantityType) }
        if details.energy != nil { types.insert(HKQuantityType(.activeEnergyBurned)) }
        if details.distance != nil {
            types.insert(HKQuantityType(details.workout.workoutActivityType == .cycling ? .distanceCycling : .distanceWalkingRunning))
        }
        if #available(iOS 18.0, *), details.effortScore != nil { types.insert(HKQuantityType(.workoutEffortScore)) }
        return types
    }

    func requestWrite(for details: WorkoutDetails) async throws {
        let types = requiredWriteTypes(for: details)
        try await step("请求所选记录所需的写入授权；此步骤不保存健康记录") {
            try await self.authorizeHealthData()
        }
        let missing = types.filter { store.authorizationStatus(for: $0) != .sharingAuthorized }
            .map { typeName($0) }.sorted()
        guard missing.isEmpty else {
            throw ProbeFailure.message("仍未获准写入：\(missing.joined(separator: "、"))。本次未创建记录。可在健康 App 的本应用权限中检查。")
        }
    }

    func prepareMerge(_ workouts: [HKWorkout], mode: MergeTimeMode = .continuous, segmentGap: TimeInterval = 0,
                      heartSmoothing: Bool = true, processingVersion: String? = MergePreview.currentProcessingVersion,
                      boundaryGaps: [TimeInterval]? = nil,
                      weatherSupplement: WeatherSupplement = WeatherSupplement(),
                      skipGeneratedCyclingLaps: Bool = false) async throws -> MergePreview {
        guard workouts.count >= 2 else { throw MergeError.tooFew }
        var parts: [WorkoutDetails] = []
        for workout in workouts { parts.append(try await details(workout)) }
        await NativeHeartZones.refresh(store: store)
        let base = try MergePreview(parts, mode: mode, segmentGap: segmentGap, heartSmoothing: heartSmoothing,
                                    processingVersion: processingVersion, boundaryGaps: boundaryGaps,
                                    weatherSupplement: weatherSupplement, skipGeneratedCyclingLaps: skipGeneratedCyclingLaps)
        if mode == .realTime { return base }
        let group = UUID().uuidString
        let retiming = SampleRetiming(store: store)
        let transformed = try await retiming.prepare(parts: base.parts, timeline: base.timeline, group: group,
                                                     heartSmoothing: heartSmoothing, processingVersion: processingVersion)
        return try MergePreview(parts, mode: mode, preparedSamples: transformed, ownedSampleGroup: group,
                                segmentGap: segmentGap, heartSmoothing: heartSmoothing, processingVersion: processingVersion,
                                boundaryGaps: base.timeline.boundaryGaps, weatherSupplement: weatherSupplement,
                                skipGeneratedCyclingLaps: base.skipGeneratedCyclingLaps)
    }

    func saveMerge(_ preview: MergePreview) async throws -> UUID {
        // Rebuild from the selected objects; never trust totals supplied by a view.
        let checked = try MergePreview(preview.parts, mode: preview.mode,
                                       preparedSamples: preview.mode.isContinuous ? preview.combined.samples : nil,
                                       ownedSampleGroup: preview.combined.ownedSampleGroup,
                                       segmentGap: preview.segmentGap,
                                        heartSmoothing: preview.heartSmoothing, processingVersion: preview.processingVersion,
                                        boundaryGaps: preview.timeline.boundaryGaps, weatherSupplement: preview.weatherSupplement,
                                        skipGeneratedCyclingLaps: preview.skipGeneratedCyclingLaps)
        if preview.mode.isContinuous && checked.combined.ownedSampleGroup == nil {
            throw ProbeFailure.message("连续拼接尚未准备测量数据，请重新生成预览。")
        }
        return try await saveNewRecord(checked.combined, fingerprint: checked.fingerprint, count: checked.parts.count,
                                       intervals: checked.timeline.parts.map { DateInterval(start: $0.start, end: $0.end) })
    }

    func inspectMergeHeartRate(_ preview: MergePreview) async throws -> String {
        let found = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObjects(withMetadataKey: fingerprintKey, allowedValues: [preview.fingerprint]), limit: 2)
        guard found.count == 1, let merged = found.first as? HKWorkout else {
            throw ProbeFailure.message("需读到这组原记录对应的唯一合并记录才能核对心率；当前找到 \(found.count) 条。此操作未创建记录。")
        }
        return try await HeartRateAudit(store: store).report(preview: preview, merged: merged)
    }

    func inspectOriginalPresentation(_ workouts: [HKWorkout]) async throws -> String {
        guard !workouts.isEmpty, workouts.allSatisfy({ $0.metadata?[markerKey] == nil }) else {
            throw ProbeFailure.message("请选择要核对的原锻炼。")
        }
        var reports: [String] = []
        for workout in workouts.sorted(by: { $0.startDate < $1.startDate }) {
            let predicate = HKQuery.predicateForObjects(from: workout)
            var measurements: [HKQuantitySample] = []
            for type in quantityTypes {
                measurements += try await samples(type: type, predicate: predicate).compactMap { $0 as? HKQuantitySample }
            }
            let routes = try await samples(type: HKSeriesType.workoutRoute(), predicate: predicate).compactMap(\.metadata)
            reports.append(FitnessPresentationAudit.report(workout, samples: measurements, routes: routes))
        }
        return (["只读核对 \(workouts.count) 条所选原锻炼。仅列出所选记录的关联元数据；通用字段显示键名和类型。"] + reports)
            .joined(separator: "\n\n")
    }

    func inspectLastMerge() async throws -> String {
        guard let id = pendingID else { throw ProbeFailure.message("本机没有上次保存标记，未扩大查找其他健康记录。") }
        let found = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: id), limit: 2)
        guard found.count == 1, let merged = found.first as? HKWorkout,
              merged.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier,
              merged.metadata?[markerKey] != nil,
              let rawMode = merged.metadata?["WorkoutMergeTimeMode"] as? String,
              let mode = MergeTimeMode(rawValue: rawMode),
              let count = merged.metadata?["WorkoutMergeSourceCount"] as? Int,
              let group = merged.metadata?[RetimedSampleKeys.group] as? String,
              UUID(uuidString: group) != nil else {
            throw ProbeFailure.message("上次保存对象或来源标记不完整，停止核对。")
        }
        let actual = try await details(merged)
        let ids = Set(actual.samples.filter {
            $0.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier &&
            $0.metadata?[RetimedSampleKeys.group] as? String == group
        }.compactMap { ($0.metadata?[RetimedSampleKeys.originalWorkoutID] as? String).flatMap(UUID.init(uuidString:)) })
        guard (2...200).contains(count), ids.count == count else {
            throw ProbeFailure.message("无法从本条记录的汇总样本准确还原原段身份，停止核对，未猜选记录。")
        }
        var originals: [HKWorkout] = []
        for originalID in ids {
            let result = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: originalID), limit: 2)
            guard result.count == 1, let original = result.first as? HKWorkout, original.metadata?[markerKey] == nil else {
                throw ProbeFailure.message("某个确切原段未读到或身份不符，停止核对。")
            }
            originals.append(original)
        }
        let restoredGap = merged.metadata?["WorkoutMergeSegmentGap"] as? TimeInterval ?? 0
        let smoothed = merged.metadata?["WorkoutMergeHeartSmoothing"] != nil
        let version = merged.metadata?["WorkoutMergeProcessingVersion"] as? String
        let gaps = (merged.metadata?["WorkoutMergeBoundaryGaps"] as? String).map { $0.split(separator: ",").compactMap { Double($0) } }
        let preview = try await prepareMerge(originals, mode: mode, segmentGap: max(0, restoredGap), heartSmoothing: smoothed,
                                            processingVersion: version, boundaryGaps: gaps,
                                            weatherSupplement: WeatherSupplement(metadata: merged.metadata),
                                            skipGeneratedCyclingLaps: merged.metadata?[MergePreview.lapComparisonKey] as? Bool == true)
        guard merged.metadata?[fingerprintKey] as? String == preview.fingerprint else {
            throw ProbeFailure.message("原段组合指纹不匹配，停止核对。")
        }
        let heart = try await HeartRateAudit(store: store).report(preview: preview, merged: merged)
        lastInspectedPreview = preview; lastInspectedSaved = actual
        let statistics = WorkoutStatistics.report(merged: actual, originals: preview.parts, group: group)
        let presentation = ([actual] + preview.parts).map {
            FitnessPresentationAudit.report($0.workout, samples: $0.samples, routes: $0.routeMetadata)
        }.joined(separator: "\n\n")
        return "核对本机上次保存的唯一合并记录，共 \(count) 个原段。\n\n" + statistics
            + "\n\n" + presentation + "\n\n" + RouteAudit.report(preview: preview, actual: actual) + "\n\n" + heart
    }

    func restoreLastPreview() async throws -> MergePreview {
        if let cached = lastInspectedPreview {
            return try await prepareMerge(cached.parts.map(\.workout), mode: cached.mode, segmentGap: cached.segmentGap,
                                         heartSmoothing: cached.heartSmoothing, processingVersion: cached.processingVersion,
                                         boundaryGaps: cached.timeline.boundaryGaps, weatherSupplement: cached.weatherSupplement,
                                         skipGeneratedCyclingLaps: cached.skipGeneratedCyclingLaps)
        }
        _ = try await inspectLastMerge()
        guard let restored = lastInspectedPreview else { throw ProbeFailure.message("没有可还原的确切原段，未猜选记录。") }
        return restored
    }

    func inspectClockHeartOverlap() async throws -> String {
        _ = try await inspectLastMerge()
        guard let preview = lastInspectedPreview, let actual = lastInspectedSaved else {
            throw ProbeFailure.message("尚未还原确切原段，未读取其他心率。")
        }
        return try await ClockHeartAudit(store: store).report(preview: preview, merged: actual.workout)
    }

    func inspectRecoveryWindows() async throws -> String {
        _ = try await inspectLastMerge()
        guard let original = lastInspectedPreview?.parts.last?.workout,
              let merged = lastInspectedSaved?.workout else {
            throw ProbeFailure.message("未能定位上次合并记录及最后原段。")
        }
        return try await recoveryReport(original: original, mergedEnd: merged.endDate,
                                        heading: "合并记录 \(merged.uuid.uuidString)；最后原段 \(original.uuid.uuidString)。")
    }

    func inspectPreviewRecovery(_ preview: MergePreview) async throws -> String {
        guard let original = preview.parts.last?.workout else {
            throw ProbeFailure.message("未能定位预览中的最后原段。")
        }
        return try await recoveryReport(original: original, mergedEnd: preview.timeline.end,
                                        heading: "当前预览的最后原段 \(original.uuid.uuidString)。")
    }

    private func recoveryReport(original: HKWorkout, mergedEnd: Date, heading: String) async throws -> String {
        let heartRate = HKQuantityType(.heartRate)
        let originalSource = HKQuery.predicateForObjects(from: original.sourceRevision.source)
        let assistantSource = HKQuery.predicateForObjects(from: HKSource.default())

        func count(after date: Date, from source: NSPredicate) async throws -> Int {
            let end = date.addingTimeInterval(180)
            let window = HKQuery.predicateForSamples(withStart: date, end: end, options: [.strictStartDate, .strictEndDate])
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [source, window])
            return try await samples(type: heartRate, predicate: predicate).filter {
                $0.startDate >= date && $0.startDate < end && $0.endDate <= end
            }.count
        }

        let originalCount = try await count(after: original.endDate, from: originalSource)
        let mergedOriginalCount: Int
        if original.endDate == mergedEnd {
            mergedOriginalCount = originalCount
        } else {
            mergedOriginalCount = try await count(after: mergedEnd, from: originalSource)
        }
        let mergedAssistantCount = try await count(after: mergedEnd, from: assistantSource)
        let offset = Int(mergedEnd.timeIntervalSince(original.endDate).rounded())
        return [
            heading,
            "末段结束 \(original.endDate.formatted())；合并结束 \(mergedEnd.formatted())（偏移 \(offset) 秒）。",
            "末段真实结束后 3 分钟，末段来源读到 \(originalCount) 条心率样本。",
            "合并结束后 3 分钟，末段来源读到 \(mergedOriginalCount) 条，本助手来源读到 \(mergedAssistantCount) 条。",
            "只统计指定来源和两个时间窗，零条也可能表示读取受限。卡片实际显示由 Apple 健身确认。"
        ].joined(separator: "\n")
    }

    private func saveNewRecord(_ details: WorkoutDetails, fingerprint: String, count: Int, intervals: [DateInterval]) async throws -> UUID {
        guard !hasIncompleteSave else { throw ProbeFailure.message("上次保存尚未完成，请先检查并撤回不完整记录。") }
        let existing = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObjects(withMetadataKey: fingerprintKey, allowedValues: [fingerprint]), limit: 1)
        guard existing.isEmpty else { throw ProbeFailure.message("这组原记录已经保存过，未重复创建。若确需重做，请先撤回旧的合并记录。") }
        let missing = requiredWriteTypes(for: details).filter { store.authorizationStatus(for: $0) != .sharingAuthorized }
        guard missing.isEmpty else {
            throw ProbeFailure.message("写入权限不足或发生变化，本次未创建。请先准备写入授权。")
        }
        let original = details.workout
        let routeType = HKSeriesType.workoutRoute()
        if !details.routes.isEmpty && store.authorizationStatus(for: routeType) != .sharingAuthorized {
            throw ProbeFailure.message("未获准写入路线，没有创建合并记录。")
        }
        let probeID = UUID().uuidString
        var metadata: [String: Any] = [markerKey: probeID, fingerprintKey: fingerprint,
                                     "WorkoutMergeSourceCount": count]
        metadata.merge(details.context.metadata) { _, new in new }
        for key in ["WorkoutMergeProcessingVersion", "WorkoutMergeBoundaryGaps", HKMetadataKeyLapLength, "WorkoutMergeLapPolicy", MergePreview.lapComparisonKey] {
            if let value = original.metadata?[key] { metadata[key] = value }
        }
        if let indoor = original.metadata?[HKMetadataKeyIndoorWorkout] { metadata[HKMetadataKeyIndoorWorkout] = indoor }
        if let mode = original.metadata?["WorkoutMergeTimeMode"] { metadata["WorkoutMergeTimeMode"] = mode }
        if let gap = original.metadata?["WorkoutMergeSegmentGap"] as? TimeInterval, gap > 0 { metadata["WorkoutMergeSegmentGap"] = gap }
        if let smoothing = original.metadata?["WorkoutMergeHeartSmoothing"] { metadata["WorkoutMergeHeartSmoothing"] = smoothing }
        let mode = (original.metadata?["WorkoutMergeTimeMode"] as? String).flatMap(MergeTimeMode.init(rawValue:))
        if let group = details.ownedSampleGroup {
            guard UUID(uuidString: group) != nil,
                  (mode?.isContinuous != true ||
                   details.samples.allSatisfy({ $0.metadata?[RetimedSampleKeys.group] as? String == group })) else {
                throw ProbeFailure.message("测量副本归属标记不一致，未保存。")
            }
            metadata[RetimedSampleKeys.group] = group
        }
        if let ascent = details.ascent { metadata[HKMetadataKeyElevationAscended] = HKQuantity(unit: .meter(), doubleValue: ascent) }
        if let descent = details.descent { metadata[HKMetadataKeyElevationDescended] = HKQuantity(unit: .meter(), doubleValue: descent) }
        var copy = HKWorkout(activityType: original.workoutActivityType,
                             start: original.startDate, end: original.endDate,
                             workoutEvents: original.workoutEvents,
                             totalEnergyBurned: details.energy.map { HKQuantity(unit: .kilocalorie(), doubleValue: $0) },
                             totalDistance: details.distance.map { HKQuantity(unit: .meter(), doubleValue: $0) },
                             metadata: metadata)
        guard abs(copy.duration - original.duration) < 1 else {
            throw ProbeFailure.message("原记录的暂停事件不能准确重建时长，本次未写入。")
        }
        // Persist before saving: crash recovery can find this exact object by UUID.
        UserDefaults.standard.removeObject(forKey: builderTokenKey)
        UserDefaults.standard.set(copy.uuid.uuidString, forKey: journalKey)
        if let group = details.ownedSampleGroup {
            var registry = UserDefaults.standard.dictionary(forKey: ownedRegistryKey) as? [String: String] ?? [:]
            registry[copy.uuid.uuidString] = group
            UserDefaults.standard.set(registry, forKey: ownedRegistryKey)
        }
        UserDefaults.standard.set(false, forKey: completeKey)
        UserDefaults.standard.set("保存锻炼：结果待核验", forKey: stageKey)
        let usesBuilder = mode?.isContinuous == true
        if usesBuilder {
            let plannedID = copy.uuid
            UserDefaults.standard.set(probeID, forKey: builderTokenKey)
            let singleOutdoorRide = original.workoutActivityType == .cycling &&
                original.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false
            // HealthKit supplies one default activity if no explicit activities are added.
            // Keep workout events, samples and routes independent of this layout.
            let activityIntervals = singleOutdoorRide ? [] : intervals
            metadata["WorkoutMergeWriter"] = singleOutdoorRide ? "builder-single-ride-v2" : "builder-segments-v1"
            copy = try await step("构建锻炼及其统计；失败时保留恢复标记") {
                try await BuilderWorkoutSave(store: self.store).save(details: details, metadata: metadata, intervals: activityIntervals)
            }
            UserDefaults.standard.set(copy.uuid.uuidString, forKey: journalKey)
            if let group = details.ownedSampleGroup {
                var registry = UserDefaults.standard.dictionary(forKey: ownedRegistryKey) as? [String: String] ?? [:]
                registry.removeValue(forKey: plannedID.uuidString); registry[copy.uuid.uuidString] = group
                UserDefaults.standard.set(registry, forKey: ownedRegistryKey)
            }
            let expectedActivityCount = singleOutdoorRide ? 1 : activityIntervals.count
            guard abs(copy.duration - original.duration) < 1, copy.workoutActivities.count == expectedActivityCount else {
                throw ProbeFailure.message("新记录已创建，但运动时长或活动数量未通过复核；请保留恢复标记。")
            }
            copy = try await verifyTotals(id: copy.uuid, expected: details)
            if details.samples.contains(where: { $0.quantityType == HKQuantityType(.heartRate) }) &&
                copy.statistics(for: HKQuantityType(.heartRate))?.averageQuantity() == nil {
                throw ProbeFailure.message("新记录已创建，但未生成自带心率统计；请保留恢复标记。")
            }
        } else {
            let legacyCopy = copy
            try await step("保存锻炼；失败时仍需检查是否有部分记录") { try await self.store.save(legacyCopy) }
        }
        UserDefaults.standard.set("锻炼已保存，尚未完成附加数据", forKey: stageKey)
        for type in quantityTypes where !usesBuilder {
            let values = details.samples.filter { $0.quantityType == type }
            guard !values.isEmpty else { continue }
            let stage = "关联已有样本：\(type.identifier)"
            UserDefaults.standard.set(stage, forKey: stageKey)
            for offset in stride(from: 0, to: values.count, by: 1000) {
                let chunk = Array(values[offset..<min(offset + 1000, values.count)])
                try await step(stage) { try await self.associate(chunk, with: copy) }
            }
        }
        for (index, points) in details.routes.enumerated() where !points.isEmpty {
            let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
            let stage = "写入第 \(index + 1) 段路线"
            UserDefaults.standard.set(stage, forKey: stageKey)
            for offset in stride(from: 0, to: points.count, by: 300) {
                let chunk = Array(points[offset..<min(offset + 300, points.count)])
                try await step(stage) { try await self.insertWithRetry(chunk, into: builder) }
            }
            let savedRoute = try await step("完成第 \(index + 1) 段路线") { try await self.finish(builder, workout: copy) }
            let savedPoints = try await step("复核第 \(index + 1) 段路线") { try await self.locations(savedRoute) }
            guard RouteFidelity(expected: RouteAudit.points(points), actual: RouteAudit.points(savedPoints)).matches else {
                throw ProbeFailure.message("新记录已创建，但第 \(index + 1) 段路线坐标或时间未通过保存复核。请保留标记，不要重复保存；原路线未修改。")
            }
        }
        if #available(iOS 18.0, *), let score = details.effortScore {
            guard let group = details.ownedSampleGroup else { throw ProbeFailure.message("缺少新耗力评分的归属标记，请保留恢复记录。") }
            let effort = HKQuantitySample(type: HKQuantityType(.workoutEffortScore),
                quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: score),
                start: copy.startDate, end: copy.endDate,
                metadata: [RetimedSampleKeys.group: group, "WorkoutMergeEffortAggregation": "arithmetic-mean-v1"])
            UserDefaults.standard.set("保存并关联平均耗力评分", forKey: stageKey)
            try await step("保存平均耗力评分") { try await self.store.save(effort) }
            let related = try await step("关联平均耗力评分") {
                try await self.store.relateWorkoutEffortSample(effort, with: copy, activity: nil)
            }
            guard related else { throw ProbeFailure.message("平均耗力评分未完成关联，请保留标记并检查生成记录。") }
        }
        UserDefaults.standard.set("合并记录保存完成，待健身核验", forKey: stageKey)
        UserDefaults.standard.set(true, forKey: completeKey)
        return copy.uuid
    }

    private func verifyTotals(id: UUID, expected: WorkoutDetails) async throws -> HKWorkout {
        var diagnostic = ""
        for attempt in 0..<3 {
            let objects = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: id), limit: 2)
            if objects.count == 1, let saved = objects.first as? HKWorkout {
                let totals = WorkoutStatistics(saved)
                let energyOK = totals.energy.flatMap { actual in expected.energy.map { abs(actual - $0) < 0.01 } } ?? false
                let distanceOK = totals.distance.flatMap { actual in expected.distance.map { abs(actual - $0) < 0.01 } } ?? false
                if energyOK && distanceOK { return saved }
                diagnostic = "预期距离 \(WorkoutStatistics.number(expected.distance)) 米、活动热量 \(WorkoutStatistics.number(expected.energy)) 千卡。\n" + totals.valuesText
            } else { diagnostic = "未读取到唯一的已保存锻炼。" }
            if attempt < 2 { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 400_000_000) }
        }
        throw ProbeFailure.message("新记录已创建，总值复核未通过。\(diagnostic) 请保留恢复标记，未重复保存。")
    }

    func createdWorkouts() async throws -> [HKWorkout] {
        try await taggedWorkouts().filter { $0.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier }
    }

    // This inspection does not request permissions or save/delete health objects.
    func inspectWriteState() async throws -> String {
        let types: [HKObjectType] = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()] + ownedQuantityTypes.map { $0 as HKObjectType }
        var lines = types.map { type in
            let status: String
            switch store.authorizationStatus(for: type) {
            case .sharingAuthorized: status = "允许写入"
            case .sharingDenied: status = "未允许写入"
            case .notDetermined: status = "未请求写入"
            @unknown default: status = "未知写入状态"
            }
            return "\(typeName(type))：\(status)"
        }
        lines.append("以上仅为写入状态，不能用来判断读取权限。")
        let tagged = try await step("按应用标记只读查找旧测试记录") { try await self.taggedWorkouts() }
        let own = tagged.filter { $0.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier }
        lines.append("按应用标记读到 \(tagged.count) 条本工具生成的记录，其中当前安装来源 \(own.count) 条。未读到不能证明一定无残留。")
        guard let id = pendingID else {
            lines.append("本机没有待核验副本标记。")
            if own.count == 1 { lines.append("可点击找回撤回入口，仅恢复本机标记，不删除健康记录。") }
            return lines.joined(separator: "\n")
        }
        lines.append("有待核验标记；上次阶段：\(UserDefaults.standard.string(forKey: stageKey) ?? "旧版未记录阶段")")
        let found = try await step("只读检查待核验副本") {
            try await self.samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: id))
        }
        if let workout = found.first as? HKWorkout {
            let own = workout.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier && workout.metadata?[markerKey] is String
            lines.append(own ? "读到了本 App 的测试锻炼，可能尚不完整；请先核验再撤回。" : "读到记录但来源校验不一致，不执行删除。")
        } else {
            lines.append("没有读到对应锻炼；可能未保存、已删除或读取受限，仍需到健康中核对。")
        }
        return lines.joined(separator: "\n")
    }

    func recoverPendingMarker() async throws {
        guard pendingID == nil else { throw ProbeFailure.message("已有待核验标记，未覆盖。") }
        let own = try await taggedWorkouts().filter { $0.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier }
        guard own.count == 1, let workout = own.first else {
            throw ProbeFailure.message("需恰好读到一条当前安装来源的测试记录才能找回入口。当前为 \(own.count) 条，未更改标记或健康数据。")
        }
        UserDefaults.standard.set(workout.uuid.uuidString, forKey: journalKey)
        UserDefaults.standard.set(false, forKey: completeKey)
        UserDefaults.standard.set("找回旧版测试记录，完整性待核验", forKey: stageKey)
    }

    private func taggedWorkouts() async throws -> [HKWorkout] {
        let found = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObjects(withMetadataKey: markerKey), limit: 201)
        guard found.count <= 200 else { throw ProbeFailure.message("标记记录超过 200 条，停止本次检查与创建，请先人工核对。") }
        return found.compactMap { $0 as? HKWorkout }.filter {
            guard let marker = $0.metadata?[markerKey] as? String else { return false }
            return UUID(uuidString: marker) != nil
        }
    }

    private func typeName(_ type: HKObjectType) -> String {
        switch type.identifier {
        case HKObjectType.workoutType().identifier: return "锻炼"
        case HKSeriesType.workoutRoute().identifier: return "锻炼路线"
        case HKQuantityType(.heartRate).identifier: return "心率"
        case HKQuantityType(.activeEnergyBurned).identifier: return "活动热量"
        case HKQuantityType(.distanceCycling).identifier: return "骑行距离"
        case HKQuantityType(.distanceWalkingRunning).identifier: return "步行及跑步距离"
        case HKQuantityType(.cyclingSpeed).identifier: return "骑行速度"
        case HKQuantityType(.cyclingCadence).identifier: return "骑行踏频"
        case HKQuantityType(.cyclingPower).identifier: return "骑行功率"
        case HKQuantityType(.walkingSpeed).identifier: return "步行速度"
        case HKQuantityType(.stepCount).identifier: return "步数"
        case "HKQuantityTypeIdentifierWorkoutEffortScore": return "耗力评分"
        default: return type.identifier
        }
    }

    func withdraw() async throws {
        guard let id = pendingID else { return }
        try await withdraw(id)
    }

    func withdraw(_ id: UUID) async throws {
        let matches = try await samples(type: .workoutType(), predicate: HKQuery.predicateForObject(with: id))
        var registry = UserDefaults.standard.dictionary(forKey: ownedRegistryKey) as? [String: String] ?? [:]
        if matches.isEmpty, id == pendingID,
           let token = UserDefaults.standard.string(forKey: builderTokenKey), UUID(uuidString: token) != nil,
           let registeredGroup = registry[id.uuidString] {
            let recovered = try await samples(type: .workoutType(),
                predicate: HKQuery.predicateForObjects(withMetadataKey: markerKey, allowedValues: [token]), limit: 2)
            guard recovered.count <= 1 else { throw ProbeFailure.message("构建恢复标记对应多条记录，不执行撤回。") }
            if let workout = recovered.first as? HKWorkout {
                guard BuilderRecoveryPolicy.mayRecover(
                    sourceBundle: workout.sourceRevision.source.bundleIdentifier,
                    sampleGroup: workout.metadata?[RetimedSampleKeys.group] as? String,
                    marker: workout.metadata?[markerKey] as? String,
                    expectedBundle: Bundle.main.bundleIdentifier ?? "", expectedGroup: registeredGroup,
                    expectedMarker: token) else {
                    throw ProbeFailure.message("构建恢复来源或归属不符，不执行撤回。")
                }
                registry[workout.uuid.uuidString] = registeredGroup
                UserDefaults.standard.set(registry, forKey: ownedRegistryKey)
                UserDefaults.standard.set(workout.uuid.uuidString, forKey: journalKey)
                try await withdraw(workout.uuid)
                var remaining = UserDefaults.standard.dictionary(forKey: ownedRegistryKey) as? [String: String] ?? [:]
                remaining.removeValue(forKey: id.uuidString)
                UserDefaults.standard.set(remaining, forKey: ownedRegistryKey)
                return
            }
        }
        guard let workout = matches.first as? HKWorkout else {
            if let group = registry[id.uuidString] {
                try await cleanupOwnedSamples(group)
                throw ProbeFailure.message("已清理本应用标记的测量副本，但未读到对应锻炼；请在健康中核对锻炼是否存在，再清除本机标记。原数据未删除。")
            }
            throw ProbeFailure.message("未读到待撤回记录。可能写入未成功、已被删除，或未授予读取权限；需到健康中核对后再清除本机标记。")
        }
        guard workout.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier,
              workout.metadata?[markerKey] is String else {
            throw ProbeFailure.message("来源校验失败，不执行撤回。")
        }
        let group = workout.metadata?[RetimedSampleKeys.group] as? String
        if let registered = registry[id.uuidString], registered != group {
            throw ProbeFailure.message("测量副本归属与本机登记不一致，停止撤回，保留恢复标记。")
        }
        let routes = try await samples(type: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout))
        for route in routes {
            guard route.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw ProbeFailure.message("路线来源校验失败，不删除此路线。")
            }
            try await store.delete(route)
        }
        if let group { try await cleanupOwnedSamples(group) }
        // Original/shared samples have no owned-copy group and are never deleted.
        try await store.delete(workout)
        registry.removeValue(forKey: id.uuidString)
        UserDefaults.standard.set(registry, forKey: ownedRegistryKey)
        if pendingID == id { clearMarkerAfterManualCheck() }
    }

    private func cleanupOwnedSamples(_ group: String) async throws {
        guard UUID(uuidString: group) != nil else { throw ProbeFailure.message("测量副本组标记无效，不删除。") }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: RetimedSampleKeys.group, allowedValues: [group])
        for type in ownedQuantityTypes {
            let owned = try await samples(type: type, predicate: predicate).filter {
                OwnedCopyPolicy.mayDelete(sourceBundle: $0.sourceRevision.source.bundleIdentifier,
                                          sampleGroup: $0.metadata?[RetimedSampleKeys.group] as? String,
                                          expectedBundle: Bundle.main.bundleIdentifier ?? "", expectedGroup: group)
            }
            for offset in stride(from: 0, to: owned.count, by: 1000) {
                let chunk = Array(owned[offset..<min(offset + 1000, owned.count)]).map { $0 as HKObject }
                try await store.delete(chunk)
            }
            let remaining = try await samples(type: type, predicate: predicate).filter {
                $0.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier
            }
            guard remaining.isEmpty else { throw ProbeFailure.message("仍有测量副本未清理，请保留标记后重试撤回。") }
        }
    }

    func clearMarkerAfterManualCheck() {
        UserDefaults.standard.removeObject(forKey: journalKey)
        UserDefaults.standard.removeObject(forKey: stageKey)
        UserDefaults.standard.removeObject(forKey: completeKey)
        UserDefaults.standard.removeObject(forKey: builderTokenKey)
    }

    private func step<T>(_ name: String, action: () async throws -> T) async throws -> T {
        do { return try await action() }
        catch {
            let detail = error as NSError
            throw ProbeFailure.message("\(name)失败：\(detail.localizedDescription) [\(detail.domain) / \(detail.code)]")
        }
    }

    private func samples(type: HKSampleType, predicate: NSPredicate, limit: Int = HKObjectQueryNoLimit) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result ?? []) }
            }
            store.execute(query)
        }
    }
    private func locations(_ route: HKWorkoutRoute) async throws -> [CLLocation] {
        try await withCheckedThrowingContinuation { continuation in
            var points: [CLLocation] = []
            let query = HKWorkoutRouteQuery(route: route) { _, batch, done, error in
                if let error { continuation.resume(throwing: error); return }
                points += batch ?? []
                if done { continuation.resume(returning: points) }
            }
            store.execute(query)
        }
    }
    private func associate(_ samples: [HKSample], with workout: HKWorkout) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.add(samples, to: workout) { ok, error in
                if let error { continuation.resume(throwing: error) }
                else if ok { continuation.resume() }
                else { continuation.resume(throwing: ProbeFailure.message("关联现有样本失败。")) }
            }
        }
    }
    private func insertWithRetry(_ points: [CLLocation], into builder: HKWorkoutRouteBuilder, attempts: Int = 3) async throws {
        var lastError: Error?
        for attempt in 1...max(1, attempts) {
            do {
                try await insert(points, into: builder)
                return
            } catch {
                lastError = error
                if attempt < attempts {
                    try? await Task.sleep(nanoseconds: UInt64(400_000_000 * attempt))
                }
            }
        }
        throw lastError ?? ProbeFailure.message("路线点写入失败。")
    }

    private func insert(_ points: [CLLocation], into builder: HKWorkoutRouteBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.insertRouteData(points) { ok, error in
                if let error { continuation.resume(throwing: error) }
                else if ok { continuation.resume() }
                else { continuation.resume(throwing: ProbeFailure.message("路线点写入失败。")) }
            }
        }
    }
    private func finish(_ builder: HKWorkoutRouteBuilder, workout: HKWorkout) async throws -> HKWorkoutRoute {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HKWorkoutRoute, Error>) in
            builder.finishRoute(with: workout, metadata: nil) { route, error in
                if let error { continuation.resume(throwing: error) }
                else if let route { continuation.resume(returning: route) }
                else { continuation.resume(throwing: ProbeFailure.message("路线保存失败。")) }
            }
        }
    }
}
