import Foundation
import HealthKit

/// Shared context for preview and persistence. Rendering support in Fitness is
/// verified separately: custom provenance fields cannot alter sourceRevision.
struct WorkoutContext {
    private static let humidityEncodingKey = "WorkoutMergeHumidityEncoding"
    private static let percentagePointsEncoding = "percentage-points-v1"
    private static let airQualityKey = "WorkoutMergeAirQualityIndex"
    private static let airQualityScaleKey = "WorkoutMergeAirQualityScale"
    var metadata: [String: Any] = [:]
    var devices: [String] = []
    var places: [String] = []
    var temperatureCelsius: Double?
    var humidityFraction: Double?
    var airQuality: Double?
    var airQualityScale: String?
    var primaryDevice: HKDevice?
    var weatherText: String? {
        guard let value = metadata[HKMetadataKeyWeatherCondition] as? NSNumber,
              let condition = HKWeatherCondition(rawValue: value.intValue) else { return nil }
        switch condition {
        case .none: return nil
        case .clear, .fair: return "晴"
        case .partlyCloudy, .mostlyCloudy: return "多云"
        case .cloudy: return "阴"
        case .foggy: return "雾"
        case .haze, .smoky, .dust: return "霾"
        case .windy, .blustery: return "有风"
        case .snow, .sleet, .mixedRainAndSnow, .mixedSnowAndSleet: return "雪"
        case .hail, .mixedRainAndHail: return "冰雹"
        case .freezingDrizzle, .freezingRain: return "冻雨"
        case .drizzle, .scatteredShowers, .showers, .mixedRainAndSleet: return "雨"
        case .thunderstorms: return "雷雨"
        case .tropicalStorm, .hurricane, .tornado: return "风暴"
        @unknown default: return nil
        }
    }

    init(_ workouts: [HKWorkout], routeMetadata: [UUID: [[String: Any]]] = [:],
         measurementMetadata: [UUID: [[String: Any]]] = [:], supplement: WeatherSupplement = WeatherSupplement()) {
        var identities = Set<String>()
        var deviceObjects: [HKDevice?] = []
        var temperatures: [Double] = []
        var humidity: [Double] = []
        var weatherWeights: [Int: (duration: Double, date: Date)] = [:]
        var quality: [EnvironmentIndex] = []
        for workout in workouts {
            let data = workout.metadata ?? [:]
            if let device = workout.device {
                let display = device.name ?? device.model ?? "设备"
                let complete = [device.manufacturer, device.model, device.name, device.hardwareVersion].compactMap { $0 }.joined(separator: "|")
                let identity = device.localIdentifier ?? device.udiDeviceIdentifier ?? (complete.isEmpty ? workout.uuid.uuidString : complete + "|" + workout.sourceRevision.source.name)
                if identities.insert(identity).inserted { devices.append(display); deviceObjects.append(device) }
            } else {
                let source = workout.sourceRevision.source
                let identity = "source|" + source.bundleIdentifier + "|" + source.name
                if identities.insert(identity).inserted { devices.append(source.name); deviceObjects.append(nil) }
            }
            // A workout-level value takes precedence over a value from an activity
            // inside the same workout. Each original contributes at most once per field.
            let activities = workout.workoutActivities.sorted {
                $0.duration == $1.duration ? $0.startDate < $1.startDate : $0.duration > $1.duration
            }
            let events = (workout.workoutEvents ?? []).sorted { $0.dateInterval.start < $1.dateInterval.start }
            let sources = [data] + activities.compactMap(\.metadata) +
                (routeMetadata[workout.uuid] ?? []) + events.compactMap(\.metadata) +
                (measurementMetadata[workout.uuid] ?? [])
            if let value = Self.temperature(sources) {
                temperatures.append(value)
            }
            if let value = Self.humidity(sources) {
                humidity.append(value)
            }
            if let key = sources.lazy.compactMap({ fields -> Int? in
                guard let rawValue = Self.integer(fields[HKMetadataKeyWeatherCondition]),
                      let condition = HKWeatherCondition(rawValue: rawValue), condition != .none else { return nil }
                return rawValue
            }).first {
                let old = weatherWeights[key]
                weatherWeights[key] = ((old?.duration ?? 0) + workout.duration, max(old?.date ?? workout.startDate, workout.startDate))
            }
            if let entry = sources.lazy.compactMap({ Self.airQualityReading($0, workout: workout) }).first {
                quality.append(entry)
            }
            for (key, value) in data {
                let lower = key.lowercased()
                if (lower.contains("city") || lower.contains("locality") || lower == "workoutlocation"), let text = value as? String, !text.isEmpty {
                    if !places.contains(text) { places.append(text) }
                    if metadata[key] == nil { metadata[key] = text }
                }
            }
        }
        temperatureCelsius = EnvironmentAggregation.mean(temperatures)
        humidityFraction = EnvironmentAggregation.mean(humidity) ?? supplement.humidity
        if let temperatureCelsius {
            metadata[HKMetadataKeyWeatherTemperature] = HKQuantity(unit: .degreeCelsius(), doubleValue: temperatureCelsius)
        }
        if let humidityFraction, let points = EnvironmentAggregation.humidityPercentagePoints(humidityFraction) {
            // Match the percentage-point representation read back from native workouts on Fitness.
            metadata[HKMetadataKeyWeatherHumidity] = HKQuantity(unit: .percent(), doubleValue: points)
            metadata[Self.humidityEncodingKey] = Self.percentagePointsEncoding
        }
        if let selected = weatherWeights.max(by: { left, right in
            if left.value.duration != right.value.duration { return left.value.duration < right.value.duration }
            if left.value.date != right.value.date { return left.value.date < right.value.date }
            return left.key < right.key
        }) {
            metadata[HKMetadataKeyWeatherCondition] = NSNumber(value: selected.key)
        }
        if let selection = EnvironmentAggregation.airQuality(quality) {
            airQuality = selection.value
            airQualityScale = quality[selection.index].scale
            metadata[Self.airQualityKey] = selection.value
            if let airQualityScale { metadata[Self.airQualityScaleKey] = airQualityScale }
        }
        if metadata[HKMetadataKeyWeatherCondition] == nil, let condition = supplement.condition {
            metadata[HKMetadataKeyWeatherCondition] = NSNumber(value: condition.rawValue)
        }
        if airQuality == nil, let index = supplement.aqi {
            airQuality = index
            metadata[Self.airQualityKey] = index
        }
        metadata.merge(supplement.metadata) { _, new in new }
        if deviceObjects.count == 1 { primaryDevice = deviceObjects[0] }
        if !devices.isEmpty { metadata["WorkoutMergeOriginalDevices"] = devices.joined(separator: "、") }
        if let zone = workouts.first?.metadata?[HKMetadataKeyTimeZone] { metadata[HKMetadataKeyTimeZone] = zone }
        metadata["WorkoutMergeContextVersion"] = "workout-activity-route-event-measurement-context-v5"
    }

