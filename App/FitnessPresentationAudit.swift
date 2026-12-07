import Foundation
import HealthKit

enum FitnessPresentationAudit {
    static func distanceType(_ workout: HKWorkout) -> HKQuantityType {
        HKQuantityType(workout.workoutActivityType == .cycling ? .distanceCycling : .distanceWalkingRunning)
    }

    static func workoutDistance(_ workout: HKWorkout) -> Double? {
        workout.statistics(for: distanceType(workout))?.sumQuantity()?.doubleValue(for: .meter())
            ?? workout.totalDistance?.doubleValue(for: .meter())
    }

    static func report(_ workout: HKWorkout, samples: [HKQuantitySample], routes: [[String: Any]]) -> String {
        let source = workout.sourceRevision
        var lines = [
            "\(workout.startDate.formatted()) — \(workout.endDate.formatted()) · \(workout.uuid.uuidString)",
            "来源：\(source.source.name) · \(source.source.bundleIdentifier) · 版本 \(source.version ?? "未读到")",
            "记录设备：\(workout.device?.name ?? workout.device?.model ?? "未读到")",
            "来源设备型号：\(source.productType ?? "未读到")"
        ]
        if source.source.bundleIdentifier == Bundle.main.bundleIdentifier {
            let primary = (Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
            let iconFiles = primary?["CFBundleIconFiles"] as? [String] ?? []
            let available = iconFiles.flatMap { name in
                ["", "@2x", "@3x"].filter { Bundle.main.url(forResource: name + $0, withExtension: "png") != nil }
                    .map { name + $0 + ".png" }
            }
            lines.append("本机 App 主图标：声明 \(iconFiles.isEmpty ? "无" : iconFiles.joined(separator: "、"))，可读文件 \(available.isEmpty ? "无" : available.joined(separator: "、"))。")
        }
        let distance = samples.filter { $0.quantityType == distanceType(workout) }
        let total = workoutDistance(workout).map { String(format: "%.2f 米", $0) } ?? "未读到"
        let measured = distance.reduce(0.0) { $0 + $1.quantity.doubleValue(for: .meter()) }
        let timed = distance.filter { $0.endDate > $0.startDate }
        lines.append("距离：训练总值 \(total)，关联样本 \(distance.count) 条（有时长 \(timed.count) 条），样本和 \(String(format: "%.2f", measured)) 米。")
        if let first = distance.map(\.startDate).min(), let last = distance.map(\.endDate).max() {
            let span = last.timeIntervalSince(first)
            lines.append("距离样本首尾相隔 \(Int(span.rounded())) 秒。")
        }

        let events = workout.workoutEvents ?? []
        let laps = events.filter { $0.type == .lap }.count
        let segments = events.filter { $0.type == .segment }
        lines.append("事件：圈段 \(laps) 条，分段 \(segments.count) 条；活动 \(workout.workoutActivities.count) 个。健身单段表需在健身查看。")
        let durations = segments.map { $0.dateInterval.duration }.sorted()
        if let shortest = durations.first, let longest = durations.last {
            lines.append("分段事件时长（秒）：最短 \(Int(shortest.rounded()))，中位 \(Int(durations[durations.count / 2].rounded()))，最长 \(Int(longest.rounded()))。")
        }
        if let length = workout.metadata?[HKMetadataKeyLapLength] as? HKQuantity, length.is(compatibleWith: .meter()) {
            lines.append("锻炼圈长：\(length.doubleValue(for: .meter())) 米。")
        }

        let weatherSources: [(String, [[String: Any]])] = [
            ("锻炼", [workout.metadata ?? [:]]),
            ("活动", workout.workoutActivities.compactMap(\.metadata)),
            ("事件", events.compactMap(\.metadata)),
            ("路线", routes),
            ("测量", samples.compactMap(\.metadata))
        ]
        let weather = weatherSources.compactMap { name, fields -> String? in
            let values = Set(fields.flatMap(weatherValues)).sorted()
            return values.isEmpty ? nil : "\(name)天气：\(values.joined(separator: "、"))"
        }
        lines += weather.isEmpty ? ["所核对层级没有读到天气字段。"] : weather
        for (name, dictionaries) in weatherSources {
            let inventory = Set(dictionaries.flatMap { fields in fields.map { "\($0.key) [\(type(of: $0.value))]" } }).sorted()
            if !inventory.isEmpty {
                lines.append("\(name)元数据键：\(inventory.joined(separator: "、"))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func weatherValues(_ fields: [String: Any]) -> [String] {
        var values: [String] = []
        if let value = fields[HKMetadataKeyWeatherTemperature] {
            values.append("气温 " + description(value, unit: .degreeCelsius(), suffix: "°C"))
        }
        if let value = fields[HKMetadataKeyWeatherHumidity] {
            values.append("湿度 " + description(value, unit: .percent(), suffix: "（.percent 原始数值）"))
        }
        if let value = fields[HKMetadataKeyWeatherCondition] {
            values.append("状况 " + description(value))
        }
        for key in fields.keys.sorted() {
            let normalized = key.lowercased().filter(\.isLetter)
            guard key != HKMetadataKeyWeatherTemperature, key != HKMetadataKeyWeatherHumidity,
                  key != HKMetadataKeyWeatherCondition, let value = fields[key],
                  normalized.contains("weather") || normalized.contains("airquality") || normalized.hasSuffix("aqi")
                    || normalized.contains("humidity") else { continue }
            values.append("\(key) \(description(value))")
        }
        return values
    }

    private static func description(_ value: Any, unit: HKUnit? = nil, suffix: String = "") -> String {
        if let quantity = value as? HKQuantity {
            guard let unit, quantity.is(compatibleWith: unit) else { return "HKQuantity（单位不兼容）" }
            return "HKQuantity \(String(format: "%.4g", quantity.doubleValue(for: unit)))\(suffix)"
        }
        if let number = value as? NSNumber { return "NSNumber \(number.stringValue)" }
        if let text = value as? String, text.count <= 16,
           text.allSatisfy({ $0.isNumber || ".,%+- ".contains($0) }) { return "String \(text)" }
        return "\(type(of: value))"
    }
}
