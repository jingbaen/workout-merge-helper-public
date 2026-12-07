import Foundation

public struct HeartReading {
    public let time: TimeInterval
    public let bpm: Double
    public let weight: Double
    public init(time: TimeInterval, bpm: Double, weight: Double = 1) {
        self.time = time; self.bpm = bpm; self.weight = weight
    }
}

public enum HeartCoordination {
    public static let version = "coordinated-flat-v1"
    public enum Failure: Error { case invalidReading }

    /// A single global scale and a Lipschitz bound avoid differently sized
    /// strokes at segment boundaries. This transforms owned copies only.
    public static func values(_ readings: [HeartReading]) throws -> [Double] {
        guard !readings.isEmpty else { return [] }
        guard readings.allSatisfy({ $0.time.isFinite && $0.bpm.isFinite && $0.bpm > 0 && $0.weight.isFinite && $0.weight > 0 }) else {
            throw Failure.invalidReading
        }
        let order = readings.indices.sorted { readings[$0].time < readings[$1].time }
        let totalWeight = readings.reduce(0) { $0 + $1.weight }
        let baseline = readings.reduce(0) { $0 + $1.bpm * $1.weight } / totalWeight
        let raw = order.map { readings[$0].bpm }
        var curve = raw.indices.map { index -> Double in
            let local = Array(raw[max(0, index - 2)...min(raw.count - 1, index + 2)]).sorted()
            return min(baseline + 2, max(baseline - 2, baseline + (local[local.count / 2] - baseline) * 0.05))
        }
        if curve.count > 1 {
            for index in 1..<curve.count {
                let limit = max(0, readings[order[index]].time - readings[order[index - 1]].time) * 0.1
                curve[index] = min(curve[index - 1] + limit, max(curve[index - 1] - limit, curve[index]))
            }
            for index in stride(from: curve.count - 2, through: 0, by: -1) {
                let limit = max(0, readings[order[index + 1]].time - readings[order[index]].time) * 0.1
                curve[index] = min(curve[index + 1] + limit, max(curve[index + 1] - limit, curve[index]))
            }
        }
        let mean = zip(order, curve).reduce(0) { $0 + readings[$1.0].weight * $1.1 } / totalWeight
        let shift = min(baseline + 2 - curve.max()!, max(baseline - 2 - curve.min()!, baseline - mean))
        var result = Array(repeating: baseline, count: readings.count)
        for (position, original) in order.enumerated() { result[original] = curve[position] + shift }
        return result
    }

}
