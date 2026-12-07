import Foundation
import CoreLocation

/// Haversine distance along a route, used when the workout has no
/// `totalDistance` (deprecated on iOS 17) and the distance samples do not cover
/// the whole workout. Jumps that are clearly GPS glitches are skipped.
public enum RouteDistance {
    public static func meters(routes: [[CLLocation]]) -> Double? {
        let lengths = routes.compactMap { meters($0) }
        guard !lengths.isEmpty else { return nil }
        return lengths.reduce(0, +)
    }
    public static func meters(_ locations: [CLLocation]) -> Double? {
        guard locations.count > 1 else { return nil }
        var total = 0.0
        for index in 1..<locations.count {
            let previous = locations[index - 1]
            let current = locations[index]
            guard previous.horizontalAccuracy >= 0, current.horizontalAccuracy >= 0 else { continue }
            let step = previous.distance(from: current)
            guard step.isFinite, step >= 0, step < 1000 else { continue }
            total += step
        }
        return total > 0 ? total : nil
    }
}
