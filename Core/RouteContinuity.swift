import Foundation

public enum RouteContinuity {
    public static func isAbnormal(distance: Double, elapsed: TimeInterval, previousAccuracy: Double, nextAccuracy: Double) -> Bool {
        guard distance.isFinite, elapsed.isFinite, previousAccuracy.isFinite, nextAccuracy.isFinite,
              previousAccuracy >= 0, nextAccuracy >= 0 else { return false }
        let corrected = max(0, distance - previousAccuracy - nextAccuracy)
        return corrected > 100 && corrected / max(0.001, elapsed) > 60 / 3.6
    }

    public static func pause(required: Bool, existing: TimeInterval) -> TimeInterval {
        required ? max(0, 15 - max(0, existing)) : 0
    }
}

public struct ResolvedTotal: Equatable {
    public let value: Double
    public let source: String
    public static func firstValid(_ candidates: [(Double?, String)]) -> ResolvedTotal? {
        for (value, source) in candidates {
            if let value, value.isFinite, value >= 0 { return ResolvedTotal(value: value, source: source) }
        }
        return nil
    }
}
