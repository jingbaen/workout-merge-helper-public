import SwiftUI
import MapKit
import Charts
import HealthKit
import CoreLocation

struct SegmentCharts: View {
    let preview: MergePreview
    private struct HeartPoint: Identifiable {
        let id: UUID
        let date: Date
        let bpm: Double
        let duration: TimeInterval
    }
    private var heart: [HeartPoint] { points(preview.combined.samples) }
    private func points(_ samples: [HKQuantitySample]) -> [HeartPoint] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        return samples.filter { $0.quantityType == HKQuantityType(.heartRate) && $0.count == 1 }.compactMap { sample in
            let value = sample.quantity.doubleValue(for: unit)
            guard value.isFinite && value > 0 else { return nil }
            return HeartPoint(id: sample.uuid, date: sample.startDate, bpm: value, duration: max(0, sample.endDate.timeIntervalSince(sample.startDate)))
        }.sorted { $0.date < $1.date }
    }
    private var zoneDurations: [TimeInterval] {
        var result = Array(repeating: 0.0, count: 5)
        for (index, point) in heart.enumerated() {
            let next = index + 1 < heart.count ? heart[index + 1].date.timeIntervalSince(point.date) : 1
            let seconds = point.duration > 0 ? point.duration : max(0, min(10, next))
            result[min(4, NativeHeartZones.zone(point.bpm))] += seconds
        }
        return result
    }
    private var routeConnections: [(CLLocationCoordinate2D, CLLocationCoordinate2D)] {
        let routes = preview.combined.routes.filter { !$0.isEmpty }.sorted { $0[0].timestamp < $1[0].timestamp }
        return zip(routes, routes.dropFirst()).compactMap { previous, next in
            guard let last = previous.last, let first = next.first,
                  RouteContinuity.isAbnormal(distance: last.distance(from: first), elapsed: first.timestamp.timeIntervalSince(last.timestamp),
                    previousAccuracy: last.horizontalAccuracy, nextAccuracy: first.horizontalAccuracy) else { return nil }
            return (last.coordinate, first.coordinate)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !preview.combined.routes.isEmpty {
                Map(initialPosition: .automatic) {
                    ForEach(Array(preview.combined.routes.enumerated()), id: \.offset) { _, route in
                        MapPolyline(coordinates: route.map(\.coordinate)).stroke(.green, lineWidth: 4)
                    }
                    ForEach(Array(routeConnections.enumerated()), id: \.offset) { _, connection in
                        MapPolyline(coordinates: [connection.0, connection.1]).stroke(.gray, style: StrokeStyle(lineWidth: 2, dash: [4, 5]))
                    }
                }
                .mapControlVisibility(.hidden).frame(height: 240).allowsHitTesting(false)
                .clipShape(RoundedRectangle(cornerRadius: 18)).accessibilityIdentifier("preview.segmentMap")
            }
            VStack(alignment: .leading, spacing: 6) {
                if !preview.context.places.isEmpty { Text(preview.context.places.joined(separator: "、")).font(.subheadline) }
                Text(preview.timeline.start.formatted(date: .abbreviated, time: .shortened) + "–" + preview.timeline.end.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                if !preview.context.devices.isEmpty { LabeledContent("原记录设备与来源", value: preview.context.devices.joined(separator: "、")).font(.caption) }
                if let weather = preview.context.weatherText { Label(weather, systemImage: "cloud.sun").font(.subheadline) }
                if let temperature = preview.context.temperatureCelsius { Label("\(temperature.formatted(.number.precision(.fractionLength(0))))°C", systemImage: "thermometer.medium").font(.subheadline) }
                if let humidity = preview.context.humidityFraction {
                    LabeledContent("湿度", value: humidity.formatted(.percent.precision(.fractionLength(0)))).font(.subheadline)
                }
                if let index = preview.context.airQuality {
                    let value = index.formatted(.number.precision(.fractionLength(0)))
                    LabeledContent("空气质量", value: [value, preview.context.airQualityScale].compactMap { $0 }.joined(separator: " · ")).font(.subheadline)
                }
            }
            if !heart.isEmpty {
                Text("心率").font(.title3.bold())
                Chart(heart) { point in
                    RuleMark(x: .value("时间", point.date), yStart: .value("心率", point.bpm - 0.15), yEnd: .value("心率", point.bpm + 0.15))
                        .foregroundStyle(NativeHeartZones.color(for: point.bpm)).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 160).accessibilityIdentifier("preview.segmentHeart")
                let average = heart.reduce(0) { $0 + $1.bpm } / Double(heart.count)
                Text("平均 \(Int(average.rounded())) 次/分").foregroundStyle(.red)
                HStack {
                    Text("最低 \(Int(heart.map(\.bpm).min()!.rounded()))")
                    Spacer()
                    Text("最高 \(Int(heart.map(\.bpm).max()!.rounded()))")
                }.font(.caption).foregroundStyle(.secondary)
                if NativeHeartZones.boundaries.count == 4 {
                    let durations = zoneDurations
                    ForEach(0..<5) { index in
                        HStack {
                            Text("区间 \(index + 1)").foregroundStyle(NativeHeartZones.color(index))
                            Capsule().fill(NativeHeartZones.color(index)).frame(width: max(4, 100 * durations[index] / max(1, durations.max() ?? 1)), height: 9)
                            Spacer()
                            Text(String(format: "%02d:%02d", Int(durations[index]) / 60, Int(durations[index]) % 60)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }
}
