import Foundation
import HealthKit

struct WeatherSupplement {
    private static let humidityKey = "WorkoutMergeSuppliedHumidity"
    private static let aqiKey = "WorkoutMergeSuppliedAQI"
    private static let conditionKey = "WorkoutMergeSuppliedWeatherCondition"
    var humidity: Double?
    var aqi: Double?
    var condition: HKWeatherCondition?

    init() {}

    init(humidity: String, aqi: String, condition: HKWeatherCondition) throws {
        self.humidity = try Self.parse(humidity, maximum: 100, field: "湿度").map { $0 / 100 }
        self.aqi = try Self.parse(aqi, maximum: 500, field: "AQI")
        self.condition = condition == .none ? nil : condition
    }

    init(metadata: [String: Any]?) {
        humidity = (metadata?[Self.humidityKey] as? NSNumber)?.doubleValue
        aqi = (metadata?[Self.aqiKey] as? NSNumber)?.doubleValue
        condition = (metadata?[Self.conditionKey] as? NSNumber).flatMap { HKWeatherCondition(rawValue: $0.intValue) }
    }

    var metadata: [String: Any] {
        var result: [String: Any] = [:]
        if let humidity { result[Self.humidityKey] = humidity }
        if let aqi { result[Self.aqiKey] = aqi }
        if let condition { result[Self.conditionKey] = condition.rawValue }
        return result
    }

    var fingerprintSuffix: String {
        guard !metadata.isEmpty else { return "" }
        let values = [humidity.map { String($0.bitPattern) }, aqi.map { String($0.bitPattern) },
                      condition.map { String($0.rawValue) }]
        return "|weather-fill-v1|" + values.map { $0 ?? "-" }.joined(separator: "|")
    }

    private static func parse(_ text: String, maximum: Double, field: String) throws -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")), (0...maximum).contains(value) else {
            throw ProbeFailure.message("\(field)请填 0–\(Int(maximum)) 的数字，或留空。")
        }
        return value
    }
}
