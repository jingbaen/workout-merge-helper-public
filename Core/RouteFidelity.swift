import Foundation

public struct RouteAuditPoint {
    public let latitude: Double
    public let longitude: Double
    public let time: TimeInterval
    public init(latitude: Double, longitude: Double, time: TimeInterval) {
        self.latitude = latitude; self.longitude = longitude; self.time = time
    }
    public func distance(to other: RouteAuditPoint) -> Double {
        let a = latitude * .pi / 180, b = other.latitude * .pi / 180
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let h = pow(sin(dLat / 2), 2) + cos(a) * cos(b) * pow(sin(dLon / 2), 2)
        return 6_371_000 * 2 * asin(sqrt(min(1, max(0, h))))
    }
}

public struct RouteFidelity {
    public let missingPoints: Int
    public let extraPoints: Int
    public let differentCoordinates: Int
    public let differentTimes: Int
    public var matches: Bool { missingPoints + extraPoints + differentCoordinates + differentTimes == 0 }
    public init(expected: [RouteAuditPoint], actual: [RouteAuditPoint]) {
        missingPoints = max(0, expected.count - actual.count)
        extraPoints = max(0, actual.count - expected.count)
        differentCoordinates = zip(expected, actual).filter { a, b in
            !a.latitude.isFinite || !a.longitude.isFinite || !b.latitude.isFinite || !b.longitude.isFinite || a.distance(to: b) > 0.5
        }.count
        differentTimes = zip(expected, actual).filter { a, b in
            !a.time.isFinite || !b.time.isFinite || abs(a.time - b.time) > 0.01
        }.count
    }
    public static func longestEdge(_ points: [RouteAuditPoint]) -> Double {
        zip(points, points.dropFirst()).map { $0.distance(to: $1) }.max() ?? 0
    }
}
