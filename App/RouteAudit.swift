import Foundation
import CoreLocation

struct RouteAudit {
    static func points(_ locations: [CLLocation]) -> [RouteAuditPoint] {
        locations.map { RouteAuditPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                                        time: $0.timestamp.timeIntervalSinceReferenceDate) }
    }
    static func report(preview: MergePreview, actual: WorkoutDetails) -> String {
        func ordered(_ routes: [[CLLocation]]) -> [[CLLocation]] {
            routes.filter { !$0.isEmpty }.sorted { $0[0].timestamp < $1[0].timestamp }
        }
        let expected = ordered(preview.combined.routes), saved = ordered(actual.routes)
        var lines = ["路线核对为只读，不改写坐标、不平滑或补造轨迹。",
                     "预期路线 \(expected.count) 段 / \(expected.reduce(0) { $0 + $1.count }) 点；已保存 \(saved.count) 段 / \(saved.reduce(0) { $0 + $1.count }) 点。"]
        var allMatch = expected.count == saved.count
        for (index, pair) in zip(expected, saved).enumerated() {
            let check = RouteFidelity(expected: points(pair.0), actual: points(pair.1))
            allMatch = allMatch && check.matches
            lines.append("第 \(index + 1) 条：缺少 \(check.missingPoints) 点，额外 \(check.extraPoints) 点，坐标不同 \(check.differentCoordinates) 点，时间不同 \(check.differentTimes) 点。")
            lines.append("原路线内部最长相邻距离 \(Int(RouteFidelity.longestEdge(points(pair.0)))) 米；保存后 \(Int(RouteFidelity.longestEdge(points(pair.1)))) 米。")
        }
        for (index, pair) in zip(expected, expected.dropFirst()).enumerated() {
            if let last = pair.0.last, let first = pair.1.first {
                lines.append("第 \(index + 1) / \(index + 2) 条路线之间：端点相距 \(Int(last.distance(from: first))) 米，时间差 \(String(format: "%.3f", first.timestamp.timeIntervalSince(last.timestamp))) 秒。此连线不代表实际行进轨迹。")
            }
        }
        lines.append(allMatch ? "已保存的路线坐标及映射时间与预期一致；若健身仍画长直线，需要进一步区分原路线内部缺点与跨路线连接，不能盲目删点。" : "路线保存结果存在差异，先保留结果排查，不重复保存。")
        return lines.joined(separator: "\n")
    }
}
