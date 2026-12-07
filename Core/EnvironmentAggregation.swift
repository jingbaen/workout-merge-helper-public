import Foundation

public struct EnvironmentIndex {
    public let value: Double
    public let scale: String?
    public let duration: TimeInterval
    public let date: Date
    public init(value: Double, scale: String?, duration: TimeInterval, date: Date) {
        self.value = value; self.scale = scale; self.duration = duration; self.date = date
    }
}

public enum EnvironmentAggregation {
    public static func humidityFraction(_ value: Double, usesPercentagePoints: Bool = false) -> Double? {
        guard (0...100).contains(value) else { return nil }
        return usesPercentagePoints || value > 1 ? value / 100 : value
    }

    public static func humidityPercentagePoints(_ fraction: Double) -> Double? {
        guard (0...1).contains(fraction) else { return nil }
        return fraction * 100
    }

    public static func mean(_ input: [Double]) -> Double? {
        let valid = input.filter(\.isFinite)
        guard !valid.isEmpty else { return nil }
        return valid.reduce(0, +) / Double(valid.count)
    }
    public static func airQuality(_ input: [EnvironmentIndex]) -> (value: Double, index: Int)? {
        let valid = input.indices.filter { input[$0].value.isFinite && input[$0].value >= 0 }
        guard let main = valid.max(by: { input[$0].duration == input[$1].duration ? input[$0].date < input[$1].date : input[$0].duration < input[$1].duration }) else { return nil }
        let scales = Set(valid.compactMap { input[$0].scale })
        if scales.count == 1, valid.allSatisfy({ input[$0].scale != nil }) {
            return (valid.reduce(0) { $0 + input[$1].value } / Double(valid.count), main)
        }
        return (input[main].value, main)
    }
}
