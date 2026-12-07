import Foundation
import HealthKit
import CryptoKit
import CoreLocation

struct MergePreview {
    static let currentProcessingVersion = "active-totals-distance-detail-v2"
    static func usesActiveTotals(_ version: String?) -> Bool {
        version == "active-totals-local-heart-v1" || version == currentProcessingVersion
    }
    let parts: [WorkoutDetails]
    let plan: MergePlan
    let combined: WorkoutDetails
    let fingerprint: String
    let mode: MergeTimeMode
    let timeline: WorkoutTimeline
    /// Pause reserved between segments in continuous mode so the native map can
    /// break instead of drawing a line across separated tracks. Zero keeps the
    /// historical back-to-back splicing.
    let segmentGap: TimeInterval
    /// Whether copied heart-rate values use the selected smoothing rule.
    let heartSmoothing: Bool
    let processingVersion: String?
    let context: WorkoutContext
    let weatherSupplement: WeatherSupplement
    let skipGeneratedCyclingLaps: Bool
    static let lapComparisonKey = "WorkoutMergePreserveOriginalCyclingLaps"
    var missingRouteSegments: [Int] {
        parts.enumerated().compactMap { index, part in
            part.workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false && part.routes.allSatisfy({ $0.isEmpty }) ? index + 1 : nil
        }
    }