    private static func temperature(_ sources: [[String: Any]]) -> Double? {
        let unit = HKUnit.degreeCelsius()
        return sources.lazy.compactMap { fields -> Double? in
            guard let quantity = fields[HKMetadataKeyWeatherTemperature] as? HKQuantity,
                  quantity.is(compatibleWith: unit) else { return nil }
            let value = quantity.doubleValue(for: unit)
            return value.isFinite ? value : nil
        }.first
    }

    private static func humidity(_ sources: [[String: Any]]) -> Double? {
        let unit = HKUnit.percent()
        return sources.lazy.compactMap { fields -> Double? in
            let field = fields[HKMetadataKeyWeatherHumidity]
            let explicitlyPoints = fields[humidityEncodingKey] as? String == percentagePointsEncoding
            if let quantity = field as? HKQuantity, quantity.is(compatibleWith: unit) {
                return EnvironmentAggregation.humidityFraction(quantity.doubleValue(for: unit), usesPercentagePoints: explicitlyPoints)
            }
            if let text = (field as? String)?.trimmingCharacters(in: .whitespaces), text.hasSuffix("%"),
               let value = Double(text.dropLast().trimmingCharacters(in: .whitespaces)) {
                return EnvironmentAggregation.humidityFraction(value, usesPercentagePoints: true)
            }
            if let number = field as? NSNumber {
                return EnvironmentAggregation.humidityFraction(number.doubleValue, usesPercentagePoints: explicitlyPoints)
            }
            return nil
        }.first
    }

    private static func integer(_ value: Any?) -> Int? {
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        if let number = value as? NSNumber { return Int(exactly: number.doubleValue) }
        return nil
    }

    private static func airQualityReading(_ data: [String: Any], workout: HKWorkout) -> EnvironmentIndex? {
        // AQI has no documented HealthKit weather key. Store observed values
        // under the app's own metadata keys.
        let keys = data.keys.sorted()
        let aliases = keys.filter { key in
            let name = key.lowercased().filter(\.isLetter)
            return key != airQualityKey && (name.hasSuffix("aqi") || name.hasSuffix("airqualityindex"))
        }
        guard let (key, value) = ([airQualityKey] + aliases).lazy.compactMap({ name -> (String, Double)? in
            guard let item = data[name] as? NSNumber,
                  item.doubleValue.isFinite, item.doubleValue >= 0 else { return nil }
            return (name, item.doubleValue)
        }).first else { return nil }
        let scaleKey = key == airQualityKey ? airQualityScaleKey : keys.first { other in
            let field = other.lowercased().filter(\.isLetter)
            return field.contains("airquality") && (field.hasSuffix("scale") || field.hasSuffix("standard"))
        }
        let scale = scaleKey.flatMap { data[$0] as? String }?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return EnvironmentIndex(value: value, scale: scale?.isEmpty == false ? scale : nil,
                                duration: workout.duration, date: workout.startDate)
    }
}