    init(_ input: [WorkoutDetails], mode: MergeTimeMode = .realTime,
         preparedSamples: [HKQuantitySample]? = nil, ownedSampleGroup: String? = nil,
         segmentGap: TimeInterval = 0, heartSmoothing: Bool = true,
         processingVersion: String? = MergePreview.currentProcessingVersion,
         boundaryGaps: [TimeInterval]? = nil, weatherSupplement: WeatherSupplement = WeatherSupplement(),
         skipGeneratedCyclingLaps: Bool = false) throws {
        let sorted = input.sorted { $0.workout.startDate < $1.workout.startDate }
        plan = try MergePlan(sorted.map { details in
            let w = details.workout
            return WorkoutPart(id: w.uuid, sport: w.workoutActivityType == .cycling ? "cycling" : w.workoutActivityType == .walking ? "walking" : "unsupported",
                               indoor: w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool,
                               start: w.startDate, end: w.endDate, activeDuration: w.duration,
                               distanceMeters: details.distance, energyKcal: details.energy,
                               ascentMeters: details.ascent, descentMeters: details.descent)
        })
        self.mode = mode
        self.segmentGap = mode.isContinuous ? max(0, segmentGap) : 0
        self.heartSmoothing = mode.isContinuous && heartSmoothing
        self.processingVersion = mode.isContinuous ? processingVersion : nil
        let routeMetadata = Dictionary(uniqueKeysWithValues: sorted.map { ($0.workout.uuid, $0.routeMetadata) })
        let measurementMetadata = Dictionary(uniqueKeysWithValues: sorted.map { ($0.workout.uuid, $0.samples.compactMap(\.metadata)) })
        self.weatherSupplement = weatherSupplement
        self.context = WorkoutContext(sorted.map(\.workout), routeMetadata: routeMetadata,
                                      measurementMetadata: measurementMetadata, supplement: weatherSupplement)
        let gaps = boundaryGaps ?? (processingVersion == nil ? nil : Self.automaticGaps(sorted))
        timeline = WorkoutTimeline(plan: plan, mode: mode, segmentGap: self.segmentGap, boundaryGaps: gaps)
        parts = sorted
        let combination = sorted.map { $0.workout.uuid.uuidString }.sorted().joined(separator: "|")
        // A user-chosen break gap produces a different record, so it must not be
        // blocked as a duplicate of the historical back-to-back combination.
        let gapKey = (mode.isContinuous && self.segmentGap > 0) ? "|break-gap-\(Int(self.segmentGap))-v2" : ""
        let policyKey = mode.isContinuous && processingVersion != nil ? "|continuous-\(processingVersion!)|" + timeline.boundaryGaps.map(String.init(describing:)).joined(separator: ",") : (mode.isContinuous ? "|continuous-v1" : "") + gapKey
        let anchorKey = mode == .endAnchored ? "|end-anchor-v1" : ""
        var events: [HKWorkoutEvent] = []
        for (index, part) in sorted.enumerated() {
            let w = part.workout
            let target = timeline.parts[index]
            let originalEvents = w.workoutEvents ?? []
            guard originalEvents.allSatisfy({ $0.dateInterval.start >= w.startDate && $0.dateInterval.end <= w.endDate }) else {
                throw ProbeFailure.message("有原记录的事件超出锻炼时间，无法可靠保留暂停，本次不合并。")
            }
            let rebuilt = HKWorkout(activityType: w.workoutActivityType, start: w.startDate, end: w.endDate,
                                    workoutEvents: originalEvents, totalEnergyBurned: nil, totalDistance: nil, metadata: nil)
            guard abs(rebuilt.duration - w.duration) < 1 else {
                throw ProbeFailure.message("有原记录的暂停事件不足以重建运动时长，无法准确合并。原记录未修改。")
            }
            // Reset state at each boundary; keep every original event and its metadata.
            events.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: target.start, duration: 0), metadata: nil))
            events.append(contentsOf: originalEvents.map {
                HKWorkoutEvent(type: $0.type,
                               dateInterval: DateInterval(start: $0.dateInterval.start.addingTimeInterval(target.offset), end: $0.dateInterval.end.addingTimeInterval(target.offset)),
                               metadata: $0.metadata)
            })
            events.append(HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: target.end, duration: 0), metadata: nil))
        }
        let layoutsOutdoorCycling = mode.isContinuous && Self.usesActiveTotals(self.processingVersion) &&
            plan.parts[0].sport == "cycling" && plan.parts[0].indoor == false
        let generatedLaps = layoutsOutdoorCycling ? CyclingWorkoutLaps.make(parts: sorted, timeline: timeline) : []
        self.skipGeneratedCyclingLaps = skipGeneratedCyclingLaps && !generatedLaps.isEmpty
        let cyclingLaps = self.skipGeneratedCyclingLaps ? [] : generatedLaps
        let lapKey = self.skipGeneratedCyclingLaps ? "|preserve-original-cycling-laps-v1" : ""
        fingerprint = SHA256.hash(data: Data((combination + policyKey + anchorKey + weatherSupplement.fingerprintSuffix + lapKey).utf8))
            .map { String(format: "%02x", $0) }.joined()
        events.append(contentsOf: cyclingLaps)
        events = events.enumerated().sorted {
            if $0.element.dateInterval.start == $1.element.dateInterval.start { return $0.offset < $1.offset }
            return $0.element.dateInterval.start < $1.element.dateInterval.start
        }.map(\.element)
        let first = sorted[0].workout
        var metadata: [String: Any] = [HKMetadataKeyIndoorWorkout: plan.parts[0].indoor!, "WorkoutMergeTimeMode": mode.rawValue]
        metadata.merge(context.metadata) { _, new in new }
        if self.skipGeneratedCyclingLaps { metadata[Self.lapComparisonKey] = true }
        if !cyclingLaps.isEmpty {
            metadata[HKMetadataKeyLapLength] = HKQuantity(unit: .meter(), doubleValue: CyclingLapPlan.lapMeters)
            metadata["WorkoutMergeLapPolicy"] = CyclingWorkoutLaps.policy
        }
        if let version = self.processingVersion {
            metadata["WorkoutMergeProcessingVersion"] = version
            metadata["WorkoutMergeBoundaryGaps"] = timeline.boundaryGaps.map(String.init(describing:)).joined(separator: ",")
        }
        if mode.isContinuous && segmentGap > 0 { metadata["WorkoutMergeSegmentGap"] = segmentGap }
        if self.heartSmoothing {
            metadata[RetimedSampleKeys.smoothing] = Self.usesActiveTotals(self.processingVersion)
                ? HeartSmoothing.localVersion : "moving-5-v1"
        }
        if let ascent = plan.ascentMeters { metadata[HKMetadataKeyElevationAscended] = HKQuantity(unit: .meter(), doubleValue: ascent) }
        if let descent = plan.descentMeters { metadata[HKMetadataKeyElevationDescended] = HKQuantity(unit: .meter(), doubleValue: descent) }
        let workout = HKWorkout(activityType: first.workoutActivityType,
                                start: timeline.start, end: timeline.end,
                                workoutEvents: events,
                                totalEnergyBurned: plan.energyKcal.map { HKQuantity(unit: .kilocalorie(), doubleValue: $0) },
                                totalDistance: plan.distanceMeters.map { HKQuantity(unit: .meter(), doubleValue: $0) },
                                metadata: metadata)
        guard abs(workout.duration - plan.active) < 1 else {
            throw ProbeFailure.message("合并后的暂停与运动时长不一致，本次不保存。")
        }
        var ids = Set<UUID>()
        let samples = preparedSamples ?? sorted.flatMap(\.samples).filter { ids.insert($0.uuid).inserted }
        let mappedParts = timeline.parts
        let routes: [[CLLocation]] = try sorted.enumerated().flatMap { index, part in
            try part.routes.map { points in
                if mode == .realTime { return points }
                let target = mappedParts[index]
                let dates = try target.shiftedRouteTimestamps(points.map(\.timestamp))
                return zip(points, dates).map { point, timestamp in
                    CLLocation(coordinate: point.coordinate, altitude: point.altitude,
                               horizontalAccuracy: point.horizontalAccuracy, verticalAccuracy: point.verticalAccuracy,
                               course: point.course, courseAccuracy: point.courseAccuracy, speed: point.speed, speedAccuracy: point.speedAccuracy,
                               timestamp: timestamp)
                }
            }
        }
        var notes = ["准备测量样本 \(samples.count) 条；路线 \(routes.count) 段，共 \(routes.reduce(0) { $0 + $1.count }) 个点。",
                     "各段路线独立保存，海拔保留于原路线点。",
                     "奖章和苹果专属训练评价未处理。"]
        if mode.isContinuous {
            if layoutsOutdoorCycling {
                notes.append(cyclingLaps.isEmpty ? "未新增骑行圈段。保留可读的原圈段。"
                    : "按路线距离和活动时间准备了 \(cyclingLaps.count) 个 3 公里圈段。")
            }
            if Self.usesActiveTotals(self.processingVersion) {
                notes.append("活动热量和骑行距离保持原段总值。覆盖足够时保留实测距离的时间分布，否则按活动时长分配。")
            } else {
                notes.append("活动热量和骑行距离按原段总值汇总。")
            }
            notes.append(mode == .endAnchored ? "末段保留原时间，前面各段连同测量和路线移至末段之前。"
                : "保留首段开始时间，后续各段连同测量和路线同步前移。")
            notes.append("该模式会生成带独立标记的测量副本，可能造成重复统计或改变日期归属；撤回时一并清理。原记录与原测量样本不变。")
            if segmentGap > 0 {
                notes.append("段间另保留 \(Int(segmentGap)) 秒暂停作为断线间隔，让健身地图在相邻路线之间断开；这段算暂停，运动时长不变，经过时间相应变长。")
            }
            if self.heartSmoothing {
                if Self.usesActiveTotals(self.processingVersion) {
                    notes.append("训练中心率副本只平滑孤立突变，每个点最多调整 4 次/分。")
                } else {
                    notes.append("训练中心率按该记录保存时的平滑规则重建。")
                }
            }
        }
        if plan.ascentMeters == nil { notes.append("至少一段未读到完整爬升，合并总爬升显示未知；不使用未经降噪的 GPS 海拔差估算。") }
        if plan.distanceMeters == nil { notes.append("至少一段距离缺失，合并总距离显示未知。") }
        if plan.energyKcal == nil { notes.append("至少一段活动热量缺失，合并总热量显示未知。") }
        let effort = WorkoutEffort.mean(sorted.map(\.effortScore))
        if effort == nil { notes.append("至少一段未读到有效耗力评分，未填入平均评分；不会把缺失当零或从热量估算。") }
        else { notes.append("耗力采用每段评分的算术平均，每段计一次；活动热量仍按总和保存。") }
        // Real-time mode also needs an owned group when adding a derived score.
        let group = ownedSampleGroup ?? (effort == nil ? nil : UUID().uuidString)
        combined = WorkoutDetails(workout: workout, samples: samples, routes: routes, notes: notes, ownedSampleGroup: group, effortScore: effort,
                                  resolvedDistance: plan.distanceMeters,
                                  resolvedEnergy: plan.energyKcal, context: context)
    }

    private static func automaticGaps(_ parts: [WorkoutDetails]) -> [TimeInterval] {
        zip(parts, parts.dropFirst()).map { previous, next in
            let prior = previous.routes.flatMap { $0 }.max { $0.timestamp < $1.timestamp }
            let following = next.routes.flatMap { $0 }.min { $0.timestamp < $1.timestamp }
            guard let prior, let following else { return 0 }
            let baseInterval = previous.workout.endDate.timeIntervalSince(prior.timestamp) + following.timestamp.timeIntervalSince(next.workout.startDate)
            let abnormal = RouteContinuity.isAbnormal(distance: prior.distance(from: following), elapsed: baseInterval,
                previousAccuracy: prior.horizontalAccuracy, nextAccuracy: following.horizontalAccuracy)
            return abnormal ? max(15, 15 - baseInterval) : 0
        }
    }
}

extension TimelineError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .cumulativeCrossesBoundary: return "有距离、热量或步数样本跨越原段边界，不能无损重新计时。请改用保留真实时间模式；本次未保存。"
        case .invalidInterval: return "测量时间区间无效，未保存。"
        }
    }
}

extension MergeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .tooFew: return "请至少选择两条锻炼。"
        case .duplicate: return "选中了重复的原记录。"
        case .unsupportedSport: return "目前只支持骑行和步行。"
        case .mixedSport: return "骑行和步行需分别合并，不能混在一起。"
        case .unknownEnvironment: return "有记录缺少室内外属性，无法确认兼容性，本次不合并。"
        case .mixedEnvironment: return "室内和室外记录不能合并。"
        case .invalidTime: return "有记录的时间或运动时长无效。"
        case .overlapping: return "所选记录时间重叠，请取消重叠记录。"
        case .invalidQuantity: return "有距离或热量数值无效。"
        }
    }
}
